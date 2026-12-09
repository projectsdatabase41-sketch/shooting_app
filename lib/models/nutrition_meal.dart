/// Приём пищи с оценкой КБЖУ. Обычная персональная запись — не медицинские
/// данные: ни диагнозов, ни назначений здесь нет.
class NutritionMeal {
  final String id;
  final DateTime occurredAt;
  final String description;
  final double grams;
  final double kcal;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double confidence;
  final String source; // ai | manual | label

  const NutritionMeal({
    required this.id,
    required this.occurredAt,
    required this.description,
    this.grams = 0,
    this.kcal = 0,
    this.proteinG = 0,
    this.fatG = 0,
    this.carbsG = 0,
    this.confidence = 0,
    this.source = 'manual',
  });

  bool get approximate => confidence > 0 && confidence < 0.7;

  /// Название приёма по времени суток: завтрак/обед/ужин/перекус.
  /// Хранить не нужно, оно выводится из времени приёма.
  String get mealLabel {
    final h = occurredAt.hour;
    if (h >= 5 && h < 11) return 'Завтрак';
    if (h >= 11 && h < 16) return 'Обед';
    if (h >= 16 && h < 22) return 'Ужин';
    return 'Перекус';
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'description': description,
        'grams': grams,
        'kcal': kcal,
        'protein_g': proteinG,
        'fat_g': fatG,
        'carbs_g': carbsG,
        'confidence': confidence,
        'source': source,
      };

  static NutritionMeal fromMap(Map<String, Object?> m) => NutritionMeal(
        id: '${m['id']}',
        occurredAt: DateTime.parse('${m['occurred_at']}').toLocal(),
        description: '${m['description'] ?? ''}',
        grams: (m['grams'] as num?)?.toDouble() ?? 0,
        kcal: (m['kcal'] as num?)?.toDouble() ?? 0,
        proteinG: (m['protein_g'] as num?)?.toDouble() ?? 0,
        fatG: (m['fat_g'] as num?)?.toDouble() ?? 0,
        carbsG: (m['carbs_g'] as num?)?.toDouble() ?? 0,
        confidence: (m['confidence'] as num?)?.toDouble() ?? 0,
        source: '${m['source'] ?? 'manual'}',
      );
}

/// Недельный итог по питанию.
class NutritionWeekSummary {
  final int meals;
  final double kcal;
  final double proteinG;
  final double fatG;
  final double carbsG;

  const NutritionWeekSummary({
    required this.meals,
    required this.kcal,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
  });

  static const empty = NutritionWeekSummary(
      meals: 0, kcal: 0, proteinG: 0, fatG: 0, carbsG: 0);

  double get kcalPerDay => meals == 0 ? 0 : kcal / 7;

  static NutritionWeekSummary of(Iterable<NutritionMeal> meals,
      {required DateTime from}) {
    var n = 0;
    var kcal = 0.0, p = 0.0, f = 0.0, c = 0.0;
    for (final m in meals) {
      if (m.occurredAt.isBefore(from)) continue;
      n++;
      kcal += m.kcal;
      p += m.proteinG;
      f += m.fatG;
      c += m.carbsG;
    }
    return NutritionWeekSummary(
        meals: n, kcal: kcal, proteinG: p, fatG: f, carbsG: c);
  }
}
