import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/logic/ai_space_summary.dart';
import 'package:shooting_app/models/fitness_workout.dart';
import 'package:shooting_app/models/nutrition_meal.dart';
import 'package:shooting_app/models/self_report.dart';
import 'package:shooting_app/services/fitness_repository.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/nutrition_service.dart';
import 'package:shooting_app/services/self_report_repository.dart';

Future<LocalDbService> _db() async {
  final db = LocalDbService();
  await db.open(overridePath: ':memory:');
  return db;
}

void main() {
  test('пустая база — сводок нет, контекст не разрастается', () async {
    final db = await _db();
    expect(AiSpaceSummary.build(db), isEmpty);
  });

  test('сводки сжатые: по строке на пространство, без простыней', () async {
    final db = await _db();
    SelfReportRepository(db).save(SelfReport(
      id: 'r1',
      date: DateTime(2026, 12, 10),
      mood: 4,
      energy: 5,
      sleep: 3,
      stress: 2,
      pain: 1,
      appetite: 4,
      focus: 4,
      updatedAt: DateTime.utc(2026, 12, 10, 8),
    ));
    FitnessRepository(db).save(FitnessWorkout(
      id: 'w1',
      occurredAt: DateTime.now().subtract(const Duration(days: 1)),
      title: 'Отжимания',
      sets: 2,
      reps: 20,
      weightKg: 0,
    ));
    NutritionService(db).save(NutritionMeal(
      id: 'm1',
      occurredAt: DateTime.now().subtract(const Duration(hours: 3)),
      description: 'Овсянка',
      grams: 250,
      kcal: 300,
      proteinG: 10,
      fatG: 6,
      carbsG: 45,
      confidence: 1,
      source: 'manual',
    ));

    final notes = AiSpaceSummary.build(db);
    expect(notes.length, lessThanOrEqualTo(AiSpaceSummary.maxLines));
    expect(notes.any((n) => n.startsWith('health.self:')), isTrue);
    expect(notes.any((n) => n.startsWith('health.fitness:')), isTrue);
    expect(notes.any((n) => n.startsWith('health.nutrition:')), isTrue);
    // Одна строка на пространство: без переводов строк внутри.
    for (final n in notes) {
      expect(n.contains('\n'), isFalse);
      expect(n.length, lessThan(220), reason: 'сводка должна быть короткой');
    }
  });

  test('удалённые записи в сводку не попадают', () async {
    final db = await _db();
    final repo = FitnessRepository(db);
    repo.save(FitnessWorkout(
      id: 'w1',
      occurredAt: DateTime.now(),
      title: 'Отжимания',
      sets: 1,
      reps: 10,
      weightKg: 0,
    ));
    repo.delete('w1');
    expect(AiSpaceSummary.build(db).any((n) => n.startsWith('health.fitness:')),
        isFalse);
  });
}
