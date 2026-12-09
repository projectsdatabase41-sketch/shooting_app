import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/fitness_workout.dart';
import '../models/nutrition_meal.dart';
import '../models/self_report.dart';
import '../services/fitness_repository.dart';
import '../services/nutrition_service.dart';
import '../services/self_report_repository.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Статистика здоровья: нагрузка, питание и самочувствие за 7 и 30 дней.
///
/// Правила, чтобы не создавать ложную точность: рядом с каждым средним стоит
/// n (число дней), тренд не показывается при n < 3, «индекс здоровья» не
/// выводится, а калории с низкой уверенностью в общую цифру не попадают.
class HealthStatsScreen extends StatefulWidget {
  const HealthStatsScreen({super.key});

  @override
  State<HealthStatsScreen> createState() => _HealthStatsScreenState();
}

class _HealthStatsScreenState extends State<HealthStatsScreen> {
  late FitnessRepository _fitness;
  late NutritionService _nutrition;
  late SelfReportRepository _self;
  FitnessWeekSummary _week = FitnessWeekSummary.empty;
  NutritionWeekSummary _food = NutritionWeekSummary.empty;
  SelfReportAverages _avg7 = SelfReportAverages.empty;
  SelfReportAverages _avg30 = SelfReportAverages.empty;

  @override
  void initState() {
    super.initState();
    final db = context.read<AppDataStore>().db;
    _fitness = FitnessRepository(db);
    _nutrition = NutritionService(db);
    _self = SelfReportRepository(db);
    final workouts = _fitness.list();
    final meals = _nutrition.list();
    _week = FitnessWeekSummary.of(workouts,
        from: DateTime.now().subtract(const Duration(days: 6)));
    _food = NutritionWeekSummary.of(meals,
        from: DateTime.now().subtract(const Duration(days: 6)));
    _avg7 = _self.averages(7);
    _avg30 = _self.averages(30);
  }

  String _scaleLabel(String key) => SelfReport.scaleTitles[key] ?? key;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(tr('Статистика здоровья'))),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + GlassHeader.height + 12,
              16,
              32),
          children: [
            _section(theme, tr('Нагрузка за 7 дней'), [
              tr('Записей: {n}', {'n': _week.workouts}),
              tr('Подходов: {n}', {'n': _week.sets}),
              tr('Объём: {v} кг', {'v': _week.volumeKg.toStringAsFixed(0)}),
              for (final e in _week.byType.entries)
                '${e.key.title}: ${e.value}',
              if (_week.workouts > 0 && _week.workouts < 3)
                tr('Мало данных для выводов (n = {n})', {'n': _week.workouts}),
            ]),
            _section(theme, tr('Питание за 7 дней'), [
              tr('Приёмов: {n}', {'n': _food.meals}),
              tr('Ккал: {k} · в среднем {d}/день', {
                'k': _food.kcal.toStringAsFixed(0),
                'd': _food.kcalPerDay.toStringAsFixed(0),
              }),
              tr('Б {p} · Ж {f} · У {c}', {
                'p': _food.proteinG.toStringAsFixed(0),
                'f': _food.fatG.toStringAsFixed(0),
                'c': _food.carbsG.toStringAsFixed(0),
              }),
              if (_food.meals < 7)
                tr('Итог считается по записанным приёмам, не по всем дням'),
            ]),
            _selfSection(theme, cs, tr('Самочувствие за 7 дней'), _avg7),
            _selfSection(theme, cs, tr('Самочувствие за 30 дней'), _avg30),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tr('Это дневник и статистика, не медицинское заключение.'),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(ThemeData theme, String title, List<String> lines) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(l,
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant)),
                ),
            ],
          ),
        ),
      );

  Widget _selfSection(ThemeData theme, ColorScheme cs, String title,
      SelfReportAverages avg) {
    if (avg.days == 0) {
      return _section(theme, title, [tr('Пока нет отметок самочувствия')]);
    }
    return _section(theme, title, [
      tr('Дней с отметкой: {n}', {'n': avg.days}),
      if (avg.days < 3) tr('Мало данных для тренда (n = {n})', {'n': avg.days}),
      for (final e in avg.byScale.entries)
        '${_scaleLabel(e.key)}: ${e.value.toStringAsFixed(1)} / 5',
    ]);
  }
}
