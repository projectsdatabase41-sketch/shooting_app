import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/nutrition_dish.dart';
import 'package:shooting_app/services/nutrition_service.dart';

void main() {
  test('приём из блюда пересчитывает КБЖУ по весу', () {
    final dish = NutritionDish(
      id: 'd1',
      name: 'Гречка с маслом',
      kcalPer100g: 150,
      proteinPer100g: 4.5,
      fatPer100g: 5.0,
      carbsPer100g: 20.0,
      defaultPortionG: 200,
      createdAt: DateTime(2026, 12, 9),
    );
    final meal = NutritionService.mealFromDish(dish, 200);
    expect(meal.description, 'Гречка с маслом');
    expect(meal.kcal, 300);
    expect(meal.proteinG, closeTo(9.0, 0.001));
    expect(meal.fatG, closeTo(10.0, 0.001));
    expect(meal.carbsG, closeTo(40.0, 0.001));
    expect(meal.source, 'dish');
    expect(meal.confidence, 1);
  });

  test('порции-пресеты заданы и положительные', () {
    expect(NutritionDish.portions, [50, 100, 150, 200]);
    expect(NutritionDish.portions.every((g) => g > 0), isTrue);
  });

  test('блюдо переживает toMap/fromMap', () {
    final dish = NutritionDish(
      id: 'd2',
      name: 'Омлет',
      kcalPer100g: 120,
      proteinPer100g: 8,
      fatPer100g: 7,
      carbsPer100g: 2,
      defaultPortionG: 150,
      createdAt: DateTime(2026, 12, 9),
    );
    final back = NutritionDish.fromMap(dish.toMap());
    expect(back.name, 'Омлет');
    expect(back.kcalPer100g, 120);
    expect(back.defaultPortionG, 150);
  });
}
