import '../services/fitness_repository.dart';
import '../services/health_plan_repository.dart';
import '../services/health_repository.dart';
import '../services/local_db_service.dart';
import '../services/nutrition_service.dart';
import '../services/self_report_repository.dart';

/// Короткие сводки по пространствам для контекста ИИ.
///
/// Решение владельца 11.12: из главного экрана ИИ видит все пространства, из
/// тренировки — акцент на ней, а остальное отделено, чтобы не жечь токены, но
/// остаётся доступным по уточнению. Здесь — ровно та «папка с папками»:
/// несколько строк на пространство, без простыней.
///
/// Формат намеренно сжатый: одна строка на пространство, только цифры и даты.
/// Подробности ассистент запрашивает через инструменты, если человек спросит.
class AiSpaceSummary {
  AiSpaceSummary._();

  /// Сколько строк максимум отдаём (по одной на пространство).
  static const maxLines = 8;

  static List<String> build(LocalDbService db) {
    final out = <String>[];
    try {
      final med = HealthRepository(db).list();
      if (med.isNotEmpty) {
        final last = med.first.occurredAt;
        out.add('health.medical: records=${med.length} | last=${_d(last)} | '
            'disciples=${med.map((r) => r.discipline.key).toSet().take(6).join(',')}');
      }
      final reports = SelfReportRepository(db).list(limit: 30);
      if (reports.isNotEmpty) {
        final avg = reports.take(7);
        double mean(Iterable<int> v) =>
            v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length;
        out.add('health.self: days=${reports.length} | last7_avg='
            'mood:${mean(avg.map((r) => r.mood)).toStringAsFixed(1)},'
            'energy:${mean(avg.map((r) => r.energy)).toStringAsFixed(1)},'
            'sleep:${mean(avg.map((r) => r.sleep)).toStringAsFixed(1)}');
      }
      final workouts = FitnessRepository(db).list(limit: 60);
      if (workouts.isNotEmpty) {
        final week = workouts
            .where((w) => w.occurredAt.isAfter(DateTime.now().subtract(const Duration(days: 7))))
            .length;
        out.add('health.fitness: workouts=${workouts.length} | last7=${week}');
      }
      final meals = NutritionService(db).list(limit: 100);
      if (meals.isNotEmpty) {
        final week = meals.where((m) =>
            m.occurredAt.isAfter(DateTime.now().subtract(const Duration(days: 7))));
        final kcal = week.fold<double>(0, (a, m) => a + m.kcal);
        out.add('health.nutrition: meals=${meals.length} | last7=${week.length} | '
            'last7_kcal=${kcal.round()}');
      }
      final plans = HealthPlanRepository(db).plans();
      final active = plans.where((p) => !p.done).toList();
      if (plans.isNotEmpty) {
        out.add('health.plans: total=${plans.length} | active=${active.length}'
            '${active.isEmpty ? '' : ' | kinds=${active.map((p) => p.kind).toSet().join(',')}'}');
      }
      final tests = HealthPlanRepository(db).tests();
      if (tests.isNotEmpty) {
        out.add('health.tests: results=${tests.length} | last=${_d(tests.first.occurredAt)}');
      }
    } catch (_) {
      // Данные здоровья — необязательная часть контекста: если таблица ещё не
      // создана (старая база), ассистент просто не получит этих строк.
    }
    return out.take(maxLines).toList();
  }

  static String _d(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}
