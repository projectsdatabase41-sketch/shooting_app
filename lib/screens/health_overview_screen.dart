import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../services/personal_health_sync.dart';
import '../models/fitness_workout.dart';
import '../models/nutrition_meal.dart';
import '../models/self_report.dart';
import '../services/fitness_repository.dart';
import '../services/nutrition_service.dart';
import '../services/reminder_service.dart';
import '../services/self_report_repository.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';
import '../core/module/module_gate.dart';
import '../services/modules_settings.dart';
import 'fitness_screen.dart';
import 'health_plans_screen.dart';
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
  late ReminderRepository _reminders;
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
    _reminders = ReminderRepository(db);
    // Отзыв 34: бейдж непрочитанных напоминалок на плитке ниже.
    ReminderUnread.refreshAll(db, _reminders.list());
    _reload();
    // Без этого обзор показывал только локальный кэш: записи, добавленные
    // через ИИ/другое устройство в Supabase, оставались невидимыми до
    // ручной синхронизации на отдельных экранах.
    unawaited(PersonalHealthSync(db).pull().then((_) {
      if (mounted) _reload();
    }));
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
            // Пусто — подсказка, с чего начать (отзыв 13: «как начать?»).
            if (empty) ...[
              _onboarding(theme, cs),
              const SizedBox(height: 16),
            ],
            // Ревью Синего: в шапке уже «Здоровье» — подзаголовок не
            // повторяем, начинаем сразу с карточек.
            _selfCard(theme, cs),
            const SizedBox(height: 10),
            _statsCard(theme, cs),
            const SizedBox(height: 10),
            _medicalCard(theme, cs),
            const SizedBox(height: 10),
            _remindersCard(theme, cs),
            const SizedBox(height: 16),
            _sectionTitle(theme, tr('Питание')),
            _quickActions(theme, cs),
            const SizedBox(height: 16),
            _sectionTitle(theme, tr('Сила')),
            _plansCard(theme, cs),
            const SizedBox(height: 16),
            _sectionTitle(theme, tr('Модули')),
            _tiles(theme, cs),
            const SizedBox(height: 16),
            _recent(theme, cs),
          ],
        ),
      ),
    );
  }

  /// Заголовок блока обзора (отзыв 13: «разделить на простые и понятные блоки»).
  Widget _sectionTitle(ThemeData theme, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w800)),
      );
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
        // Ревью Синего (часть 2): оценка крупнее и цветом — красный при
        // низкой, зелёный при высокой; вместо иконки карандаша явная кнопка
        // «Оценить», кликабельна вся карточка.
        subtitle: today == null
            ? Text(tr('Отметьте 7 шкал — это дешевле любых анализов'))
            : Row(children: [
                Text(today.average.toStringAsFixed(1),
                    style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: today.average < 2.5
                            ? cs.error
                            : (today.average >= 3.5
                                ? const Color(0xFF3DDC84)
                                : cs.primary))),
                const SizedBox(width: 4),
                Text(tr('из 5'), style: theme.textTheme.bodySmall),
              ]),
        trailing: FilledButton.tonal(
          onPressed: () => _editSelfReport(today),
          child: Text(today == null ? tr('Оценить') : tr('Изменить')),
        ),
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
  /// Отзыв 34: бейдж непрочитанных напоминалок, как у мессенджера.
  Widget _remindersCard(ThemeData theme, ColorScheme cs) => Card(
        child: ListTile(
          leading: Icon(Icons.alarm, color: cs.primary),
          title: Text(tr('Напоминания'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(tr('Пора есть, утренняя зарядка')),
          trailing: ValueListenableBuilder<int>(
            valueListenable: ReminderUnread.totalUnread,
            builder: (context, unread, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (unread > 0) ...[
                  Badge(label: Text('$unread')),
                  const SizedBox(width: 4),
                ],
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
          onTap: () => _open(const HealthRemindersScreen()),
        ),
      );

  /// ИИ-ассистент: отвечает по цифрам сводки, без медзаписей.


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
    // Отзыв 21: ручная запись самочувствия сразу уходит в личную базу (своя
    // таблица); нет сети — встанет в очередь health_sync_pending.
    unawaited(PersonalHealthSync(context.read<AppDataStore>().db)
        .pushNowOrQueue(tables: [PersonalHealthSync.selfReports]));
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

  /// Ревью Синего (часть 2): быстрые действия одним блоком — чипсы рядом.
  Widget _quickActions(ThemeData theme, ColorScheme cs) => Row(children: [
        Expanded(
          child: Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              dense: true,
              leading: Icon(Icons.fitness_center_outlined, color: cs.primary),
              title: Text(tr('Тренировка')),
              trailing: const Icon(Icons.add, size: 18),
              onTap: () => _open(const FitnessScreen()),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              dense: true,
              leading: Icon(Icons.restaurant_outlined, color: cs.primary),
              title: Text(tr('Еда')),
              trailing: const Icon(Icons.add, size: 18),
              onTap: () => _open(const NutritionScreen()),
            ),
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
                      tr('{d} · {k} ккал', {
                        'd': '${_df(m.occurredAt)}',
                        'k': '${m.kcal.toStringAsFixed(0)}',
                      }) +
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
    final cs = theme.colorScheme;
    return AlertDialog(
      title: Text(tr('Самочувствие за сегодня')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Отзыв 17 (3) и ревью Синего: слайдер вместо пяти кнопок и
              // подпись к выбранному значению — чтобы не гадать, 5 это хорошо
              // или ужас (у стресса и боли 5 — плохо, у остальных — хорошо).
              for (final k in SelfReport.scales)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        // Отзыв 30: «Стресс и др. показатели» переводим.
                        Expanded(
                            child: Text(tr(SelfReport.scaleTitles[k] ?? k),
                                style: theme.textTheme.bodyMedium)),
                        Text(
                          tr(SelfReport.scaleHints[k]?[_v[k]! - 1] ?? '${_v[k]}'),
                          style: theme.textTheme.labelMedium?.copyWith(
                              color: cs.primary, fontWeight: FontWeight.w700),
                        ),
                      ]),
                      Row(children: [
                        Text('1', style: theme.textTheme.labelSmall),
                        Expanded(
                          child: Slider(
                            min: 1,
                            max: 5,
                            divisions: 4,
                            value: _v[k]!.toDouble(),
                            label:
                                SelfReport.scaleHints[k]?[_v[k]! - 1] ?? '${_v[k]}',
                            onChanged: (v) =>
                                setState(() => _v[k] = v.round()),
                          ),
                        ),
                        Text('5', style: theme.textTheme.labelSmall),
                      ]),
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
