/// Нормативы физтестов для «Планов здоровья» — СПРАВОЧНО, не нормативы ГТО.
/// Источники (неофициальные фитнес-таблицы): docs/test-norms.md —
/// kiozk.ru (отжимания, приседания, подтягивания) и strengthlevel.com
/// (планка, жим лёжа). Собрано 22.12.2026.
///
/// «Отжимания», «Приседания», «Подтягивания» — по полу ('m'|'f') и
/// возрастной группе; норма — нижняя граница диапазона. У женщин
/// «Подтягивания» — статический вис в секундах. «Планка» — strengthlevel
/// по возрасту без учёта пола (таблица для мужчин, как в docs), уровни
/// Beg/Nov/Int/Adv/Elite в секундах. «Жим» — strengthlevel по возрасту,
/// фунты переведены в кг (×0.4536).
library;

/// Уровень strengthlevel: название и порог (раз | с | кг).
class TestNormLevel {
  final String name; // 'Beg' | 'Nov' | 'Int' | 'Adv' | 'Elite'
  final double value;
  const TestNormLevel(this.name, this.value);
}

/// Норматив одного вида теста для конкретного пола и возраста.
class TestNorm {
  final String kind; // вид из TestResult.kinds
  final String gender; // 'm' | 'f' | '' — тест не зависит от пола
  final String ageLabel; // '20–29 лет', '30 лет' и т.п.
  final double? minValue; // нижняя граница диапазона (раз | с)
  final double? maxValue; // верхняя граница диапазона
  final String unit; // 'раз' | 'с' | 'кг'
  /// Уровни strengthlevel (планка, жим); пусто для диапазонных тестов.
  final List<TestNormLevel> levels;

  const TestNorm({
    required this.kind,
    required this.gender,
    required this.ageLabel,
    this.minValue,
    this.maxValue,
    required this.unit,
    this.levels = const [],
  });

  TestNormLevel? level(String name) {
    for (final l in levels) {
      if (l.name == name) return l;
    }
    return null;
  }

  /// Значение линии нормы на графике: нижняя граница диапазона либо порог
  /// уровня Novice (планка, жим).
  double? get referenceValue => minValue ?? level('Nov')?.value;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

  /// Подпись, напр. «20–29 лет: 22–29 раз».
  String get caption {
    if (levels.isNotEmpty) {
      final parts = [for (final l in levels) '${l.name} ${_fmt(l.value)}'];
      return '$ageLabel: ${parts.join(' · ')} $unit';
    }
    if (kind == 'Подтягивания' && gender == 'f') {
      return '$ageLabel: вис ${_fmt(minValue!)} $unit';
    }
    final min = minValue, max = maxValue;
    if (min != null && max != null && min != max) {
      return '$ageLabel: ${_fmt(min)}–${_fmt(max)} $unit';
    }
    return '$ageLabel: ${_fmt(min ?? max!)} $unit';
  }
}

// Возрастные группы кiozk.ru: индекс -> подпись.
const _rangeLabels = ['20–29 лет', '30–39 лет', '40–49 лет', '50–59 лет', '60+ лет'];

int _rangeGroupIndex(int age) {
  // Младше 20 данных нет — берём ближайшую (первую) группу.
  if (age < 30) return 0;
  if (age < 40) return 1;
  if (age < 50) return 2;
  if (age < 60) return 3;
  return 4;
}

// Отжимания, раз: пол -> [20–29, 30–39, 40–49, 50–59, 60+] (мин, макс).
const _pushups = <String, List<(int, int)>>{
  'm': [(22, 29), (17, 21), (13, 16), (10, 12), (8, 10)],
  'f': [(15, 20), (12, 16), (11, 14), (7, 10), (5, 11)],
};

// Приседания, раз: пол -> группы (мин, макс).
const _squats = <String, List<(int, int)>>{
  'm': [(45, 50), (40, 44), (35, 39), (30, 34), (20, 29)],
  'f': [(40, 45), (35, 39), (30, 34), (25, 29), (15, 24)],
};

// Подтягивания, раз (мужчины) и вис, сек (женщины) — по группам.
const _pullupsM = <(int, int)>[(8, 12), (6, 10), (4, 7), (2, 4), (1, 2)];
const _pullupsFHangSec = <int>[30, 25, 20, 15, 10];

const _levelNames = ['Beg', 'Nov', 'Int', 'Adv', 'Elite'];

