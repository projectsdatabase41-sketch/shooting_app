/// Блюдо из личного списка пользователя. Хранит КБЖУ на 100 г и типичную
/// порцию — по ним приём пищи пересчитывается на конкретный вес.
///
/// Справочник продуктов не строим: блюда создаёт сам пользователь, готовые
/// библиотеки из интернета не подключаем.
class NutritionDish {
  final String id;
  final String name;
  final double kcalPer100g;
  final double proteinPer100g;
  final double fatPer100g;
  final double carbsPer100g;
  final double defaultPortionG;
  final DateTime createdAt;

  const NutritionDish({
    required this.id,
    required this.name,
    required this.kcalPer100g,
    this.proteinPer100g = 0,
    this.fatPer100g = 0,
    this.carbsPer100g = 0,
    this.defaultPortionG = 100,
    required this.createdAt,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'kcal_per_100g': kcalPer100g,
        'protein_per_100g': proteinPer100g,
        'fat_per_100g': fatPer100g,
        'carbs_per_100g': carbsPer100g,
        'default_portion_g': defaultPortionG,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  static NutritionDish fromMap(Map<String, Object?> m) => NutritionDish(
        id: '${m['id']}',
        name: '${m['name'] ?? ''}',
        kcalPer100g: (m['kcal_per_100g'] as num?)?.toDouble() ?? 0,
        proteinPer100g: (m['protein_per_100g'] as num?)?.toDouble() ?? 0,
        fatPer100g: (m['fat_per_100g'] as num?)?.toDouble() ?? 0,
        carbsPer100g: (m['carbs_per_100g'] as num?)?.toDouble() ?? 0,
        defaultPortionG: (m['default_portion_g'] as num?)?.toDouble() ?? 100,
        createdAt: DateTime.tryParse('${m['created_at']}')?.toLocal() ??
            DateTime.now(),
      );

  /// Пресеты порций для быстрого ввода.
  static const portions = <double>[50, 100, 150, 200];
}
