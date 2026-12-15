import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/nutrition_dish.dart';
import '../models/nutrition_meal.dart';
import 'ai_service.dart';
import 'ai_settings.dart';
import 'local_db_service.dart';

/// Инструкция по подсчёту калорий. Та же, что лежит в личной базе
/// (`ai_instructions`, ключ `nutrition.calories`), чтобы ИИ, подключённый
/// плагином Supabase, считал по ней; здесь — локальная копия на случай
/// отсутствия сети и личной базы.
const kCalorieInstruction = 'Ты — анализатор калорий персонального дневника '
    'питания. По описанию приёма пищи верни ТОЛЬКО JSON без пояснений и без '
    'markdown. Схема: {"dish": string, "grams": number, "kcal": number, '
    '"protein_g": number, "fat_g": number, "carbs_g": number, '
    '"confidence": number, "assumptions": string}. Правила: 1) если вес порции '
    'не указан — оцени типичную порцию и перечисли допущения в assumptions; '
    '2) точность: домашнее блюдо ±20 %, ресторан ±30 %, упаковка с этикеткой — '
    'по этикетке; 3) confidence от 0 до 1, ниже 0,7 — значение приблизительное; '
    '4) не выдумывай бренды и состав, которых нет в описании; 5) не давай '
    'медицинских советов и оценок пользы; 6) калории — целые, макросы — с одним '
    'знаком после запятой; 7) если описание непонятно, верни {"error": "чего не '
    'хватает"} вместо догадки; 8) составные блюда разбирай на компоненты в '
    'assumptions, а не в отдельные поля.';

/// Дневник питания: хранение и оценка КБЖУ.
class NutritionService {
  final LocalDbService db;
  const NutritionService(this.db);

  List<NutritionMeal> list({int limit = 300}) {
    final rows = db.db.select(
      'SELECT * FROM nutrition_meals WHERE deleted_at IS NULL '
      'ORDER BY occurred_at DESC LIMIT ?',
      [limit],
    );
    return [
      for (final r in rows)
        NutritionMeal.fromMap(Map<String, Object?>.from(r))
    ];
  }

  NutritionWeekSummary weekSummary() {
    final from = DateTime.now().subtract(const Duration(days: 6));
    return NutritionWeekSummary.of(list(), from: from);
  }

  void save(NutritionMeal meal) {
    db.db.execute(
      'INSERT INTO nutrition_meals '
      '(id, occurred_at, description, grams, kcal, protein_g, fat_g, carbs_g, '
      'confidence, source) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET occurred_at = excluded.occurred_at, '
      'description = excluded.description, grams = excluded.grams, '
      'kcal = excluded.kcal, protein_g = excluded.protein_g, '
      'fat_g = excluded.fat_g, carbs_g = excluded.carbs_g, '
      'confidence = excluded.confidence, source = excluded.source',
      [
        meal.id,
        meal.occurredAt.toUtc().toIso8601String(),
        meal.description,
        meal.grams,
        meal.kcal,
        meal.proteinG,
        meal.fatG,
        meal.carbsG,
        meal.confidence,
        meal.source,
      ],
    );
  }

  /// Мягкое удаление: tombstone для синхронизации (ревью Синего).
  void delete(String id) {
    final now = DateTime.now().toUtc().toIso8601String();
    db.db.execute(
        'UPDATE nutrition_meals SET deleted_at = ?, updated_at = ? WHERE id = ?',
        [now, now, id]);
  }

  static String newId() => const Uuid().v4();

  // ---- Личные блюда ----

  List<NutritionDish> dishes() {
    final rows = db.db.select(
      'SELECT * FROM nutrition_dishes WHERE deleted_at IS NULL '
      'ORDER BY created_at DESC LIMIT 200',
    );
    return [
      for (final r in rows) NutritionDish.fromMap(Map<String, Object?>.from(r))
    ];
  }

