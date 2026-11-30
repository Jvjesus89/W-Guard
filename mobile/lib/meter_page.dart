import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'theme.dart';
import 'usage.dart';

Color alertColor(String kind) => kind == 'leak' ? WG.red : WG.amber;
IconData alertIcon(String kind) => kind == 'leak' ? Icons.water_damage : Icons.air;
String hhmm(String iso) {
  final d = DateTime.parse(iso).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

class MeterPage extends StatefulWidget {
  const MeterPage({super.key, required this.meterId, required this.name});
  final String meterId;
  final String name;

  @override
  State<MeterPage> createState() => _MeterPageState();
}

class _MeterPageState extends State<MeterPage> {
  final _db = Supabase.instance.client;
  final _subs = <StreamSubscription>[];
  Timer? _refresh;
  int _tab = 0;
  Map<String, dynamic>? _meter;
  List<Map<String, dynamic>> _readings = [];
  List<Map<String, dynamic>> _alerts = [];
  List<Map<String, dynamic>> _month = [];
  bool _alertsLoaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final id = widget.meterId;
    _loadMonth();
    // consumo do mês é uma view (sem realtime): recarrega a cada minuto; também reavalia "sem comunicação"
    _refresh = Timer.periodic(const Duration(seconds: 60), (_) => _loadMonth());
    _subs.addAll([
      _db.from('meters').stream(primaryKey: ['id']).eq('id', id).listen((rows) {
        setState(() => _meter = rows.isEmpty ? null : rows.first);
      }, onError: _onError),
      _db
          .from('telemetry')
          .stream(primaryKey: ['id'])
          .eq('meter_id', id)
          .order('created_at', ascending: false)
          .limit(40)
          .listen((rows) => setState(() => _readings = rows), onError: _onError),
      _db
          .from('alerts')
          .stream(primaryKey: ['id'])
          .eq('meter_id', id)
          .order('created_at', ascending: false)
          .limit(50)
          .listen(_onAlerts, onError: _onError),
    ]);
  }

  void _onError(Object e) => setState(() => _error = '$e');

  Future<void> _loadMonth() async {
    try {
      final rows = await _db
          .from('daily_usage')
          .select()
          .eq('meter_id', widget.meterId)
          .order('day', ascending: false)
          .limit(4);
      if (mounted) setState(() => _month = rows);
    } catch (e) {
      if (mounted) _onError(e);
    }
  }

  void _onAlerts(List<Map<String, dynamic>> rows) {
    final known = _alerts.map((a) => a['id']).toSet();
    final fresh = rows.where((a) => !known.contains(a['id']) && a['acknowledged'] != true);
    if (_alertsLoaded && fresh.isNotEmpty && mounted) {
      final a = fresh.first;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: alertColor(a['kind']),
        content: Row(children: [
          Icon(alertIcon(a['kind']), color: WG.surface),
          const SizedBox(width: 12),
          Expanded(child: Text(a['message'], style: const TextStyle(color: WG.surface))),
        ]),
      ));
    }
    _alertsLoaded = true;
    setState(() => _alerts = rows);
  }

  @override
  void dispose() {
    _refresh?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _msg(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<bool> _update(String table, Map<String, dynamic> values, Object id) async {
    try {
      await _db.from(table).update(values).eq('id', id);
      return true;
    } on PostgrestException catch (e) {
      _msg('Não foi possível salvar: ${e.message}');
      return false;
    }
  }

  Future<void> _setValve(bool open) async {
    if (!open) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Fechar a válvula?'),
          content: const Text('A entrada de água do imóvel será cortada até você abrir de novo.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: WG.red),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Fechar válvula'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (await _update('meters', {'valve_open': open}, widget.meterId) && mounted) _msg(open ? 'Comando enviado: abrir válvula.' : 'Comando enviado: fechar válvula.');
  }

  Future<void> _settings() async {
    final m = _meter;
    if (m == null) return;
    final tariff = TextEditingController(text: '${m['tariff_per_m3']}');
    var leakMinutes = m['leak_minutes'] as int;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setLocal) => AlertDialog(
          title: const Text('Configurações'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: tariff,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Tarifa (R\$ por m³)'),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              initialValue: [1, 5, 15, 30, 60, 120].contains(leakMinutes) ? leakMinutes : 30,
              decoration: const InputDecoration(labelText: 'Alerta de vazamento após'),
              items: [
                for (final v in [1, 5, 15, 30, 60, 120]) DropdownMenuItem(value: v, child: Text('$v min')),
              ],
              onChanged: (v) => setLocal(() => leakMinutes = v!),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final t = double.tryParse(tariff.text.replaceAll(',', '.'));
    if (t == null || t < 0) {
      _msg('Tarifa inválida.');
      return;
    }
    await _update('meters', {'tariff_per_m3': t, 'leak_minutes': leakMinutes}, widget.meterId);
  }

  @override
  Widget build(BuildContext context) {
    final pending = _alerts.where((a) => a['acknowledged'] != true).length;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_meter?['name'] ?? widget.name, style: display(18)),
          Text(widget.meterId, style: const TextStyle(fontSize: 12, color: WG.muted)),
        ]),
        actions: [IconButton(tooltip: 'Configurações', icon: const Icon(Icons.tune), onPressed: _settings)],
      ),
      body: Column(children: [
        if (_error != null)
          MaterialBanner(
            content: Text('Erro de conexão: $_error'),
            actions: [TextButton(onPressed: () => setState(() => _error = null), child: const Text('OK'))],
          ),
        Expanded(
          child: switch (_tab) {
            0 => _panel(),
            1 => _alertsTab(),
            _ => UsageTab(meterId: widget.meterId),
          },
        ),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.speed), label: 'Painel'),
          NavigationDestination(
            icon: Badge(isLabelVisible: pending > 0, label: Text('$pending'), child: const Icon(Icons.notifications)),
            label: 'Alertas',
          ),
          const NavigationDestination(icon: Icon(Icons.receipt_long), label: 'Consumo'),
        ],
      ),
    );
  }

  Widget _panel() {
    final last = _readings.isEmpty ? null : _readings.first;
    final valveOpen = _meter?['valve_open'] ?? true;
    final pending = _alerts.where((a) => a['acknowledged'] != true).toList();
    num v(String k) => (last?[k] as num?) ?? 0;
    final now = DateTime.now();
    final today = _month.where((d) => d['day'] == isoDay(now));

    return ListView(padding: const EdgeInsets.all(16), children: [
      if (isOffline(last?['created_at'], now)) ...[
        _banner(
          WG.muted,
          Icons.cloud_off,
          last == null
              ? 'Aguardando a primeira leitura do hidrômetro…'
              : 'Sem comunicação com o hidrômetro desde ${hhmm(last['created_at'])}. Os valores abaixo podem estar desatualizados.',
        ),
        const SizedBox(height: 12),
      ],
      for (final a in pending.take(2)) ...[_alertBanner(a), const SizedBox(height: 12)],

      // Corte remoto
      Card(
        child: SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          secondary: Icon(valveOpen ? Icons.lock_open : Icons.lock, color: valveOpen ? WG.brand : WG.red),
          title: Text('Válvula de corte', style: display(16)),
          subtitle: Text(valveOpen ? 'Aberta: entrada de água liberada' : 'Fechada: entrada de água bloqueada'),
          value: valveOpen,
          onChanged: _meter == null ? null : _setValve,
        ),
      ),
      const SizedBox(height: 12),

      // Consumo em tempo real
      Wrap(spacing: 12, runSpacing: 12, children: [
        StatCard(icon: Icons.water_drop, label: 'Vazão', value: '${v('flow_lpm').toStringAsFixed(1)} L/min'),
        StatCard(
          icon: Icons.today,
          label: 'Hoje',
          value: '${sumOf(today, 'water_l').toStringAsFixed(0)} L · ${brl(sumOf(today, 'cost'))}',
        ),
        StatCard(
          icon: Icons.trending_up,
          label: 'Previsão do mês',
          value: brl(monthForecast(_month, now)),
          color: WG.blue400,
        ),
        StatCard(
          icon: Icons.speed,
          label: 'Hidrômetro',
          value: '${(v('volume_l') / 1000).toStringAsFixed(3)} m³',
          color: WG.blue400,
        ),
        StatCard(
          icon: Icons.air,
          label: 'Ar agora',
          value: '${v('air_lpm').toStringAsFixed(1)} L/min',
          color: v('air_lpm') > 0 ? WG.amber : WG.muted,
        ),
        StatCard(icon: Icons.bolt, label: 'Carga (gerador)', value: '${v('battery_pct').toStringAsFixed(0)} %'),
        StatCard(
          icon: Icons.cell_tower,
          label: 'Sinal LoRa',
          value: '${v('rssi_dbm')} dBm',
          color: WG.blue400,
        ),
      ]),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Últimas leituras', style: display(15)),
            const SizedBox(height: 4),
            const Row(children: [
              _Legend(color: WG.brand, text: 'água'),
              SizedBox(width: 12),
              _Legend(color: WG.amber, text: 'ar (filtrado)'),
            ]),
            const SizedBox(height: 12),
            SizedBox(
              height: 90,
              width: double.infinity,
              child: CustomPaint(
                painter: _Spark(
                  [for (final r in _readings.reversed) (r['flow_lpm'] as num).abs().toDouble()],
                  [for (final r in _readings.reversed) (r['air_lpm'] as num).toDouble()],
                ),
              ),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Text('Pacotes LoRa recebidos', style: display(15)),
      for (final r in _readings.take(8))
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text('#${r['seq']} · ${(r['flow_lpm'] as num).toStringAsFixed(2)} L/min'),
          subtitle: Text('${hhmm(r['created_at'])}  ${r['payload']}', style: const TextStyle(fontFamily: 'monospace')),
        ),
    ]);
  }

  Widget _banner(Color color, IconData icon, String text, {Widget? action}) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
          if (action != null) action,
        ]),
      );

  Widget _alertBanner(Map<String, dynamic> a) => _banner(
        alertColor(a['kind']),
        alertIcon(a['kind']),
        a['message'],
        action: TextButton(
          onPressed: () => _update('alerts', {'acknowledged': true}, a['id']),
          child: const Text('Ciente'),
        ),
      );

  Widget _alertsTab() {
    if (_alerts.isEmpty) {
      return const Center(child: Text('Nenhum alerta. Tudo certo por aqui.', style: TextStyle(color: WG.muted)));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _alerts.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final a = _alerts[i];
        final done = a['acknowledged'] == true;
        return Card(
          child: ListTile(
            leading: Icon(alertIcon(a['kind']), color: done ? WG.muted : alertColor(a['kind'])),
            title: Text(a['kind'] == 'leak' ? 'Possível vazamento' : 'Ar na rede', style: display(15)),
            subtitle: Text('${hhmm(a['created_at'])}\n${a['message']}'),
            isThreeLine: true,
            trailing: done
                ? const Icon(Icons.check, color: WG.muted, semanticLabel: 'Confirmado')
                : TextButton(
                    onPressed: () => _update('alerts', {'acknowledged': true}, a['id']),
                    child: const Text('Ciente'),
                  ),
          ),
        );
      },
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.text});
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 3, color: color),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(fontSize: 12, color: WG.muted)),
      ]);
}

