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
import '../core/module/module_gate.dart';
import '../services/modules_settings.dart';
import 'fitness_screen.dart';
import 'health_plans_screen.dart';
import 'health_assistant_screen.dart';
import 'health_inbox_screen.dart';
import 'health_reminders_screen.dart';
import 'health_stats_screen.dart';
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
  late SelfReportRepository _self;
  SelfReport? _today;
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
    _self = SelfReportRepository(db);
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
      _today = _self.today();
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
              _selfCard(theme, cs),
              const SizedBox(height: 10),
              _plansCard(theme, cs),
              const SizedBox(height: 10),
              _remindersCard(theme, cs),
              const SizedBox(height: 10),
              _inboxCard(theme, cs),
              const SizedBox(height: 10),
              _assistantCard(theme, cs),
              const SizedBox(height: 10),
              _medicalCard(theme, cs),
            ] else ...[
              _tiles(theme, cs),
              const SizedBox(height: 12),
              _selfCard(theme, cs),
              const SizedBox(height: 10),
              _quickActions(theme, cs),
              const SizedBox(height: 10),
              _statsCard(theme, cs),
              const SizedBox(height: 10),
              _plansCard(theme, cs),
              const SizedBox(height: 10),
              _remindersCard(theme, cs),
              const SizedBox(height: 10),
              _inboxCard(theme, cs),
              const SizedBox(height: 10),
              _assistantCard(theme, cs),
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

  /// Самочувствие: одна отметка в день, повторно — «Изменить».
  Widget _selfCard(ThemeData theme, ColorScheme cs) {
    final today = _today;
    return Card(
      child: ListTile(
        leading: Icon(Icons.sentiment_satisfied_alt_outlined,
            color: cs.primary),
        title: Text(tr('Самочувствие сегодня'),
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Text(today == null
            ? tr('Отметьте 7 шкал — это дешевле любых анализов')
            : tr('Средняя оценка {v} из 5 · изменять', {
                'v': today.average.toStringAsFixed(1)
              })),
        trailing: Icon(today == null ? Icons.add : Icons.edit, size: 20),
        onTap: () => _editSelfReport(today),
      ),
    );
  }

  /// Планы и тесты: ручные записи, без авто-рекомендаций.
  Widget _plansCard(ThemeData theme, ColorScheme cs) => Card(
        child: ListTile(
          leading: Icon(Icons.flag_outlined, color: cs.primary),
          title: Text(tr('Планы и тесты'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(tr('Набор, похудение, планка и подтягивания')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(const HealthPlansScreen()),
        ),
      );

  /// Напоминания: локальные уведомления по времени устройства.
  Widget _remindersCard(ThemeData theme, ColorScheme cs) => Card(
        child: ListTile(
          leading: Icon(Icons.alarm, color: cs.primary),
          title: Text(tr('Напоминания'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(tr('Пора есть, утренняя зарядка')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(const HealthRemindersScreen()),
        ),
      );

  /// ИИ-ассистент: отвечает по цифрам сводки, без медзаписей.
  Widget _assistantCard(ThemeData theme, ColorScheme cs) => Card(
        child: ListTile(
          leading: Icon(Icons.auto_awesome, color: cs.primary),
          title: Text(tr('ИИ о здоровье'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(tr('Вопросы по цифрам: тренировки, питание, самочувствие')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(const HealthAssistantScreen()),
        ),
      );

  /// «Бардак заметок»: захват как есть и разбор с подтверждением.
  Widget _inboxCard(ThemeData theme, ColorScheme cs) => Card(
        child: ListTile(
          leading: Icon(Icons.inbox_outlined, color: cs.primary),
          title: Text(tr('Заметки-разбор'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(tr('Кинуть как есть, разобрать потом')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(const HealthInboxScreen()),
        ),
      );

  /// Статистика: отдельный экран с n у каждой метрики.
  Widget _statsCard(ThemeData theme, ColorScheme cs) => Card(
        child: ListTile(
          leading: Icon(Icons.insights_outlined, color: cs.primary),
          title: Text(tr('Статистика здоровья'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(tr('Нагрузка, питание и самочувствие за 7 и 30 дней')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(const HealthStatsScreen()),
        ),
      );

  Future<void> _editSelfReport(SelfReport? current) async {
    final report = await showDialog<SelfReport>(
      context: context,
      builder: (_) => _SelfReportDialog(initial: current),
    );
    if (report == null) return;
    _self.save(report);
    if (mounted) _reload();
  }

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

/// Диалог самочувствия: семь шкал 1–5 и заметка. Кнопки с числами вместо
/// слайдеров — быстрее и не требует точного попадания пальцем.
class _SelfReportDialog extends StatefulWidget {
  final SelfReport? initial;
  const _SelfReportDialog({this.initial});

  @override
  State<_SelfReportDialog> createState() => _SelfReportDialogState();
}

class _SelfReportDialogState extends State<_SelfReportDialog> {
  late Map<String, int> _v;
  late final TextEditingController _note;

  @override
  void initState() {
    super.initState();
    _v = {
      for (final k in SelfReport.scales) k: widget.initial?.values[k] ?? 3
    };
    _note = TextEditingController(text: widget.initial?.note ?? '');
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(tr('Самочувствие за сегодня')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final k in SelfReport.scales)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(SelfReport.scaleTitles[k] ?? k,
                          style: theme.textTheme.bodyMedium),
                      Wrap(
                        spacing: 4,
                        children: [
                          for (var i = 1; i <= 5; i++)
                            ChoiceChip(
                              label: Text('$i'),
                              selected: _v[k] == i,
                              onSelected: (_) => setState(() => _v[k] = i),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              TextField(
                controller: _note,
                maxLines: 2,
                decoration: InputDecoration(
                    labelText: tr('Заметка (необязательно)')),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Отмена'))),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            SelfReport(
              id: widget.initial?.id ??
                  'sr_${DateTime.now().millisecondsSinceEpoch}',
              date: DateTime.now(),
              mood: _v['mood']!,
              energy: _v['energy']!,
              sleep: _v['sleep']!,
              stress: _v['stress']!,
              pain: _v['pain']!,
              appetite: _v['appetite']!,
              focus: _v['focus']!,
              note: _note.text.trim(),
              updatedAt: DateTime.now(),
            ),
          ),
          child: Text(tr('Сохранить')),
        ),
      ],
    );
  }
}
