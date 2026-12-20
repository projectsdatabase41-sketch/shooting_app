import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/finals/round_label.dart';

void main() {
  test('подписи раундов ISSF 2026: у 50 м стоя — 2 серии, дальше одиночные', () {
    // Открытая фаза «с колена + лёжа» идёт как раунд open (подпись на экране —
    // «С колена и лёжа: 20 выстрелов»), затем две серии стоя и одиночные.
    expect(finalRoundLabel('rifle_3p_50m', 'series:1'), 'Стоя, серия 1 из 2');
    expect(finalRoundLabel('rifle_3p_50m', 'series:2'), 'Стоя, серия 2 из 2');
    expect(finalRoundLabel('air_rifle_10m', 'series:2'), 'Серия 2');
    expect(finalRoundLabel('rifle_3p_50m', 'single:3'), 'Выстрел 3');
  });
}
