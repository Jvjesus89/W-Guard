-- Backend de simulação: o servidor gera a telemetria de cada hidrômetro (pg_cron a cada 10 s).
-- O app passa a só ler dados e mandar comandos (válvula, configurações, ciência de alertas), como no uso real.

-- O app não grava mais telemetria; quem grava é o "dispositivo" (aqui, o simulador no servidor).
drop policy "dono: simulador grava" on "w-guard".telemetry;
revoke insert on "w-guard".telemetry from authenticated;

-- Estado do dispositivo simulado. Não é exposto ao app (sem grants, sem policies).
create table "w-guard".sim_state (
  meter_id  text primary key references "w-guard".meters on delete cascade,
  scenario  text not null default 'normal' check (scenario in ('normal', 'air', 'leak', 'reverse')),
  in_use    boolean not null default false,  -- alguma torneira aberta agora
  air_until timestamptz                      -- episódio de ar na rede em andamento
);
alter table "w-guard".sim_state enable row level security;
revoke all on "w-guard".sim_state from anon, authenticated;

-- Mesmo payload LoRa de 11 bytes do site (TelemetrySection.tsx), com CRC-8 (poly 0x07).
create function "w-guard".lora_payload(flow real, vol double precision, flags integer, bat integer, seq integer)
returns text language plpgsql immutable set search_path = '' as $$
declare
  f integer := round(abs(flow::numeric) * 100)::integer & 65535;
  v bigint := round(vol::numeric)::bigint & 4294967295;
  b integer[] := array[(f >> 8) & 255, f & 255,
                       ((v >> 24) & 255)::integer, ((v >> 16) & 255)::integer, ((v >> 8) & 255)::integer, (v & 255)::integer,
                       flags, bat, (seq >> 8) & 255, seq & 255];
  crc integer := 0;
  x integer;
begin
  foreach x in array b loop
    crc := crc # x;
    for i in 1..8 loop
      crc := case when crc & 128 <> 0 then ((crc << 1) # 7) & 255 else (crc << 1) & 255 end;
    end loop;
  end loop;
  return (select string_agg(upper(lpad(to_hex(y), 2, '0')), ' ' order by o)
          from unnest(b || crc) with ordinality as t(y, o));
end $$;

create function "w-guard".simulate_tick(dt real default 10) returns integer
language plpgsql set search_path = '' as $$
declare
  m record;
  st "w-guard".sim_state;
  last "w-guard".telemetry;
  flow real;
  air real;
  vol double precision;
  bat real;
  start_p real;
  seq integer;
  n integer := 0;
begin
  for m in select id, valve_open from "w-guard".meters loop
    insert into "w-guard".sim_state (meter_id) values (m.id) on conflict do nothing;
    select * into st from "w-guard".sim_state where meter_id = m.id for update;
    select * into last from "w-guard".telemetry where meter_id = m.id order by created_at desc limit 1;

    -- Consumo de uma casa: usos curtos (~1 min) espalhados no dia, quase nada de madrugada (~300 L/dia).
    start_p := case when extract(hour from now() at time zone 'America/Sao_Paulo') between 0 and 5 then 0.001 else 0.006 end;
    if st.in_use then
      st.in_use := random() >= 0.15;
    else
      st.in_use := random() < start_p;
    end if;

    -- Ar espontâneo na rede: ~1 episódio de 3 min por dia (volta do abastecimento).
    if random() < dt / 86400.0 then
      st.air_until := now() + interval '3 minutes';
    end if;

    if not m.valve_open then
      flow := 0;
    elsif st.scenario = 'leak' then
      flow := 8.2 + random() * 0.8;
    elsif st.scenario = 'reverse' then
      flow := -(2.8 + random() * 0.9);
    elsif st.in_use then
      flow := case when coalesce(last.flow_lpm, 0) > 0
                   then last.flow_lpm * 0.7 + (4 + random() * 8) * 0.3
                   else 4 + random() * 8 end;
    else
      flow := 0;
    end if;

    air := case when m.valve_open and (st.scenario = 'air' or st.air_until > now()) then 6 + random() * 4 else 0 end;
    vol := coalesce(last.volume_l, 0) + abs(flow) * dt / 60;
    bat := least(100, greatest(42, coalesce(last.battery_pct, 94) + case when abs(flow) > 0.4 then 0.05 else -0.002 end));
    seq := (coalesce(last.seq, 0) + 1) % 65535;

    insert into "w-guard".telemetry (meter_id, seq, flow_lpm, volume_l, air_lpm, air_l, battery_pct, rssi_dbm, snr_db,
                                     leak, reverse_flow, valve_open, payload)
    values (m.id, seq, flow, vol, air, air * dt / 60, bat,
            least(-78, greatest(-112, coalesce(last.rssi_dbm, -95) + round((random() - 0.5) * 3)))::smallint,
            round(least(11, greatest(4, coalesce(last.snr_db, 8.5) + (random() - 0.5) * 0.8))::numeric, 1),
            st.scenario = 'leak', st.scenario = 'reverse', m.valve_open,
            "w-guard".lora_payload(flow, vol,
              (case when air > 0 then 8 else 0 end) | (case when st.scenario = 'leak' then 4 else 0 end)
                | (case when st.scenario = 'reverse' then 2 else 0 end),
              round(bat)::integer, seq));

    update "w-guard".sim_state set in_use = st.in_use, air_until = st.air_until where meter_id = m.id;
    n := n + 1;
  end loop;
  return n;
end $$;

revoke execute on function "w-guard".simulate_tick(real), "w-guard".lora_payload(real, double precision, integer, integer, integer)
  from public, anon, authenticated;

-- Agendamentos no servidor. Pausar: select cron.unschedule('w-guard-simulador');
select cron.schedule('w-guard-simulador', '10 seconds', $$select "w-guard".simulate_tick(10)$$);
-- 10 s por leitura dá ~8,6 mil linhas/dia por hidrômetro; mantém 35 dias (o histórico mostra 30).
select cron.schedule('w-guard-retencao', '17 3 * * *',
  $$delete from "w-guard".telemetry where created_at < now() - interval '35 days'$$);