// Планка, сек (strengthlevel, мужчины, по возрасту; в docs — без учёта пола):
// возраст -> [Beg, Nov, Int, Adv, Elite].
const _plankSec = <(int, List<int>)>[
  (15, [9, 32, 64, 101, 141]),
  (20, [11, 37, 73, 115, 161]),
  (25, [11, 38, 75, 118, 166]),
  (30, [11, 38, 75, 118, 166]),
  (35, [11, 38, 75, 118, 166]),
  (40, [11, 38, 75, 118, 166]),
  (45, [11, 38, 75, 118, 166]),
  (50, [11, 38, 75, 118, 166]),
  (55, [10, 35, 69, 109, 153]),
  (60, [9, 32, 64, 101, 141]),
  (65, [9, 30, 60, 94, 132]),
  (70, [8, 28, 56, 88, 123]),
  (75, [8, 27, 53, 83, 116]),
  (80, [7, 25, 50, 78, 109]),
  (85, [7, 24, 47, 74, 103]),
  (90, [7, 23, 45, 70, 98]),
];

// Жим лёжа, фунты (strengthlevel, по возрасту): возраст -> [Beg..Elite].
// Строка 40 охватывает 20–40 лет.
const _benchLb = <(int, List<int>)>[
  (40, [107, 154, 212, 280, 353]),
  (45, [101, 146, 201, 265, 335]),
  (50, [95, 136, 188, 248, 313]),
  (55, [87, 126, 173, 229, 289]),
  (60, [80, 115, 158, 209, 264]),
  (65, [72, 104, 143, 189, 239]),
  (70, [65, 94, 129, 170, 215]),
];

const _lbToKg = 0.4536;

(int, List<int>) _nearestAgeRow(List<(int, List<int>)> rows, int age) {
  var best = rows.first;
  for (final r in rows) {
    if ((r.$1 - age).abs() < (best.$1 - age).abs()) best = r;
  }
  return best;
}

List<TestNormLevel> _levels(List<int> values, {double Function(int)? convert}) => [
      for (var i = 0; i < _levelNames.length; i++)
        TestNormLevel(_levelNames[i],
            convert == null ? values[i].toDouble() : convert(values[i])),
    ];

/// Норматив для теста [kind] по полу [gender] ('m'|'f') и возрасту [age]
/// (лет). null, если норматива нет (неизвестный вид теста, пол не задан
/// там, где он нужен).
TestNorm? normFor({
  required String kind,
  required String gender,
  required int age,
}) {
  switch (kind) {
    case 'Отжимания':
    case 'Приседания':
      if (gender != 'm' && gender != 'f') return null;
      final table = kind == 'Отжимания' ? _pushups : _squats;
      final i = _rangeGroupIndex(age);
      final range = table[gender]![i];
      return TestNorm(
        kind: kind,
        gender: gender,
        ageLabel: _rangeLabels[i],
        minValue: range.$1.toDouble(),
        maxValue: range.$2.toDouble(),
        unit: 'раз',
      );
    case 'Подтягивания':
      if (gender != 'm' && gender != 'f') return null;
      final i = _rangeGroupIndex(age);
      if (gender == 'f') {
        // У женщин — статический вис, сек.
        final sec = _pullupsFHangSec[i];
        return TestNorm(
          kind: kind,
          gender: 'f',
          ageLabel: _rangeLabels[i],
          minValue: sec.toDouble(),
          maxValue: sec.toDouble(),
          unit: 'с',
        );
      }
      final range = _pullupsM[i];
      return TestNorm(
        kind: kind,
        gender: 'm',
        ageLabel: _rangeLabels[i],
        minValue: range.$1.toDouble(),
        maxValue: range.$2.toDouble(),
        unit: 'раз',
      );
    case 'Планка':
      // strengthlevel по возрасту, без учёта пола (как в docs/test-norms.md).
      final row = _nearestAgeRow(_plankSec, age);
      return TestNorm(
        kind: kind,
        gender: '',
        ageLabel: '${row.$1} лет',
        unit: 'с',
        levels: _levels(row.$2),
      );
    case 'Жим':
      // strengthlevel по возрасту, фунты -> кг.
      final row = _nearestAgeRow(_benchLb, age);
      return TestNorm(
        kind: kind,
        gender: '',
        ageLabel: row.$1 == 40 ? '20–40 лет' : '${row.$1} лет',
        unit: 'кг',
        levels: _levels(row.$2, convert: (lb) {
          final kg = lb * _lbToKg;
          return (kg * 10).round() / 10;
        }),
      );
  }
  return null;
}

/// Короткая подпись норматива, напр. «20–29 лет: 22–29 раз»; null, если
/// норматива нет. См. [normFor].
String? normText({
  required String kind,
  required String gender,
  required int age,
}) =>
    normFor(kind: kind, gender: gender, age: age)?.caption;