class _Spark extends CustomPainter {
  _Spark(this.water, this.air);
  final List<double> water;
  final List<double> air;

  @override
  void paint(Canvas canvas, Size size) {
    final top = [...water, ...air, 1.0].reduce(max);
    void line(List<double> v, Color color) {
      if (v.length < 2) return;
      final path = Path();
      for (var i = 0; i < v.length; i++) {
        final x = size.width * i / (v.length - 1);
        final y = size.height * (1 - v[i] / top);
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke,
      );
    }

    line(water, WG.brand);
    line(air, WG.amber);
  }

  @override
  bool shouldRepaint(_Spark old) => true;
}

/// Histórico de gastos: consumo por dia, custo e economia com o ar filtrado.
class UsageTab extends StatefulWidget {
  const UsageTab({super.key, required this.meterId});
  final String meterId;

  @override
  State<UsageTab> createState() => _UsageTabState();
}

class _UsageTabState extends State<UsageTab> {
  late Future<List<Map<String, dynamic>>> _days = _load();

  Future<List<Map<String, dynamic>>> _load() => Supabase.instance.client
      .from('daily_usage')
      .select()
      .eq('meter_id', widget.meterId)
      .order('day', ascending: false)
      .limit(4);

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async {
        final f = _load();
        setState(() => _days = f);
        await f;
      },
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _days,
        builder: (context, snap) {
          if (snap.hasError) return ListView(children: [Padding(padding: const EdgeInsets.all(16), child: Text('Erro: ${snap.error}'))]);
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final days = snap.data!;
          num sum(String k) => days.fold<num>(0, (a, d) => a + ((d[k] as num?) ?? 0));
          final peak = days.fold<num>(1, (a, d) => max(a, (d['water_l'] as num?) ?? 0));
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text('Últimos 3 dias + hoje', style: display(20)),
            const SizedBox(height: 12),
            Wrap(spacing: 12, runSpacing: 12, children: [
              StatCard(icon: Icons.water_drop, label: 'Consumo', value: '${(sum('water_l') / 1000).toStringAsFixed(2)} m³'),
              StatCard(icon: Icons.payments_outlined, label: 'Gasto estimado', value: brl(sum('cost')), color: WG.blue400),
              StatCard(icon: Icons.shield_outlined, label: 'Ar não cobrado', value: brl(sum('saved')), color: WG.amber),
            ]),
            const SizedBox(height: 8),
            Text(
              'O ar detectado (${sum('air_l').toStringAsFixed(1)} L) foi filtrado pelo W-Guard e não entra na sua conta.',
              style: const TextStyle(color: WG.muted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            if (days.isEmpty) const Text('Sem leituras ainda. O hidrômetro envia a primeira em até 10 s.'),
            for (final d in days)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  SizedBox(width: 52, child: Text((d['day'] as String).substring(5).split('-').reversed.join('/'))),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: ((d['water_l'] as num) / peak).toDouble(),
                        minHeight: 10,
                        backgroundColor: WG.panel2,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 110,
                    child: Text(
                      '${(d['water_l'] as num).toStringAsFixed(0)} L · ${brl(d['cost'] as num)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ]),
              ),
          ]);
        },
      ),
    );
  }
}
