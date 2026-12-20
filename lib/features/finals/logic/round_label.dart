import '../../../i18n/i18n.dart';

/// Подпись раунда на экране: «Серия 2», «Выстрел 3»; у винтовки 50 м в трёх
/// положениях (ISSF 2026: открытая фаза колено+лёжа, затем 2 серии стоя и
/// одиночные) — «Стоя, серия 1 из 2».
String finalRoundLabel(String formatId, String round) {
  final n = round.split(':').last;
  if (!round.startsWith('series')) return tr('Выстрел {n}', {'n': n});
  final k = int.tryParse(n) ?? 0;
  if (formatId == 'rifle_3p_50m' && (k == 1 || k == 2)) {
    return tr('{pos}, серия {k} из {of}',
        {'pos': tr('Стоя'), 'k': k, 'of': 2});
  }
  return tr('Серия {n}', {'n': n});
}
