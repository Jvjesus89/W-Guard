import 'package:flutter_test/flutter_test.dart';
import 'package:wguard_app/usage.dart';

void main() {
  test('previsão usa a média dos dias completos guardados, não os dias do mês já passados', () {
    final days = [
      {'day': '2026-11-27', 'cost': 2.0},
      {'day': '2026-11-28', 'cost': 4.0},
      {'day': '2026-11-29', 'cost': 3.0},
      {'day': '2026-11-30', 'cost': 0.5}, // hoje, parcial: fica fora da média
    ];
    // média R$ 3/dia × 30 dias de novembro
    expect(monthForecast(days, DateTime(2026, 11, 30, 10)), closeTo(90, 1e-9));
  });

  test('hidrômetro novo: projeta o próprio dia de hoje', () {
    final days = [
      {'day': '2026-12-05', 'cost': 1.0},
    ];
    // meio-dia → R$ 1 em meio dia = R$ 2/dia × 31 dias de dezembro
    expect(monthForecast(days, DateTime(2026, 12, 5, 12)), closeTo(62, 1e-9));
    expect(monthForecast([], DateTime(2026, 12, 5, 0, 0)), 0);
  });

  test('sem comunicação quando a última leitura passa de 30 s', () {
    final now = DateTime.utc(2026, 11, 30, 12);
    expect(isOffline(null, now), isTrue);
    expect(isOffline('2026-11-30T11:59:50Z', now), isFalse);
    expect(isOffline('2026-11-30T11:59:00Z', now), isTrue);
  });
}
