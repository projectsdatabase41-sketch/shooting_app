import '../models/health_plan.dart';
import 'local_db_service.dart';

/// Планы и результаты тестов: ручные записи, без авто-рекомендаций.
class HealthPlanRepository {
  final LocalDbService db;
  const HealthPlanRepository(this.db);

  List<HealthPlan> plans() {
    final rows = db.db.select(
      'SELECT * FROM health_plans ORDER BY created_at DESC LIMIT 100',
    );
    return [
      for (final r in rows) HealthPlan.fromMap(Map<String, Object?>.from(r))
    ];
  }

  void savePlan(HealthPlan plan) {
    db.db.execute(
      'INSERT INTO health_plans '
      '(id, kind, start, end, target, done, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET kind = excluded.kind, '
      'start = excluded.start, end = excluded.end, target = excluded.target, '
      'done = excluded.done',
      [
        plan.id,
        plan.kind,
        plan.start.toUtc().toIso8601String(),
        plan.end?.toUtc().toIso8601String(),
        plan.target,
        plan.done ? 1 : 0,
        plan.createdAt.toUtc().toIso8601String(),
      ],
    );
  }

  void deletePlan(String id) =>
      db.db.execute('DELETE FROM health_plans WHERE id = ?', [id]);

  List<TestResult> tests() {
    final rows = db.db.select(
      'SELECT * FROM test_results ORDER BY occurred_at DESC LIMIT 200',
    );
    return [
      for (final r in rows) TestResult.fromMap(Map<String, Object?>.from(r))
    ];
  }

  void saveTest(TestResult test) {
    db.db.execute(
      'INSERT INTO test_results '
      '(id, kind, value, unit, occurred_at, note) VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET kind = excluded.kind, '
      'value = excluded.value, unit = excluded.unit, '
      'occurred_at = excluded.occurred_at, note = excluded.note',
      [
        test.id,
        test.kind,
        test.value,
        test.unit,
        test.occurredAt.toUtc().toIso8601String(),
        test.note,
      ],
    );
  }

  void deleteTest(String id) =>
      db.db.execute('DELETE FROM test_results WHERE id = ?', [id]);
}
