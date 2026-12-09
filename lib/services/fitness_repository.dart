import 'package:uuid/uuid.dart';

import '../models/fitness_workout.dart';
import 'local_db_service.dart';

/// Чтение и запись дневника нагрузки (модуль `fitness`).
///
/// Хранилище — локальная SQLite рядом с остальными записями приложения.
/// Синхронизации в общую базу здесь нет намеренно: это персональные записи
/// владельца, а не тренировки стрельбы.
class FitnessRepository {
  final LocalDbService db;
  const FitnessRepository(this.db);

  List<FitnessWorkout> list({int limit = 200}) {
    final rows = db.db.select(
      'SELECT * FROM fitness_workouts ORDER BY occurred_at DESC LIMIT ?',
      [limit],
    );
    return [for (final r in rows) FitnessWorkout.fromMap(Map<String, Object?>.from(r))];
  }

  FitnessWorkout? byId(String id) {
    final rows =
        db.db.select('SELECT * FROM fitness_workouts WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    return FitnessWorkout.fromMap(Map<String, Object?>.from(rows.first));
  }

  FitnessWeekSummary weekSummary(DateTime now) {
    final from = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 6));
    return FitnessWeekSummary.of(list(), from: from);
  }

  String add(FitnessWorkout workout) =>
      save(workout.copyWith(updatedAt: DateTime.now()));

  String save(FitnessWorkout workout) {
    db.db.execute(
      'INSERT INTO fitness_workouts '
      '(id, occurred_at, title, sets, reps, weight_kg, rpe, note, updated_at, '
      'activity, duration_min) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET occurred_at = excluded.occurred_at, '
      'title = excluded.title, sets = excluded.sets, reps = excluded.reps, '
      'weight_kg = excluded.weight_kg, rpe = excluded.rpe, '
      'note = excluded.note, updated_at = excluded.updated_at, '
      'activity = excluded.activity, duration_min = excluded.duration_min',
      [
        workout.id,
        workout.occurredAt.toUtc().toIso8601String(),
        workout.title,
        workout.sets,
        workout.reps,
        workout.weightKg,
        workout.rpe,
        workout.note,
        (workout.updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
        workout.activityType.key,
        workout.durationMin,
      ],
    );
    return workout.id;
  }

  void delete(String id) =>
      db.db.execute('DELETE FROM fitness_workouts WHERE id = ?', [id]);

  static String newId() => const Uuid().v4();
}
