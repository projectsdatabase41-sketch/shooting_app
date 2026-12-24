/// Нормативы ВФСК ГТО (подтверждённые данные — docs/gto-norms.md, 24.12.2026).
/// Пока это подтягивания (мужчины, 18–59) и отжимания 11-й ступени (35–39).
/// Остальные ступени/виды дополняются по мере подтверждения источника.
class GtoLevels {
  final int bronze;
  final int silver;
  final int gold;
  final String unit;
  const GtoLevels(this.bronze, this.silver, this.gold, {this.unit = 'раз'});
}

class _GtoRow {
  final int from;
  final int to;
  final GtoLevels levels;
  const _GtoRow(this.from, this.to, this.levels);
}

/// Подтягивание из виса на высокой перекладине — мужчины.
const _pullUpMen = <_GtoRow>[
  _GtoRow(18, 19, GtoLevels(8, 12, 15)),
  _GtoRow(20, 24, GtoLevels(9, 13, 16)),
  _GtoRow(25, 29, GtoLevels(6, 10, 14)),
  _GtoRow(30, 34, GtoLevels(4, 8, 13)),
  _GtoRow(35, 39, GtoLevels(4, 7, 11)),
  _GtoRow(40, 44, GtoLevels(3, 7, 10)),
  _GtoRow(45, 49, GtoLevels(2, 6, 9)),
  _GtoRow(50, 54, GtoLevels(2, 5, 8)),
  _GtoRow(55, 59, GtoLevels(2, 4, 7)),
];

/// 11 ступень ГТО (возрастная группа до 39 лет включительно, 35–39):
/// сгибание и разгибание рук в упоре лёжа на полу.
const _pushUp11Men = GtoLevels(12, 18, 30);
const _pushUp11Women = GtoLevels(4, 7, 12);

GtoLevels? _lookup(List<_GtoRow> rows, int age) {
  for (final r in rows) {
    if (age >= r.from && age <= r.to) return r.levels;
  }
  return null;
}

/// Норматив ГТО для вида теста (`Подтягивания`, `Отжимания`), пола ('m'|'f')
/// и возраста. `null` — для этого вида/возраста подтверждённых данных нет.
GtoLevels? gtoNormFor({required String kind, required String gender, required int age}) {
  if (age < 18) return null;
  if (kind == 'Подтягивания' && gender == 'm') {
    return _lookup(_pullUpMen, age);
  }
  if (kind == 'Отжимания' && age >= 35 && age <= 39) {
    if (gender == 'm') return _pushUp11Men;
    if (gender == 'f') return _pushUp11Women;
  }
  return null;
}

String gtoNormText(GtoLevels l) =>
    'ГТО: б ${l.bronze} · с ${l.silver} · з ${l.gold} ${l.unit}';
