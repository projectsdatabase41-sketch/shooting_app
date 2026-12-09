import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/fitness_workout.dart';
import '../models/nutrition_meal.dart';
import '../services/fitness_repository.dart';
import '../services/nutrition_service.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';
import '../core/module/module_gate.dart';
import '../services/modules_settings.dart';
import 'fitness_screen.dart';
import 'medical_screen.dart';
import 'nutrition_screen.dart';

/// Экран-обзор пространства «Здоровье»: нагрузка и питание за 7 дней,
/// быстрые действия и последние записи. Дальше — модули.
class HealthOverviewScreen extends StatefulWidget {
  const HealthOverviewScreen({super.key});

  @override
  State<HealthOverviewScreen> createState() => _HealthOverviewScreenState();
}

class _HealthOverviewScreenState extends State<HealthOverviewScreen> {
  late FitnessRepository _fitness;
  late NutritionService _nutrition;
  FitnessWeekSummary _week = FitnessWeekSummary.empty;
  NutritionWeekSummary _food = NutritionWeekSummary.empty;
  List<FitnessWorkout> _lastWorkouts = const [];
  List<NutritionMeal> _lastMeals = const [];

  @override
  void initState() {
    super.initState();
    final db = context.read<AppDataStore>().db;
    _fitness = FitnessRepository(db);
    _nutrition = NutritionService(db);
    _reload();
  }

  void _reload() {
    final workouts = _fitness.list();
    final meals = _nutrition.list();
    setState(() {
      _week = FitnessWeekSummary.of(workouts,
          from: DateTime.now().subtract(const Duration(days: 6)));
      _food = NutritionWeekSummary.of(meals,
          from: DateTime.now().subtract(const Duration(days: 6)));
      _lastWorkouts = workouts.take(2).toList();
      _lastMeals = meals.take(2).toList();
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => screen));
    if (mounted) _reload();
  }

  String _df(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final empty = _lastWorkouts.isEmpty && _lastMeals.isEmpty;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(tr('Здоровье'))),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + GlassHeader.height + 12,
              16,
              32),
          children: [
            if (empty) ...[
              _onboarding(theme, cs),
              const SizedBox(height: 10),
              _medicalCard(theme, cs),
            ] else ...[
              _tiles(theme, cs),
              const SizedBox(height: 12),
              _quickActions(theme, cs),
              const SizedBox(height: 10),
              _medicalCard(theme, cs),
              const SizedBox(height: 16),
              _recent(theme, cs),
            ],
          ],
        ),
      ),
    );
  }

  Widget _onboarding(ThemeData theme, ColorScheme cs) => Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.monitor_heart_outlined, size: 40, color: cs.primary),
              const SizedBox(height: 10),
              Text(tr('Здесь появятся ваши 7 дней'),
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                tr('Начните с одной записи — тренировки или приёма пищи. '
                    'Это дневник нагрузки и питания, не медицинская карта.'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: () => _open(const FitnessScreen()),
                  icon: const Icon(Icons.fitness_center),
                  label: Text(tr('Записать тренировку')),
                ),
                OutlinedButton.icon(
                  onPressed: () => _open(const NutritionScreen()),
                  icon: const Icon(Icons.restaurant_outlined),
                  label: Text(tr('Записать еду')),
                ),
              ]),
            ],
          ),
        ),
      );

  Widget _tiles(ThemeData theme, ColorScheme cs) => Row(children: [
        Expanded(
          child: _tile(
            theme,
            cs,
            icon: Icons.fitness_center,
            title: tr('Нагрузка'),
            lines: [
              tr('{n} записей · {s} подходов', {
                'n': _week.workouts,
                's': _week.sets,
              }),
              '${tr('объём')} ${_week.volumeKg.toStringAsFixed(0)} кг',
            ],
            onTap: () => _open(const FitnessScreen()),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _tile(
            theme,
            cs,
            icon: Icons.restaurant_outlined,
            title: tr('Питание'),
            lines: [
              tr('{n} приёмов · {k} ккал', {
                'n': _food.meals,
                'k': _food.kcal.toStringAsFixed(0),
              }),
              tr('в среднем {k} ккал/день',
                  {'k': _food.kcalPerDay.toStringAsFixed(0)}),
            ],
            onTap: () => _open(const NutritionScreen()),
          ),
        ),
      ]);

  Widget _tile(
    ThemeData theme,
    ColorScheme cs, {
    required IconData icon,
    required String title,
    required List<String> lines,
    required VoidCallback onTap,
  }) =>
      Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: cs.primary),
                const SizedBox(height: 8),
                Text(title,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                for (final l in lines)
                  Text(l,
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      );

  /// Медкарта: отдельный вход, чтобы её было видно, даже когда отдельные
  /// вкладки здоровья скрыты. Показывается только при включённом модуле.
  Widget _medicalCard(ThemeData theme, ColorScheme cs) {
    final db = context.read<AppDataStore>().db;
    if (!ModuleGate.isOn(db, AppModule.medical)) return const SizedBox.shrink();
    return Card(
      child: ListTile(
        leading: Icon(Icons.medical_information_outlined, color: cs.primary),
        title: Text(tr('Медкарта'),
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Text(tr('Локальные медзаписи с фильтром по дисциплинам')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(const MedicalScreen()),
      ),
    );
  }

  Widget _quickActions(ThemeData theme, ColorScheme cs) => Row(children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: () => _open(const FitnessScreen()),
            icon: const Icon(Icons.add),
            label: Text(tr('Тренировка')),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _open(const NutritionScreen()),
            icon: const Icon(Icons.add),
            label: Text(tr('Еда')),
          ),
        ),
      ]);

  Widget _recent(ThemeData theme, ColorScheme cs) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(tr('Последние записи'),
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700)),
              ),
              for (final w in _lastWorkouts)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.fitness_center),
                  title: Text(w.title),
                  subtitle: Text(
                      '${_df(w.occurredAt)} · ${w.sets}×${w.reps} · '
                      '${w.volumeKg.toStringAsFixed(0)} кг'),
                  onTap: () => _open(const FitnessScreen()),
                ),
              for (final m in _lastMeals)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.restaurant_outlined),
                  title: Text(m.description),
                  subtitle: Text(
                      '${_df(m.occurredAt)} · ${m.kcal.toStringAsFixed(0)} ккал'
                      '${m.approximate ? ' · ≈' : ''}'),
                  onTap: () => _open(const NutritionScreen()),
                ),
              if (_lastWorkouts.isEmpty && _lastMeals.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(tr('Записей пока нет.'),
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                ),
            ],
          ),
        ),
      );
}
