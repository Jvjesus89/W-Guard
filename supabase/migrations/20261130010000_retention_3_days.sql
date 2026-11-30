-- Retenção: mantém sempre os 3 últimos dias completos (horário de Brasília) + o dia de hoje.
-- Todo dia às 03:17 UTC (00:17 em Brasília) apaga o dia mais antigo. Mesmo nome de job = substitui o agendamento de 35 dias.
select cron.schedule('w-guard-retencao', '17 3 * * *', $$
  delete from "w-guard".telemetry
  where created_at < ((now() at time zone 'America/Sao_Paulo')::date - 3)::timestamp at time zone 'America/Sao_Paulo'
$$);
