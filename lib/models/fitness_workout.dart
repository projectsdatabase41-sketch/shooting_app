/// Тип нагрузки: силовая, кардио или растяжка. От него зависит, как считать
/// объём: для силовой это подходы×повторы×вес, для кардио и растяжки — время.
enum FitnessActivityType {
  strength('strength', 'Силовая'),
  cardio('cardio', 'Кардио'),
  stretch('stretch', 'Растяжка');

  final String key;
  final String title;
  const FitnessActivityType(this.key, this.title);

  static FitnessActivityType byKey(String key) => values.firstWhere(
        (t) => t.key == key,
        orElse: () => FitnessActivityType.strength,
      );
}

/// Запись дневника нагрузки пространства «Здоровье».
///
/// Обычная персональная запись, не медицинские данные: упражнение, подходы,
/// повторы, вес снаряда и субъективная тяжесть (RPE). Диагнозов, лекарств и
/// витальных показателей здесь нет — для них отдельный контур `health`.
class FitnessWorkout {
  final String id;
  final DateTime occurredAt;
  final String title;
  final int sets;
  final int reps;
  final double weightKg;

  /// Тип нагрузки и длительность (для кардио/растяжки).
  final FitnessActivityType activityType;
  final int? durationMin;
  final double? rpe;
  final String note;
  final DateTime? updatedAt;

  const FitnessWorkout({
    required this.id,
    required this.occurredAt,
    required this.title,
    required this.sets,
    required this.reps,
    required this.weightKg,
    this.activityType = FitnessActivityType.strength,
    this.durationMin,
    this.rpe,
    this.note = '',
    this.updatedAt,
  });

  /// Объём нагрузки: подходы × повторы × вес, кг.
  double get volumeKg => sets * reps * weightKg;

  FitnessWorkout copyWith({
    DateTime? occurredAt,
    String? title,
    int? sets,
    int? reps,
    double? weightKg,
    FitnessActivityType? activityType,
    int? durationMin,
    double? rpe,
    String? note,
    DateTime? updatedAt,
  }) =>
      FitnessWorkout(
        id: id,
        occurredAt: occurredAt ?? this.occurredAt,
        title: title ?? this.title,
        sets: sets ?? this.sets,
        reps: reps ?? this.reps,
        weightKg: weightKg ?? this.weightKg,
        activityType: activityType ?? this.activityType,
        durationMin: durationMin ?? this.durationMin,
        rpe: rpe ?? this.rpe,
        note: note ?? this.note,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'title': title,
        'sets': sets,
        'reps': reps,
        'weight_kg': weightKg,
        'activity': activityType.key,
        'duration_min': durationMin,
        'rpe': rpe,
        'note': note,
        'updated_at':
            (updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
      };

  static FitnessWorkout fromMap(Map<String, Object?> m) => FitnessWorkout(
        id: '${m['id']}',
        occurredAt: DateTime.parse('${m['occurred_at']}').toLocal(),
        title: '${m['title'] ?? ''}',
        sets: (m['sets'] as num?)?.toInt() ?? 0,
        reps: (m['reps'] as num?)?.toInt() ?? 0,
        weightKg: (m['weight_kg'] as num?)?.toDouble() ?? 0,
        activityType: FitnessActivityType.byKey(''),
        durationMin: (m['duration_min'] as num?)?.toInt(),
        rpe: (m['rpe'] as num?)?.toDouble(),
        note: '${m['note'] ?? ''}',
        updatedAt: m['updated_at'] == null
            ? null
            : DateTime.parse('${m['updated_at']}').toLocal(),
      );
}

/// Недельный итог дневника: сколько записей, подходов и объёма.
class FitnessWeekSummary {
  final int workouts;
  final int sets;
  final double volumeKg;

  /// Сколько записей каждого типа нагрузки за период.
  final Map<FitnessActivityType, int> byType;

  const FitnessWeekSummary({
    required this.workouts,
    required this.sets,
    required this.volumeKg,
    this.byType = const {},
  });

  static const empty = FitnessWeekSummary(
      workouts: 0, sets: 0, volumeKg: 0, byType: {});

  /// Считает итог за 7 дней, начиная с [from] включительно.
  static FitnessWeekSummary of(
    Iterable<FitnessWorkout> workouts, {
    required DateTime from,
  }) {
    var count = 0;
    var sets = 0;
    var volume = 0.0;
    final byType = <FitnessActivityType, int>{};
    for (final w in workouts) {
      if (w.occurredAt.isBefore(from)) continue;
      count++;
      sets += w.sets;
      volume += w.volumeKg;
      byType[w.activityType] = (byType[w.activityType] ?? 0) + 1;
    }
    return FitnessWeekSummary(
      workouts: count,
      sets: sets,
      volumeKg: volume,
      byType: byType,
    );
  }
}
