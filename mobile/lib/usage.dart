// Contas feitas no app sobre o consumo diário (view `daily_usage`, que guarda só os últimos 3 dias + hoje).

String isoDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

num sumOf(Iterable<Map<String, dynamic>> rows, String key) =>
    rows.fold<num>(0, (a, d) => a + ((d[key] as num?) ?? 0));

/// Previsão de gasto do mês: média diária dos dias completos guardados × dias do mês.
/// Sem dia completo ainda (hidrômetro novo), projeta o dia de hoje pelas horas já passadas.
double monthForecast(List<Map<String, dynamic>> days, DateTime now) {
  final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
  final today = isoDay(now);
  final full = days.where((d) => d['day'] != today).toList();
  if (full.isNotEmpty) return sumOf(full, 'cost') / full.length * daysInMonth;
  final elapsed = (now.hour * 60 + now.minute) / 1440;
  return elapsed <= 0 ? 0.0 : sumOf(days, 'cost') / elapsed * daysInMonth;
}

/// Hidrômetro sem enviar leitura há mais de 3 intervalos (o servidor envia a cada 10 s).
bool isOffline(String? lastReadingIso, DateTime now) =>
    lastReadingIso == null || now.difference(DateTime.parse(lastReadingIso)) > const Duration(seconds: 30);
