-- W-Guard: hidrômetros por usuário, telemetria simulada, alertas de ar/vazamento e consumo diário.
-- Roda no projeto gastos.app, isolado no schema "w-guard" (não toca em public). Usa o mesmo auth.users.

create schema if not exists "w-guard";
grant usage on schema "w-guard" to authenticated;

create table "w-guard".meters (
  id            text primary key check (id ~ '^[A-Z0-9-]{3,20}$'),   -- código impresso no hidrômetro
  owner         uuid not null default auth.uid() references auth.users on delete cascade,
  name          text not null check (length(name) between 1 and 60),
  address       text,
  valve_open    boolean not null default true,                         -- comando de corte remoto
  tariff_per_m3 numeric(8,2) not null default 12.00 check (tariff_per_m3 >= 0),
  leak_minutes  integer not null default 30 check (leak_minutes between 1 and 1440),
  created_at    timestamptz not null default now()
);
create index meters_owner_idx on "w-guard".meters (owner);

create table "w-guard".telemetry (
  id           bigint generated always as identity primary key,
  meter_id     text not null references "w-guard".meters on delete cascade,
  created_at   timestamptz not null default now(),
  seq          integer not null,
  flow_lpm     real not null,             -- vazão de água (negativa = fluxo reverso)
  volume_l     double precision not null, -- totalizador (só água; ar é filtrado)
  air_lpm      real not null default 0,   -- vazão de ar detectada
  air_l        real not null default 0,   -- ar filtrado nesta leitura (não cobrado)
  battery_pct  real not null,             -- carga do supercapacitor (minigerador)
  rssi_dbm     smallint not null,
  snr_db       real not null,
  leak         boolean not null default false,
  reverse_flow boolean not null default false,
  valve_open   boolean not null default true,
  payload      text not null              -- 11 bytes LoRa em hex, último = CRC-8
);
create index telemetry_meter_time_idx on "w-guard".telemetry (meter_id, created_at desc);
create index telemetry_idle_idx on "w-guard".telemetry (meter_id, created_at desc) where abs(flow_lpm) < 0.1;

create table "w-guard".alerts (
  id           bigint generated always as identity primary key,
  meter_id     text not null references "w-guard".meters on delete cascade,
  created_at   timestamptz not null default now(),
  kind         text not null check (kind in ('air', 'leak')),
  message      text not null,
  acknowledged boolean not null default false
);
create index alerts_meter_time_idx on "w-guard".alerts (meter_id, created_at desc);

-- Acesso: só o dono do hidrômetro. Alertas são criados apenas pelo trigger.
alter table "w-guard".meters    enable row level security;
alter table "w-guard".telemetry enable row level security;
alter table "w-guard".alerts    enable row level security;

revoke all on "w-guard".meters, "w-guard".telemetry, "w-guard".alerts from anon, authenticated;
grant select, insert, update, delete on "w-guard".meters to authenticated;
grant select, insert on "w-guard".telemetry to authenticated;
grant select, update (acknowledged) on "w-guard".alerts to authenticated;

create policy "dono" on "w-guard".meters for all to authenticated
  using (owner = (select auth.uid())) with check (owner = (select auth.uid()));

-- shortcut: o app grava a telemetria porque ele mesmo simula o dispositivo; com hardware real, a escrita vem do gateway (service role) e esta policy sai.
create policy "dono: leitura" on "w-guard".telemetry for select to authenticated
  using (exists (select 1 from "w-guard".meters m where m.id = meter_id and m.owner = (select auth.uid())));
create policy "dono: simulador grava" on "w-guard".telemetry for insert to authenticated
  with check (exists (select 1 from "w-guard".meters m where m.id = meter_id and m.owner = (select auth.uid())));

create policy "dono: leitura" on "w-guard".alerts for select to authenticated
  using (exists (select 1 from "w-guard".meters m where m.id = meter_id and m.owner = (select auth.uid())));
create policy "dono: confirmar" on "w-guard".alerts for update to authenticated
  using (exists (select 1 from "w-guard".meters m where m.id = meter_id and m.owner = (select auth.uid())))
  with check (exists (select 1 from "w-guard".meters m where m.id = meter_id and m.owner = (select auth.uid())));

-- Regras de alerta, avaliadas a cada leitura gravada.
create function "w-guard".telemetry_alerts() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  leak_after integer;
  since timestamptz;
begin
  -- Ar na rede: um alerta a cada 10 min enquanto houver ar.
  if new.air_l > 0 and not exists (
    select 1 from "w-guard".alerts a
    where a.meter_id = new.meter_id and a.kind = 'air' and a.created_at > new.created_at - interval '10 minutes'
  ) then
    insert into "w-guard".alerts (meter_id, kind, message)
    values (new.meter_id, 'air', format(
      'Ar detectado na rede (%s L/min). O volume de ar foi filtrado e não entra na cobrança.',
      round(new.air_lpm::numeric, 1)));
  end if;

  -- Possível vazamento: água entrando sem nenhuma pausa por mais de leak_minutes.
  if abs(new.flow_lpm) >= 0.1 then
    select m.leak_minutes into leak_after from "w-guard".meters m where m.id = new.meter_id;
    since := coalesce(
      (select max(t.created_at) from "w-guard".telemetry t where t.meter_id = new.meter_id and abs(t.flow_lpm) < 0.1),
      (select min(t.created_at) from "w-guard".telemetry t where t.meter_id = new.meter_id));
    if new.created_at - since >= make_interval(mins => leak_after) and not exists (
      select 1 from "w-guard".alerts a where a.meter_id = new.meter_id and a.kind = 'leak' and a.created_at > since
    ) then
      insert into "w-guard".alerts (meter_id, kind, message)
      values (new.meter_id, 'leak', format(
        'Possível vazamento: entrada de água contínua há %s min (%s L/min). Verifique ou feche a válvula.',
        floor(extract(epoch from new.created_at - since) / 60), round(abs(new.flow_lpm)::numeric, 1)));
    end if;
  end if;
  return null;
end $$;

create trigger telemetry_alerts after insert on "w-guard".telemetry
  for each row execute function "w-guard".telemetry_alerts();
revoke execute on function "w-guard".telemetry_alerts() from public, anon, authenticated;

-- Histórico de gastos: consumo por dia, custo e quanto de ar deixou de ser cobrado.
create view "w-guard".daily_usage with (security_invoker = true) as
select t.meter_id,
       (t.created_at at time zone 'America/Sao_Paulo')::date as day,
       max(t.volume_l) - min(t.volume_l)                          as water_l,
       sum(t.air_l)                                              as air_l,
       (max(t.volume_l) - min(t.volume_l)) / 1000 * m.tariff_per_m3 as cost,
       sum(t.air_l) / 1000 * m.tariff_per_m3                     as saved
from "w-guard".telemetry t
join "w-guard".meters m on m.id = t.meter_id
group by t.meter_id, day, m.tariff_per_m3;
revoke all on "w-guard".daily_usage from anon;
grant select on "w-guard".daily_usage to authenticated;

alter publication supabase_realtime add table "w-guard".meters, "w-guard".telemetry, "w-guard".alerts;
