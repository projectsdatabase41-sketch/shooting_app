/// Самочувствие за день: семь шкал 1–5 и заметка. Это самоотчёт, а не
/// клиническая оценка: ни диагнозов, ни МКБ, только «как я себя чувствую».
class SelfReport {
  final String id;
  final DateTime date; // день, к которому относится запись
  final int mood; // настроение
  final int energy; // энергия
  final int sleep; // сон
  final int stress; // стресс
  final int pain; // боль
  final int appetite; // аппетит
  final int focus; // концентрация
  final String note;
  final DateTime updatedAt;

  const SelfReport({
    required this.id,
    required this.date,
    required this.mood,
    required this.energy,
    required this.sleep,
    required this.stress,
    required this.pain,
    required this.appetite,
    required this.focus,
    this.note = '',
    required this.updatedAt,
  });

  static const scales = <String>[
    'mood',
    'energy',
    'sleep',
    'stress',
    'pain',
    'appetite',
    'focus',
  ];

  /// Подписи к значениям шкал (отзыв 17: «стресс 5 — это хорошо или ужас?»).
  ///
  /// Направление разное: у стресса и боли 1 — хорошо, 5 — плохо; у остальных
  /// наоборот. Подписи показываются прямо у слайдера.
  static const scaleHints = <String, List<String>>{
    'mood': ['плохое', 'так себе', 'обычное', 'хорошее', 'отличное'],
    'energy': ['нет сил', 'мало', 'средне', 'бодро', 'полон сил'],
    'sleep': ['не спал', 'рваный', 'средний', 'хороший', 'отличный'],
    // 5 здесь — ХУЖЕ, чем 1.
    'stress': ['спокоен', 'лёгкий', 'средний', 'сильный', 'очень сильный'],
    'pain': ['нет', 'слабая', 'средняя', 'сильная', 'нестерпимая'],
    'appetite': ['нет', 'слабый', 'средний', 'хороший', 'отличный'],
    'focus': ['рассеян', 'слабая', 'средняя', 'хорошая', 'отличная'],
  };

  /// У шкалы обратное направление: больше — хуже.
  static const invertedScales = {'stress', 'pain'};
  static const scaleTitles = <String, String>{
    'mood': 'Настроение',
    'energy': 'Энергия',
    'sleep': 'Сон',
    'stress': 'Стресс',
    'pain': 'Боль',
    'appetite': 'Аппетит',
    'focus': 'Концентрация',
  };

  Map<String, int> get values => {
        'mood': mood,
        'energy': energy,
        'sleep': sleep,
        'stress': stress,
        'pain': pain,
        'appetite': appetite,
        'focus': focus,
      };

  /// Средний балл «чем больше, тем лучше»: у стресса и боли шкала обратная
  /// (1 — хорошо, 5 — плохо), поэтому они переворачиваются (отзыв 20).
  double get average => values.entries.fold<int>(
          0,
          (a, e) =>
              a +
              (SelfReport.invertedScales.contains(e.key)
                  ? 6 - e.value
                  : e.value)) /
      SelfReport.scales.length;

  Map<String, Object?> toMap() => {
        'id': id,
        'day': dayKey(date),
        for (final k in scales) k: values[k],
        'note': note,
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  static String dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static SelfReport fromMap(Map<String, Object?> m) => SelfReport(
        id: '${m['id']}',
        date: DateTime.tryParse('${m['day']}') ?? DateTime.now(),
        mood: (m['mood'] as num?)?.toInt() ?? 3,
        energy: (m['energy'] as num?)?.toInt() ?? 3,
        sleep: (m['sleep'] as num?)?.toInt() ?? 3,
        stress: (m['stress'] as num?)?.toInt() ?? 3,
        pain: (m['pain'] as num?)?.toInt() ?? 3,
        appetite: (m['appetite'] as num?)?.toInt() ?? 3,
        focus: (m['focus'] as num?)?.toInt() ?? 3,
        note: '${m['note'] ?? ''}',
        updatedAt: DateTime.tryParse('${m['updated_at']}')?.toLocal() ??
            DateTime.now(),
      );
}

/// Средние шкалы за период: сумма и число дней, чтобы экран всегда мог
/// показать n и не рисовать тренд на двух точках.
class SelfReportAverages {
  final int days;
  final Map<String, double> byScale;

  const SelfReportAverages({required this.days, required this.byScale});

  static const empty = SelfReportAverages(days: 0, byScale: {});

  double get overall {
    if (byScale.isEmpty) return 0;
    var sum = 0.0;
    var n = 0;
    for (final e in byScale.entries) {
      // Стресс и боль: низкий уровень — это хорошо (отзыв 20).
      sum += SelfReport.invertedScales.contains(e.key) ? 6 - e.value : e.value;
      n++;
    }
    return n == 0 ? 0 : sum / n;
  }

  static SelfReportAverages of(Iterable<SelfReport> reports,
      {required DateTime from}) {
    final list = [
      for (final r in reports)
        if (!r.date.isBefore(DateTime(from.year, from.month, from.day))) r
    ];
    if (list.isEmpty) return empty;
    final sums = <String, double>{};
    for (final r in list) {
      for (final v in r.values.entries) {
        sums[v.key] = (sums[v.key] ?? 0) + v.value;
      }
    }
    return SelfReportAverages(
      days: list.length,
      byScale: {for (final e in sums.entries) e.key: e.value / list.length},
    );
  }
}
