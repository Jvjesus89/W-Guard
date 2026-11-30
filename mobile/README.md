# W-Guard App (Flutter + Supabase)

Como no uso real: o **hidrômetro (simulado no servidor) envia a telemetria**, e o **app só lê os dados e manda comandos**.

```
pg_cron (a cada 10 s) → "w-guard".simulate_tick() → telemetry → trigger de alertas → alerts
                                    ↑ lê valve_open                    ↓ Realtime
                                 meters  ←── comandos do app ──  App Flutter
```

## Backend (projeto Gastos.app, schema `w-guard`)

As migrations ficam em `../supabase/migrations/` e já estão aplicadas no Gastos.app.

O simulador gera uma leitura a cada 10 s para **cada hidrômetro cadastrado**, com comportamento de casa real:

- Usos curtos de água ao longo do dia e quase nada de madrugada, cerca de 300 L/dia.
- Cerca de 1 episódio de ar na rede por dia, como na volta do abastecimento.
- Totalizador contínuo e carga do minigerador.
- O mesmo payload LoRa de 11 bytes com CRC-8 do site.
- Válvula fechada pelo app: a vazão vai a zero na leitura seguinte.

Os alertas são criados pelo banco a cada leitura:

- **Ar:** sempre que aparece ar, no máximo um a cada 10 minutos.
- **Vazamento:** água entrando sem pausa por mais de N minutos, configurável no app.

**Retenção:** o servidor guarda sempre os 3 últimos dias completos mais o dia de hoje. Todo dia às 00:17 de Brasília apaga o dia mais antigo.

### Forçar um cenário para demonstração (SQL Editor)

```sql
-- 'normal' | 'air' (ar contínuo) | 'leak' (vazamento) | 'reverse' (fluxo reverso)
update "w-guard".sim_state set scenario = 'leak' where meter_id = 'WG-0001';
```

Pausar ou retomar o servidor de simulação:

```sql
select cron.unschedule('w-guard-simulador');
select cron.schedule('w-guard-simulador', '10 seconds', $$select "w-guard".simulate_tick(10)$$);
```

### Configuração uma vez no painel do Supabase

- **Project Settings → Data API → Exposed schemas**: adicione `w-guard` e mantenha os schemas que já estão lá.
- **Authentication → Email → Confirm email**: desligue para testar sem confirmar e-mail.

## App

- **Login** e **seleção do hidrômetro**: cada usuário vê só os seus.
- **Painel em tempo real** com:
  - vazão, hidrômetro em m³, ar, carga e sinal LoRa;
  - consumo de **hoje** em litros e R$, e **previsão do mês** pela média dos dias guardados;
  - gráfico das últimas leituras e pacotes LoRa recebidos;
  - aviso de **sem comunicação** quando o hidrômetro para de enviar.
- **Válvula de corte remoto**: pede confirmação antes de fechar.
- **Alertas** de ar e de possível vazamento: aviso na tela na hora, histórico e botão "Ciente".
- **Consumo**: 3 últimos dias + hoje, com gasto estimado e valor do ar não cobrado.
- **Configurações**: tarifa em R$/m³ e tempo para o alerta de vazamento.

```powershell
cd mobile
flutter create . --project-name wguard_app
Remove-Item test/widget_test.dart
flutter pub get
flutter test
flutter run --dart-define=SUPABASE_URL=https://msrezrfltepuxixzbhzz.supabase.co --dart-define=SUPABASE_ANON_KEY=SUA_ANON_KEY
```

- `flutter create .` gera as pastas android/ios/web/windows e não sobrescreve `lib/`.
- `Remove-Item` apaga o teste de exemplo do template, que não se aplica a este app.

## Roteiro de demonstração

1. Crie a conta e adicione o hidrômetro `WG-0001`. Em até 10 s chegam as primeiras leituras.
2. No app, em ⚙, defina "Alertar vazamento após **1 min**".
3. No SQL Editor, rode `scenario = 'air'`: o alerta de ar chega na hora.
4. Rode `scenario = 'leak'`: depois de cerca de 1 min, chega o alerta de possível vazamento.
5. Feche a **válvula** no app: a vazão zera na leitura seguinte.
6. Volte para `scenario = 'normal'` e abra a válvula.