  void saveDish(NutritionDish dish) {
    db.db.execute(
      'INSERT INTO nutrition_dishes (id, name, kcal_per_100g, '
      'protein_per_100g, fat_per_100g, carbs_per_100g, default_portion_g, '
      'created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET name = excluded.name, '
      'kcal_per_100g = excluded.kcal_per_100g, '
      'protein_per_100g = excluded.protein_per_100g, '
      'fat_per_100g = excluded.fat_per_100g, '
      'carbs_per_100g = excluded.carbs_per_100g, '
      'default_portion_g = excluded.default_portion_g',
      [
        dish.id,
        dish.name,
        dish.kcalPer100g,
        dish.proteinPer100g,
        dish.fatPer100g,
        dish.carbsPer100g,
        dish.defaultPortionG,
        dish.createdAt.toUtc().toIso8601String(),
      ],
    );
  }

  /// Мягкое удаление: tombstone для синхронизации (ревью Синего).
  void deleteDish(String id) {
    final now = DateTime.now().toUtc().toIso8601String();
    db.db.execute(
        'UPDATE nutrition_dishes SET deleted_at = ?, updated_at = ? WHERE id = ?',
        [now, now, id]);
  }

  /// Приём пищи из блюда и веса порции: КБЖУ пересчитывается с 100 г.
  static NutritionMeal mealFromDish(NutritionDish dish, double grams) {
    final k = grams / 100.0;
    return NutritionMeal(
      id: newId(),
      occurredAt: DateTime.now(),
      description: dish.name,
      grams: grams,
      kcal: dish.kcalPer100g * k,
      proteinG: dish.proteinPer100g * k,
      fatG: dish.fatPer100g * k,
      carbsG: dish.carbsPer100g * k,
      confidence: 1,
      source: 'dish',
    );
  }

  /// Оценка КБЖУ через ИИ по инструкции. Возвращает запись или бросает
  /// [AiException]; нечисловые ответы отвергаются.
  Future<NutritionMeal> estimate(String description) async {
    final text = description.trim();
    if (text.isEmpty) throw AiException('Пустое описание еды');
    // Отзыв 19: оценка бутерброда ждала до 45 с. Ограничиваем ожидание и
    // честно говорим, что можно ввести значения вручную.
    final reply = await AiService(AiSettings(db))
        .ask(
          systemPrompt: kCalorieInstruction,
          contextBlock: 'Приём пищи: $text',
          history: const [],
          json: true,
        )
        .timeout(const Duration(seconds: 25), onTimeout: () {
      throw AiException(
          'ИИ не ответил за 25 секунд — попробуйте ещё раз или введите значения вручную');
    });
    final data = _decode(reply.text);
    if (data == null) {
      throw AiException('ИИ ответил не по схеме: ${reply.text.substring(0, reply.text.length.clamp(0, 120))}');
    }
    if (data['error'] != null) {
      throw AiException('ИИ просит уточнить: ${data['error']}');
    }
    double numOf(String key) {
      final v = data[key];
      if (v is num) return v.toDouble();
      return double.tryParse('${v ?? ''}'.replaceAll(',', '.')) ?? 0;
    }

    return NutritionMeal(
      id: newId(),
      occurredAt: DateTime.now(),
      description: '${data['dish'] ?? text}',
      grams: numOf('grams'),
      kcal: numOf('kcal'),
      proteinG: numOf('protein_g'),
      fatG: numOf('fat_g'),
      carbsG: numOf('carbs_g'),
      confidence: numOf('confidence'),
      source: 'ai',
    );
  }

  static Map<String, dynamic>? _decode(String raw) {
    var s = raw.trim();
    // Модель иногда отвечает в ```json ... ``` — снимаем забор.
    if (s.startsWith('```')) {
      s = s.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      final end = s.lastIndexOf('```');
      if (end >= 0) s = s.substring(0, end);
      s = s.trim();
    }
    try {
      final decoded = jsonDecode(s);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    // Ищем первый {...} на случай текста вокруг JSON.
    final start = s.indexOf('{');
    final end = s.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final decoded = jsonDecode(s.substring(start, end + 1));
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {}
    }
    return null;
  }
}
