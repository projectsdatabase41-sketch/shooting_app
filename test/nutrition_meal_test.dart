import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/nutrition_meal.dart';

NutritionMeal m({
  required DateTime at,
  double kcal = 500,
  double p = 20,
  double f = 15,
  double c = 60,
  double confidence = 0.8,
}) =>
    NutritionMeal(
      id: 'id-${at.millisecondsSinceEpoch}-$kcal',
      occurredAt: at,
      description: 'Обед',
      kcal: kcal,
      proteinG: p,
      fatG: f,
      carbsG: c,
      confidence: confidence,
    );

void main() {
  test('недельный итог считает только записи с даты', () {
    final from = DateTime(2026, 12, 2);
    final week = NutritionWeekSummary.of([
      m(at: DateTime(2026, 12, 1), kcal: 300),
      m(at: DateTime(2026, 12, 2), kcal: 400),
      m(at: DateTime(2026, 12, 8), kcal: 700),
    ], from: from);
    expect(week.meals, 2);
    expect(week.kcal, 1100);
    expect(week.kcalPerDay, closeTo(1100 / 7, 0.001));
  });

  test('приблизительная оценка — confidence ниже 0.7', () {
    expect(m(at: DateTime(2026, 12, 5), confidence: 0.5).approximate, isTrue);
    expect(m(at: DateTime(2026, 12, 5), confidence: 0.8).approximate, isFalse);
    expect(m(at: DateTime(2026, 12, 5), confidence: 0).approximate, isFalse);
  });

  test('toMap/fromMap сохраняют КБЖУ', () {
    final x = NutritionMeal(
      id: 'a',
      occurredAt: DateTime(2026, 12, 5, 13, 30),
      description: 'Борщ и хлеб',
      grams: 450,
      kcal: 320,
      proteinG: 9.5,
      fatG: 12.2,
      carbsG: 41.7,
      confidence: 0.62,
      source: 'ai',
    );
    final y = NutritionMeal.fromMap(x.toMap());
    expect(y.description, 'Борщ и хлеб');
    expect(y.grams, 450);
    expect(y.kcal, 320);
    expect(y.proteinG, 9.5);
    expect(y.carbsG, 41.7);
    expect(y.confidence, 0.62);
    expect(y.source, 'ai');
  });

  test('пустой недельный итог', () {
    final s = NutritionWeekSummary.of(const [], from: DateTime(2026, 12, 1));
    expect(s.meals, 0);
    expect(s.kcalPerDay, 0);
  });
}
