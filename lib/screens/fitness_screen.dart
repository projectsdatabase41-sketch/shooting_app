import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/fitness_template.dart';
import '../models/fitness_workout.dart';
import '../services/fitness_repository.dart';
import '../services/personal_health_sync.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';
import 'anthropometry_screen.dart';

/// Дневник нагрузки пространства «Здоровье» (модуль `fitness`).
///
/// MVP без медицинских данных: упражнение, подходы, повторы, вес, RPE и
/// заметка. Итог за неделю — количество записей, подходов и объём в кг.
class FitnessScreen extends StatefulWidget {
  const FitnessScreen({super.key});

  @override
  State<FitnessScreen> createState() => _FitnessScreenState();
}

class _FitnessScreenState extends State<FitnessScreen> {
  late FitnessRepository _repo;
  List<FitnessWorkout> _items = const [];
  FitnessWeekSummary _week = FitnessWeekSummary.empty;

  @override
  void initState() {
    super.initState();
    _repo = FitnessRepository(context.read<AppDataStore>().db);
    _reload();
    // Изменения из личной базы (другое устройство, ИИ через Supabase)
    // подтягиваются при открытии, а не только по ручному свайпу/меню.
    unawaited(PersonalHealthSync(context.read<AppDataStore>().db).pull().then((_) {
      if (mounted) _reload();
    }));
  }

  /// Отзыв 21: ручная правка тренировки сразу уходит в личную базу (только
  /// таблица тренировок). Нет сети — таблица встаёт в очередь
  /// health_sync_pending и уйдёт при следующем запуске/синхронизации.
  void _pushWorkoutsToBase() {
    unawaited(PersonalHealthSync(context.read<AppDataStore>().db)
        .pushNowOrQueue(tables: [PersonalHealthSync.workouts]));
  }

  void _reload() {
    final items = _repo.list();
    setState(() {
      _items = items;
      _week = FitnessWeekSummary.of(
        items,
        from: DateTime.now()
            .subtract(const Duration(days: 6)),
      );
    });
  }

  /// «Своя база»: отправить/загрузить физупражнения (и питание — тем же
  /// контуром). Нашего сервера в цепочке нет, всё идёт в проект пользователя.
  Future<void> _sync() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.cloud_upload_outlined),
            title: Text(tr('Отправить в свою базу')),
            subtitle: Text(tr('Физупражнения, питание, блюда и самочувствие уйдут в ваш проект Supabase; заметки — зашифрованными')),
            onTap: () => Navigator.pop(ctx, 'push'),
          ),
          ListTile(
            leading: const Icon(Icons.cloud_download_outlined),
            title: Text(tr('Загрузить из своей базы')),
            subtitle: Text(tr('Новые записи с других устройств появятся здесь')),
            onTap: () => Navigator.pop(ctx, 'pull'),
          ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    final sync = PersonalHealthSync(context.read<AppDataStore>().db);
    final error = choice == 'push' ? await sync.pushNowOrQueue() : await sync.pull();
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ??
          (choice == 'push' ? tr('Отправлено в свою базу') : tr('Загружено из своей базы'))),
    ));
  }

  /// Отзыв 21: синхронизация свайпом сверху вниз — как обновление страницы.
  /// Данные идут в обе стороны: сначала отправляем локальные изменения в
  /// свою базу, затем забираем новые записи с других устройств.
  Future<void> _refreshSync() async {
    final sync = PersonalHealthSync(context.read<AppDataStore>().db);
    final pushError = await sync.pushNowOrQueue();
    final pullError = await sync.pull();
    if (!mounted) return;
    _reload();
    final error = pullError ?? pushError;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ?? tr('Синхронизировано: отправлено и загружено')),
    ));
  }

  Future<void> _edit([FitnessWorkout? workout]) async {
    final result = await showDialog<FitnessWorkout>(
      context: context,
      builder: (_) => _WorkoutDialog(initial: workout),
    );
    if (result == null) return;
    _repo.save(result);
    _reload();
    _pushWorkoutsToBase();
  }

  /// Отзыв/дизайн v1: повторить последнюю запись — поля заполняются, дата
  /// сегодняшняя, можно поправить вес и сохранить.
  Future<void> _repeatLast() async {
    if (_items.isEmpty) return;
    final last = _items.first;
    final draft = FitnessWorkout(
      id: FitnessRepository.newId(),
      occurredAt: DateTime.now(),
      title: last.title,
      sets: last.sets,
      reps: last.reps,
      weightKg: last.weightKg,
      rpe: last.rpe,
      activityType: last.activityType,
      durationMin: last.durationMin,
      // Заметку не копируем: она про конкретный день, а не про запись.
      note: '',
    );
    final result = await showDialog<FitnessWorkout>(
      context: context,
      builder: (_) => _WorkoutDialog(initial: draft),
    );
    if (result == null) return;
    _repo.save(result);
    _reload();
    _pushWorkoutsToBase();
  }

  /// Шаблоны: выбрать готовый набор упражнений и создать по нему запись.
  Future<void> _templates() async {
    final template = await showDialog<FitnessTemplate>(
      context: context,
      builder: (_) => _TemplatesDialog(repo: _repo),
    );
    if (template == null || !mounted) return;
    final draft = FitnessWorkout(
      id: FitnessRepository.newId(),
      occurredAt: DateTime.now(),
      title: template.exercises.isEmpty ? template.name : template.exercises.first,
      sets: 3,
      reps: 10,
      weightKg: 0,
      activityType: template.activityType,
    );
    final result = await showDialog<FitnessWorkout>(
      context: context,
      builder: (_) => _WorkoutDialog(initial: draft),
    );
    if (result == null) return;
    _repo.save(result);
    _reload();
    _pushWorkoutsToBase();
  }

  Future<void> _delete(FitnessWorkout workout) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Удалить запись?')),
        content: Text(workout.title),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Удалить'))),
        ],
      ),
    );
    if (ok != true) return;
    _repo.delete(workout.id);
    _reload();
    _pushWorkoutsToBase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Здоровье · нагрузка')),
        actions: [
          // Отзыв 21: в шапке было четыре кнопки — оставляем одну основную
          // («Добавить запись») и меню «⋮» с остальными действиями.
          PopupMenuButton<String>(
            tooltip: tr('Ещё'),
            position: PopupMenuPosition.under,
            onSelected: (v) {
              switch (v) {
                case 'sync':
                  _sync();
                case 'refresh':
                  _refreshSync();
                case 'templates':
                  _templates();
                case 'repeat':
                  _repeatLast();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'sync',
                  child: Text(tr('Своя база: отправить и загрузить'))),
              PopupMenuItem(
                  value: 'refresh',
                  child: Text(tr('Синхронизировать сейчас (в обе стороны)'))),
              PopupMenuItem(
                  value: 'templates', child: Text(tr('Шаблоны тренировок'))),
              if (_items.isNotEmpty)
                PopupMenuItem(
                    value: 'repeat', child: Text(tr('Повторить последнюю'))),
            ],
            child: const GlassCircleButton(icon: BoldIcon(Icons.more_vert)),
          ),
          const SizedBox(width: 8),
          GlassCircleButton(
            tooltip: tr('Добавить запись'),
            onTap: () => _edit(),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: RefreshIndicator(
          onRefresh: _refreshSync,
          child: _items.isEmpty
              ? LayoutBuilder(
                  builder: (ctx, box) => SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: SizedBox(height: box.maxHeight, child: _empty(theme)),
                  ),
                )
              : ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                      16,
                      MediaQuery.paddingOf(context).top +
                          GlassHeader.height +
                          12,
                      16,
                      32),
                  children: [
                    _summaryCard(theme, cs),
                    const SizedBox(height: 12),
                    for (final w in _items) ...[
                      _workoutCard(theme, cs, w),
                      const SizedBox(height: 10),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  Widget _summaryCard(ThemeData theme, ColorScheme cs) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('За 7 дней'),
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              if (_week.byType.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    [
                      for (final e in _week.byType.entries)
                        '${e.key.title}: ${e.value}'
                    ].join(' · '),
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              Row(
                children: [
                  _metric(theme, tr('Записей'), '${_week.workouts}'),
                  _metric(theme, tr('Подходов'), '${_week.sets}'),
                  // Отзыв 30b: вес не указан (своим весом) — не показываем 0.
                  _metric(theme, tr('Объём, кг'),
                      _week.volumeKg > 0 ? _week.volumeKg.toStringAsFixed(0) : (_week.workouts > 0 ? '—' : '0')),
                ],
              ),
              const SizedBox(height: 4),
              Text(_weekDelta(_items),
                  style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              // Синйи (отзыв 30b): метрики, которые работают и без веса —
              // повторы, минуты, sRPE-нагрузка (RPE × минуты) за 7 дней.
              const SizedBox(height: 6),
              Row(children: [
                _metric(
                    theme,
                    tr('Повторы'),
                    '${_items.where((w) => w.occurredAt.isAfter(DateTime.now().subtract(const Duration(days: 7)))).fold<int>(0, (a, w) => a + w.sets * w.reps)}'),
                _metric(
                    theme,
                    tr('Минуты'),
                    '${_items.where((w) => w.occurredAt.isAfter(DateTime.now().subtract(const Duration(days: 7)))).fold<int>(0, (a, w) => a + (w.durationMin ?? 0))}'),
                _metric(
                    theme,
                    tr('sRPE'),
                    _items.where((w) => w.occurredAt.isAfter(DateTime.now().subtract(const Duration(days: 7)))).fold<double>(0, (a, w) => a + (w.rpe ?? 0) * (w.durationMin ?? 0)).toStringAsFixed(0)),
              ]),
              if (_week.sets > 0 && _week.volumeKg <= 0) ...[
                const SizedBox(height: 6),
                Text(
                    tr('Вес не указан — упражнения своим весом не дают объёма; видны подходы и повторы.'),
                    style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
              // Отзыв 20: график нагрузки по дням (объём в кг).
              const SizedBox(height: 14),
              _DailyLoadBars(items: _items, theme: theme, cs: cs),
              const SizedBox(height: 14),
              _ActivityHeatmap(items: _items, theme: theme, cs: cs),
              const SizedBox(height: 14),
              _ExerciseProgressCard(items: _items, theme: theme, cs: cs),
              const SizedBox(height: 14),
              _ActivityTypeBars(items: _items, theme: theme, cs: cs),
              const SizedBox(height: 14),
              _TopExercisesCard(items: _items, theme: theme, cs: cs),
              const SizedBox(height: 14),
              _ActivityBalanceRing(items: _items, theme: theme, cs: cs),
              const SizedBox(height: 14),
              _RpeZonesCard(items: _items, theme: theme, cs: cs),
              const SizedBox(height: 14),
              _WeeklyTrendCard(items: _items, theme: theme, cs: cs),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.straighten),
                title: Text(tr('Антропометрия')),
                subtitle: Text(
                    tr('Рост, вес, обхваты — гибкий шаблон параметров')),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const AnthropometryScreen()),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _metric(ThemeData theme, String label, String value) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value,
                style: theme.textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w800)),
            Text(label,
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      );

  Widget _workoutCard(ThemeData theme, ColorScheme cs, FitnessWorkout w) {
    final df = '${w.occurredAt.day.toString().padLeft(2, '0')}.'
        '${w.occurredAt.month.toString().padLeft(2, '0')}.'
        '${w.occurredAt.year}';
    final detail = [
      '${w.sets}×${w.reps}',
      if (w.weightKg > 0) '${w.weightKg.toStringAsFixed(1)} кг',
      if (w.rpe != null) 'RPE ${w.rpe!.toStringAsFixed(0)}',
      w.volumeKg > 0 ? '${w.volumeKg.toStringAsFixed(0)} кг объёма' : tr('без веса'),
    ].join(' · ');
    return Card(
      child: ListTile(
        title: Text(w.title,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Text('$df · $detail'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _WorkoutSpark(all: _items, item: w, color: cs.primary),
            const SizedBox(width: 4),
            IconButton(
              tooltip: tr('Удалить'),
              icon: Icon(Icons.delete_outline, color: cs.onSurfaceVariant),
              onPressed: () => _delete(w),
            ),
          ],
        ),
        onTap: () => _edit(w),
      ),
    );
  }

  Widget _empty(ThemeData theme) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.fitness_center,
                  size: 48, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(tr('Дневник нагрузки пуст'),
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                tr('Запишите упражнение, подходы и вес — итог за неделю '
                    'посчитается сам.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => _edit(),
                icon: const Icon(Icons.add),
                label: Text(tr('Добавить запись')),
              ),
            ],
          ),
        ),
      );
}

/// Диалог записи: упражнение, подходы, повторы, вес, RPE, заметка.
class _WorkoutDialog extends StatefulWidget {
  final FitnessWorkout? initial;
  const _WorkoutDialog({this.initial});

  @override
  State<_WorkoutDialog> createState() => _WorkoutDialogState();
}

class _WorkoutDialogState extends State<_WorkoutDialog> {
  late final TextEditingController _title;
  late final TextEditingController _sets;
  late final TextEditingController _reps;
  late final TextEditingController _weight;
  late final TextEditingController _rpe;
  late final TextEditingController _note;
  late final TextEditingController _duration;
  late FitnessActivityType _type;

  @override
  void initState() {
    super.initState();
    final w = widget.initial;
    _title = TextEditingController(text: w?.title ?? '');
    _sets = TextEditingController(text: '${w?.sets ?? 3}');
    _reps = TextEditingController(text: '${w?.reps ?? 10}');
    _weight = TextEditingController(
        text: w == null ? '' : w.weightKg.toStringAsFixed(1));
    _rpe = TextEditingController(
        text: w?.rpe == null ? '' : w!.rpe!.toStringAsFixed(0));
    _note = TextEditingController(text: w?.note ?? '');
    _duration =
        TextEditingController(text: w?.durationMin?.toString() ?? '');
    _type = w?.activityType ?? FitnessActivityType.strength;
  }

  @override
  void dispose() {
    _title.dispose();
    _sets.dispose();
    _reps.dispose();
    _weight.dispose();
    _rpe.dispose();
    _note.dispose();
    _duration.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.initial == null
          ? tr('Новая запись')
          : tr('Изменить запись')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              decoration: InputDecoration(
                  labelText: tr('Упражнение'), hintText: tr('Присед, жим…')),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<FitnessActivityType>(
              initialValue: _type,
              decoration: InputDecoration(labelText: tr('Тип нагрузки')),
              items: [
                for (final t in FitnessActivityType.values)
                  DropdownMenuItem(value: t, child: Text(t.title)),
              ],
              onChanged: (v) => setState(() => _type = v ?? _type),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _sets,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('Подходы')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _reps,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('Повторы')),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _weight,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Вес, кг')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _rpe,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('RPE 1–10')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _duration,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('Минут')),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            TextField(
              controller: _note,
              maxLines: 2,
              decoration: InputDecoration(labelText: tr('Заметка')),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                tr('Это дневник нагрузки, не медицинская запись.'),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Отмена'))),
        FilledButton(
          onPressed: () {
            final title = _title.text.trim();
            if (title.isEmpty) return;
            final initial = widget.initial;
            final workout = FitnessWorkout(
              id: initial?.id ?? FitnessRepository.newId(),
              occurredAt: initial?.occurredAt ?? DateTime.now(),
              title: title,
              sets: int.tryParse(_sets.text.trim()) ?? 0,
              reps: int.tryParse(_reps.text.trim()) ?? 0,
              weightKg: double.tryParse(_weight.text.trim().replaceAll(',', '.')) ?? 0,
              activityType: _type,
              durationMin: int.tryParse(_duration.text.trim()),
              rpe: double.tryParse(_rpe.text.trim().replaceAll(',', '.')),
              note: _note.text.trim(),
            );
            Navigator.pop(context, workout);
          },
          child: Text(tr('Сохранить')),
        ),
      ],
    );
  }
}

/// Диалог шаблонов: список своих шаблонов (применить/удалить) и форма
/// создания нового. Библиотеки упражнений не подключаем — только свои.
class _TemplatesDialog extends StatefulWidget {
  final FitnessRepository repo;
  const _TemplatesDialog({required this.repo});

  @override
  State<_TemplatesDialog> createState() => _TemplatesDialogState();
}

class _TemplatesDialogState extends State<_TemplatesDialog> {
  late final TextEditingController _name;
  late final TextEditingController _exercises;
  late FitnessActivityType _type;
  List<FitnessTemplate> _items = const [];

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    _exercises = TextEditingController();
    _type = FitnessActivityType.strength;
    _load();
  }

  void _load() => setState(() => _items = widget.repo.templates());

  @override
  void dispose() {
    _name.dispose();
    _exercises.dispose();
    super.dispose();
  }

  void _create() {
    final name = _name.text.trim();
    final exercises = [
      for (final e in _exercises.text.split(','))
        if (e.trim().isNotEmpty) e.trim()
    ];
    if (name.isEmpty && exercises.isEmpty) return;
    widget.repo.saveTemplate(FitnessTemplate(
      id: FitnessRepository.newId(),
      name: name.isEmpty ? exercises.first : name,
      activityType: _type,
      exercises: exercises,
      createdAt: DateTime.now(),
    ));
    _name.clear();
    _exercises.clear();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Шаблоны тренировок')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_items.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final t in _items)
                      ListTile(
                        dense: true,
                        title: Text(t.name),
                        subtitle: Text([
                          t.activityType.title,
                          if (t.exercises.isNotEmpty) t.exercises.join(', '),
                        ].join(' · ')),
                        onTap: () => Navigator.pop(context, t),
                        trailing: IconButton(
                          tooltip: tr('Удалить'),
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () {
                            widget.repo.deleteTemplate(t.id);
                            _load();
                          },
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: tr('Название шаблона')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _exercises,
              decoration: InputDecoration(
                  labelText: tr('Упражнения через запятую'),
                  hintText: tr('Присед, жим, тяга')),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<FitnessActivityType>(
              initialValue: _type,
              decoration: InputDecoration(labelText: tr('Тип нагрузки')),
              items: [
                for (final t in FitnessActivityType.values)
                  DropdownMenuItem(value: t, child: Text(t.title)),
              ],
              onChanged: (v) => setState(() => _type = v ?? _type),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Закрыть'))),
        FilledButton(onPressed: _create, child: Text(tr('Создать'))),
      ],
    );
  }
}

/// Столбики суточного объёма за последние 7 дней (отзыв 20) и средняя
/// нагрузка — простая «суточная норма» для ориентира.
/// Дельта подходов за 7 дней к предыдущим 7 (план Синего, фаза 1).
String _weekDelta(List<FitnessWorkout> items) {
  final now = DateTime.now();
  final from = now.subtract(const Duration(days: 7));
  final prevFrom = now.subtract(const Duration(days: 14));
  int sets(Iterable<FitnessWorkout> ws) => ws.fold<int>(0, (a, w) => a + w.sets);
  final cur = sets(items.where((w) => w.occurredAt.isAfter(from)));
  final prev = sets(items.where(
      (w) => w.occurredAt.isAfter(prevFrom) && !w.occurredAt.isAfter(from)));
  final d = cur - prev;
  if (d == 0) return tr('Подходов: столько же, сколько за прошлую неделю');
  return d > 0
      ? tr('Подходов на {n} больше, чем за прошлую неделю', {'n': d})
      : tr('Подходов на {n} меньше, чем за прошлую неделю', {'n': -d});
}

class _DailyLoadBars extends StatefulWidget {
  final List<FitnessWorkout> items;
  final ThemeData theme;
  final ColorScheme cs;
  const _DailyLoadBars({required this.items, required this.theme, required this.cs});

  @override
  State<_DailyLoadBars> createState() => _DailyLoadBarsState();
}

class _DailyLoadBarsState extends State<_DailyLoadBars> {
  String? _mode;

  static const _modes = ['tons', 'reps', 'sets', 'srpe', 'min'];

  String _label(String m) => switch (m) {
        'tons' => tr('Тоннаж, кг'),
        'reps' => tr('Повторы'),
        'sets' => tr('Подходы'),
        'srpe' => tr('sRPE'),
        _ => tr('Минуты'),
      };

  double _valueOf(FitnessWorkout w, String m) => switch (m) {
        'tons' => w.volumeKg,
        'reps' => (w.sets * w.reps).toDouble(),
        'sets' => w.sets.toDouble(),
        'srpe' => (w.rpe ?? 0) * (w.durationMin ?? 0),
        _ => (w.durationMin ?? 0).toDouble(),
      };

  String get _effectiveMode {
    if (_mode != null) return _mode!;
    if (widget.items.isEmpty) return 'reps';
    final weighted = widget.items.where((w) => w.weightKg > 0).length;
    return weighted * 2 < widget.items.length ? 'reps' : 'tons';
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final cs = widget.cs;
    final mode = _effectiveMode;
    final now = DateTime.now();
    final days = <DateTime>[];
    final values = <double>[];
    for (var i = 6; i >= 0; i--) {
      final d = DateTime(now.year, now.month, now.day - i);
      days.add(d);
      var sum = 0.0;
      for (final w in widget.items) {
        final t = w.occurredAt;
        if (t.year == d.year && t.month == d.month && t.day == d.day) {
          sum += _valueOf(w, mode);
        }
      }
      values.add(sum);
    }
    final maxV = values.fold<double>(0, (a, b) => b > a ? b : a);
    final avg = values.reduce((a, b) => a + b) / values.length;
    const names = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Нагрузка по дням'),
            style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        // Синйи (отзыв 30b): переключатель метрики — тоннаж, повторы, подходы,
        // sRPE (RPE×мин), минуты. Дефолт — по составу данных: если больше
        // половины записей своим весом (weight=0), показываем повторы.
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final m in _modes)
            ChoiceChip(
              label: Text(_label(m), style: const TextStyle(fontSize: 11)),
              selected: m == mode,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => setState(() => _mode = m),
            ),
        ]),
        const SizedBox(height: 8),
        SizedBox(
          height: 92,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                            values[i] > 0
                                ? values[i].toStringAsFixed(values[i] >= 100 ? 0 : 1)
                                : '',
                            style: theme.textTheme.labelSmall
                                ?.copyWith(fontSize: 9, color: cs.onSurfaceVariant)),
                        const SizedBox(height: 2),
                        Container(
                          height: maxV <= 0
                              ? 2
                              : (62 * values[i] / maxV).clamp(2.0, 62.0),
                          decoration: BoxDecoration(
                            color: values[i] > 0
                                ? cs.primary
                                : cs.outlineVariant.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final d in days)
              Expanded(
                child: Center(
                  child: Text(names[d.weekday - 1],
                      style: theme.textTheme.labelSmall
                          ?.copyWith(fontSize: 9, color: cs.onSurfaceVariant)),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          tr('Средняя нагрузка за день: {v}', {
            'v': avg.toStringAsFixed(avg >= 100 ? 0 : 1),
          }),
          style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        if (mode == 'tons' && widget.items.any((w) => w.weightKg <= 0)) ...[
          const SizedBox(height: 2),
          Text(
              tr('Упражнения своим весом (вес 0) в тоннаж не входят — смотрите «Повторы» или «Подходы».'),
              style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ],
    );
  }
}

/// Синйи (отзыв 30b, фаза 2): heatmap-календарь активности за 8 недель —
/// столбцы = недели (пн сверху), цвет = подходы за день (4 градации).
class _ActivityHeatmap extends StatelessWidget {
  final List<FitnessWorkout> items;
  final ThemeData theme;
  final ColorScheme cs;
  const _ActivityHeatmap({required this.items, required this.theme, required this.cs});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final monday = DateTime(today.year, today.month, today.day - (today.weekday - 1));
    const weeks = 8;
    final start = DateTime(monday.year, monday.month, monday.day - (weeks - 1) * 7);
    final byDay = <int, int>{};
    for (final w in items) {
      final t = w.occurredAt;
      final d = DateTime(t.year, t.month, t.day);
      if (d.isBefore(start) || d.isAfter(today)) continue;
      final key = d.difference(start).inDays;
      byDay[key] = (byDay[key] ?? 0) + w.sets;
    }
    final maxV = byDay.values.fold<int>(0, (a, b) => b > a ? b : a);
    final cells = <Widget>[];
    for (var col = 0; col < weeks; col++) {
      cells.add(Column(children: [
        for (var row = 0; row < 7; row++)
          Padding(
            padding: const EdgeInsets.all(1.5),
            child: Builder(builder: (_) {
              final idx = col * 7 + row;
              final d = DateTime(start.year, start.month, start.day + idx);
              final future = d.isAfter(today);
              final v = byDay[idx] ?? 0;
              Color color;
              if (future) {
                color = cs.surface;
              } else if (v == 0) {
                color = cs.outlineVariant.withValues(alpha: 0.35);
              } else {
                final k = maxV <= 0 ? 1.0 : v / maxV;
                color = cs.primary.withValues(alpha: 0.25 + 0.75 * k);
              }
              return Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          ),
      ]));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Активность за 8 недель (подходы)'),
            style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        Row(children: [for (final c in cells) c]),
        const SizedBox(height: 4),
        Text(tr('Светлее — меньше подходов, ярче — больше; серый — без записей.'),
            style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
      ],
    );
  }
}

/// Точка графика прогресса: дата и значение метрики за день.
class _ProgressPoint {
  final DateTime date;
  final double value;
  const _ProgressPoint({required this.date, required this.value});
}

/// План Синего (фаза 3): прогресс по упражнению — выпадающий список уникальных
/// названий и график по датам. Метрика: 1ПМ по Эпли (если есть вес), иначе
/// максимум повторов за подход, иначе минуты. Максимум значения за день.
class _ExerciseProgressCard extends StatefulWidget {
  final List<FitnessWorkout> items;
  final ThemeData theme;
  final ColorScheme cs;
  const _ExerciseProgressCard(
      {required this.items, required this.theme, required this.cs});

  @override
  State<_ExerciseProgressCard> createState() => _ExerciseProgressCardState();
}

class _ExerciseProgressCardState extends State<_ExerciseProgressCard> {
  String? _selected;

  List<String> get _titles {
    final set = <String>{};
    for (final w in widget.items) {
      set.add(w.title);
    }
    final list = set.toList()..sort();
    return list;
  }

  String _metricOf(List<FitnessWorkout> rows) {
    if (rows.any((w) => w.weightKg > 0)) return 'e1rm';
    if (rows.any((w) => w.reps > 0)) return 'reps';
    return 'min';
  }

  String _metricLabel(String m) => switch (m) {
        'e1rm' => tr('1ПМ, кг'),
        'reps' => tr('Повторы'),
        _ => tr('Минуты'),
      };

  double _valueOf(FitnessWorkout w, String m) => switch (m) {
        'e1rm' => w.weightKg * (1 + w.reps / 30),
        'reps' => w.reps.toDouble(),
        _ => (w.durationMin ?? 0).toDouble(),
      };

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final cs = widget.cs;
    final titles = _titles;
    if (titles.isEmpty) return const SizedBox.shrink();
    final selected = _selected != null && titles.contains(_selected)
        ? _selected!
        : titles.first;
    final rows = widget.items.where((w) => w.title == selected).toList();
    final metric = _metricOf(rows);

    // Максимум за день, точки по возрастанию даты.
    final byDay = <DateTime, double>{};
    for (final w in rows) {
      final t = w.occurredAt;
      final d = DateTime(t.year, t.month, t.day);
      final v = _valueOf(w, metric);
      byDay.update(d, (old) => v > old ? v : old, ifAbsent: () => v);
    }
    final days = byDay.keys.toList()..sort();
    final points = [
      for (final d in days) _ProgressPoint(date: d, value: byDay[d]!),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Прогресс по упражнению'),
            style: theme.textTheme.labelMedium
                ?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        DropdownButton<String>(
          value: selected,
          isExpanded: true,
          items: [
            for (final t in titles)
              DropdownMenuItem(value: t, child: Text(t)),
          ],
          onChanged: (v) => setState(() => _selected = v),
        ),
        const SizedBox(height: 4),
        Text(_metricLabel(metric),
            style: theme.textTheme.labelSmall
                ?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        if (points.length < 2)
          Text(
            tr('По этому упражнению пока мало данных — нужно ≥2 записей'),
            style: theme.textTheme.labelSmall
                ?.copyWith(color: cs.onSurfaceVariant),
          )
        else
          SizedBox(
            height: 140,
            child: CustomPaint(
              painter: _ExerciseProgressPainter(
                points: points,
                color: cs.primary,
                labelColor: cs.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

/// Простая ломаная с кружками: точки по датам (по X, равные шаги),
/// значение метрики по Y. Подписи min/max на оси Y, даты первого и
/// последнего пункта на оси X.
class _ExerciseProgressPainter extends CustomPainter {
  final List<_ProgressPoint> points;
  final Color color;
  final Color labelColor;

  const _ExerciseProgressPainter({
    required this.points,
    required this.color,
    required this.labelColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final values = points.map((p) => p.value).toList();
    final maxV = values.reduce((a, b) => b > a ? b : a);
    final minV = values.reduce((a, b) => b < a ? b : a);
    final range = (maxV - minV).abs() < 0.001 ? 1.0 : maxV - minV;

    const leftPad = 36.0;
    const rightPad = 8.0;
    const topPad = 8.0;
    const bottomPad = 18.0;
    final w = size.width - leftPad - rightPad;
    final h = size.height - topPad - bottomPad;
    final n = points.length;
    final xStep = w / (n - 1);

    double xOf(int i) => leftPad + xStep * i;
    double yOf(double v) => topPad + h * (1 - (v - minV) / range);

    // Горизонтальная сетка.
    final gridPaint = Paint()
      ..color = labelColor.withValues(alpha: 0.12)
      ..strokeWidth = 1;
    for (var i = 0; i <= 2; i++) {
      final y = topPad + h * i / 2;
      canvas.drawLine(
          Offset(leftPad, y), Offset(size.width - rightPad, y), gridPaint);
    }

    // Подписи min/max на оси Y.
    final labelStyle = TextStyle(fontSize: 9, color: labelColor);
    final maxTp = TextPainter(
      text: TextSpan(
          text: maxV.toStringAsFixed(maxV >= 100 ? 0 : 1), style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    maxTp.paint(canvas, Offset(0, topPad - maxTp.height / 2));

    final minTp = TextPainter(
      text: TextSpan(
          text: minV.toStringAsFixed(minV >= 100 ? 0 : 1), style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    minTp.paint(canvas, Offset(0, topPad + h - minTp.height / 2));

    // Ломаная линия.
    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    for (var i = 0; i < n; i++) {
      final x = xOf(i);
      final y = yOf(points[i].value);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, linePaint);

    // Кружки в точках.
    final dotPaint = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      canvas.drawCircle(Offset(xOf(i), yOf(points[i].value)), 3, dotPaint);
    }

    // Даты первого и последнего пункта на оси X.
    final first = points.first.date;
    final last = points.last.date;
    final firstTp = TextPainter(
      text: TextSpan(text: '${first.day}.${first.month}', style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    firstTp.paint(canvas, Offset(leftPad, size.height - bottomPad + 4));

    final lastTp = TextPainter(
      text: TextSpan(text: '${last.day}.${last.month}', style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    lastTp.paint(canvas,
        Offset(size.width - rightPad - lastTp.width, size.height - bottomPad + 4));
  }

  @override
  bool shouldRepaint(covariant _ExerciseProgressPainter oldDelegate) =>
      oldDelegate.points.length != points.length ||
      oldDelegate.color != color ||
      oldDelegate.labelColor != labelColor;
}

/// План Синего (фаза 2): stacked-столбцы типов активности за 7 дней —
/// минуты по дням, стек по activityType (силовая/кардио/растяжка).
/// День без записей — серая заглушка 2px; записи без durationMin — серый.
class _ActivityTypeBars extends StatelessWidget {
  final List<FitnessWorkout> items;
  final ThemeData theme;
  final ColorScheme cs;
  const _ActivityTypeBars(
      {required this.items, required this.theme, required this.cs});

  Color _colorOf(FitnessActivityType t) => switch (t) {
        FitnessActivityType.strength => cs.primary,
        FitnessActivityType.cardio => cs.tertiary,
        FitnessActivityType.stretch => cs.secondary,
      };

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final now = DateTime.now();
    final days = <DateTime>[
      for (var i = 6; i >= 0; i--) DateTime(now.year, now.month, now.day - i),
    ];

    // Минуты по типам для каждого дня и факт наличия записей.
    final perDay = <DateTime, Map<FitnessActivityType, int>>{
      for (final d in days) d: {},
    };
    final hasRecords = <DateTime, bool>{for (final d in days) d: false};
    for (final w in items) {
      final t = w.occurredAt;
      final d = DateTime(t.year, t.month, t.day);
      if (!perDay.containsKey(d)) continue;
      hasRecords[d] = true;
      final m = perDay[d]!;
      m[w.activityType] = (m[w.activityType] ?? 0) + (w.durationMin ?? 0);
    }

    var maxTotal = 0;
    for (final d in days) {
      final total = perDay[d]!.values.fold<int>(0, (a, b) => a + b);
      if (total > maxTotal) maxTotal = total;
    }

    // Типы, которые реально встречаются в items — для легенды.
    final present = <FitnessActivityType>{for (final w in items) w.activityType};
    final legendTypes = FitnessActivityType.values
        .where((t) => present.contains(t))
        .toList();

    const names = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];
    const barAreaHeight = 62.0;

    int totalOf(DateTime d) => perDay[d]!.values.fold<int>(0, (a, b) => a + b);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Типы активности за 7 дней, мин'),
            style: theme.textTheme.labelMedium
                ?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        SizedBox(
          height: barAreaHeight + 18,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final d in days)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          totalOf(d) > 0 ? '${totalOf(d)}' : '',
                          style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 9, color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 2),
                        if (totalOf(d) > 0 && maxTotal > 0)
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final t in FitnessActivityType.values)
                                if ((perDay[d]![t] ?? 0) > 0)
                                  Container(
                                    height: (barAreaHeight *
                                            (perDay[d]![t] ?? 0) /
                                            maxTotal)
                                        .clamp(2.0, barAreaHeight),
                                    color: _colorOf(t),
                                  ),
                            ],
                          )
                        else
                          Container(
                            height: 2,
                            decoration: BoxDecoration(
                              color: hasRecords[d] == true
                                  ? cs.outlineVariant.withValues(alpha: 0.6)
                                  : cs.outlineVariant.withValues(alpha: 0.4),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final d in days)
              Expanded(
                child: Center(
                  child: Text(names[d.weekday - 1],
                      style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 9, color: cs.onSurfaceVariant)),
                ),
              ),
          ],
        ),
        if (legendTypes.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              for (final t in legendTypes)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: _colorOf(t),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(tr(t.title),
                        style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 9, color: cs.onSurfaceVariant)),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// План Синего (фаза 4): топ-6 упражнений за 30 дней по названию
/// (FitnessWorkout.title) — горизонтальные полосы, ширина пропорциональна
/// значению. Метрика: подходы (по умолчанию), повторы (sets×reps) или
/// тоннаж (volumeKg, только записи с весом > 0).
class _TopExercisesCard extends StatefulWidget {
  final List<FitnessWorkout> items;
  final ThemeData theme;
  final ColorScheme cs;
  const _TopExercisesCard(
      {required this.items, required this.theme, required this.cs});

  @override
  State<_TopExercisesCard> createState() => _TopExercisesCardState();
}

class _TopExercisesCardState extends State<_TopExercisesCard> {
  String _mode = 'sets';

  static const _modes = ['sets', 'reps', 'tons'];

  String _label(String m) => switch (m) {
        'reps' => tr('Повторы'),
        'tons' => tr('Тоннаж'),
        _ => tr('Подходы'),
      };

  double _valueOf(FitnessWorkout w, String m) => switch (m) {
        'reps' => (w.sets * w.reps).toDouble(),
        'tons' => w.volumeKg,
        _ => w.sets.toDouble(),
      };

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final cs = widget.cs;
    final from = DateTime.now().subtract(const Duration(days: 30));
    final recent = widget.items
        .where((w) => w.occurredAt.isAfter(from))
        .where((w) => _mode != 'tons' || w.weightKg > 0)
        .toList();
    if (recent.isEmpty) return const SizedBox.shrink();

    final totals = <String, double>{};
    for (final w in recent) {
      totals.update(w.title, (old) => old + _valueOf(w, _mode),
          ifAbsent: () => _valueOf(w, _mode));
    }
    final top = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top6 = top.take(6).toList();
    final maxV = top6.first.value;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Топ упражнений за 30 дней'),
            style: theme.textTheme.labelMedium
                ?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final m in _modes)
            ChoiceChip(
              label: Text(_label(m), style: const TextStyle(fontSize: 11)),
              selected: m == _mode,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => setState(() => _mode = m),
            ),
        ]),
        if (_mode == 'tons') ...[
          const SizedBox(height: 4),
          Text(
            tr('Только упражнения с весом — свой вес в тоннаж не входит'),
            style: theme.textTheme.labelSmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 8),
        for (final e in top6) ...[
          Row(
            children: [
              Expanded(
                flex: 4,
                child: Text(e.key,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 5,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: maxV <= 0
                        ? 0
                        : ((e.value / maxV).clamp(0.0, 1.0)).toDouble(),
                    child: Container(
                      height: 10,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 48,
                child: Text(e.value.toStringAsFixed(0),
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
              ),
            ],
          ),
          const SizedBox(height: 6),
        ],
      ],
    );
  }
}

/// Сегмент кольца баланса: тип активности, значение и цвет.
class _RingSegment {
  final FitnessActivityType type;
  final int value;
  final Color color;
  const _RingSegment(
      {required this.type, required this.value, required this.color});
}

/// План Синего (фаза 4): кольцо баланса типов активности за 30 дней —
/// сегменты по activityType (strength/cardio/stretch), вес сегмента — сумма
/// минут (durationMin), а если суммарно 0 минут — число записей. В центре —
/// суммарное значение (минуты или «записей»), легенда — цвет, название, доля %.
class _ActivityBalanceRing extends StatelessWidget {
  final List<FitnessWorkout> items;
  final ThemeData theme;
  final ColorScheme cs;
  const _ActivityBalanceRing(
      {required this.items, required this.theme, required this.cs});

  Color _colorOf(FitnessActivityType t) => switch (t) {
        FitnessActivityType.strength => cs.primary,
        FitnessActivityType.cardio => cs.tertiary,
        FitnessActivityType.stretch => cs.secondary,
      };

  @override
  Widget build(BuildContext context) {
    final theme = this.theme;
    final cs = this.cs;
    final from = DateTime.now().subtract(const Duration(days: 30));
    final recent = items.where((w) => w.occurredAt.isAfter(from)).toList();
    if (recent.isEmpty) return const SizedBox.shrink();

    // Сумма минут по типам; если суммарно 0 минут — считаем по записям.
    final minutes = <FitnessActivityType, int>{
      for (final t in FitnessActivityType.values) t: 0,
    };
    final counts = <FitnessActivityType, int>{
      for (final t in FitnessActivityType.values) t: 0,
    };
    for (final w in recent) {
      minutes[w.activityType] =
          (minutes[w.activityType] ?? 0) + (w.durationMin ?? 0);
      counts[w.activityType] = (counts[w.activityType] ?? 0) + 1;
    }
    final totalMin = minutes.values.fold<int>(0, (a, b) => a + b);
    final useMinutes = totalMin > 0;
    final byType = useMinutes ? minutes : counts;
    final total = byType.values.fold<int>(0, (a, b) => a + b);
    if (total <= 0) return const SizedBox.shrink();

    final segments = [
      for (final t in FitnessActivityType.values)
        if ((byType[t] ?? 0) > 0)
          _RingSegment(
            type: t,
            value: byType[t]!,
            color: _colorOf(t),
          ),
    ];

    final centerLabel = useMinutes
        ? '$total ${tr('мин')}'
        : '$total ${tr('записей')}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Баланс типов активности за 30 дней'),
            style: theme.textTheme.labelMedium
                ?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 120,
              height: 120,
              child: CustomPaint(
                painter: _ActivityBalanceRingPainter(segments: segments),
                child: Center(
                  child: Text(
                    centerLabel,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700, color: cs.onSurface),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final s in segments)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: s.color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              tr(s.type.title),
                              style: theme.textTheme.labelMedium,
                            ),
                          ),
                          Text(
                            '${(s.value / total * 100).toStringAsFixed(0)}%',
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Donut-кольцо: дуги по сегментам, толщина ~16px. Если сегмент один —
/// кольцо полное одним цветом (sweep = 2π).
class _ActivityBalanceRingPainter extends CustomPainter {
  final List<_RingSegment> segments;
  const _ActivityBalanceRingPainter({required this.segments});

  static const _thickness = 16.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (segments.isEmpty) return;
    final total = segments.fold<int>(0, (a, s) => a + s.value);
    if (total <= 0) return;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2 - _thickness / 2 - 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    var startAngle = -math.pi / 2;
    for (final s in segments) {
      final sweep = 2 * math.pi * s.value / total;
      final paint = Paint()
        ..color = s.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = _thickness;
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _ActivityBalanceRingPainter oldDelegate) =>
      oldDelegate.segments.length != segments.length ||
      oldDelegate.segments
          .asMap()
          .entries
          .any((e) => e.value.value != segments[e.key].value);
}

/// План Синего (фаза 4, п. 1.8): RPE-зоны по неделям — stacked-столбцы
/// подходов (sets) за последние 8 недель (пн–вс). Стек по зоне RPE записи:
/// «RPE 5–6» (rpe < 7), «RPE 7–8» (7 ≤ rpe < 9), «RPE 9–10» (rpe ≥ 9),
/// «без RPE» (rpe == null). RPE указан на запись целиком — все её подходы
/// отнесены к одной зоне. Порог: нужно ≥3 недели с записями, иначе заглушка.
class _RpeZonesCard extends StatelessWidget {
  final List<FitnessWorkout> items;
  final ThemeData theme;
  final ColorScheme cs;
  const _RpeZonesCard(
      {required this.items, required this.theme, required this.cs});

  /// Зоны стека: порядок снизу вверх и в легенде.
  static const _zones = ['rpe5_6', 'rpe7_8', 'rpe9_10', 'noRpe'];

  String _zoneLabel(String z) => switch (z) {
        'rpe5_6' => tr('RPE 5–6'),
        'rpe7_8' => tr('RPE 7–8'),
        'rpe9_10' => tr('RPE 9–10'),
        _ => tr('без RPE'),
      };

  Color _zoneColor(String z) => switch (z) {
        'rpe5_6' => cs.tertiary,
        'rpe7_8' => cs.primary,
        'rpe9_10' => cs.error,
        _ => cs.outlineVariant.withValues(alpha: 0.6),
      };

  String _zoneOf(FitnessWorkout w) {
    final rpe = w.rpe;
    if (rpe == null) return 'noRpe';
    if (rpe < 7) return 'rpe5_6';
    if (rpe < 9) return 'rpe7_8';
    return 'rpe9_10';
  }

  @override
  Widget build(BuildContext context) {
    final theme = this.theme;
    final cs = this.cs;
    if (items.isEmpty) return const SizedBox.shrink();

    // Последние 8 недель (пн–вс); start — понедельник самой старой недели.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final monday =
        DateTime(today.year, today.month, today.day - (today.weekday - 1));
    const weeks = 8;
    final start = DateTime(
        monday.year, monday.month, monday.day - (weeks - 1) * 7);

    // Подходы по зонам RPE для каждой недели + факт наличия записей.
    final perWeek = <int, Map<String, int>>{
      for (var i = 0; i < weeks; i++) i: {},
    };
    final weekHasRecords = <int, bool>{
      for (var i = 0; i < weeks; i++) i: false,
    };
    for (final w in items) {
      final t = w.occurredAt;
      final d = DateTime(t.year, t.month, t.day);
      if (d.isBefore(start) || d.isAfter(today)) continue;
      final idx = d.difference(start).inDays ~/ 7;
      if (idx < 0 || idx >= weeks) continue;
      weekHasRecords[idx] = true;
      final m = perWeek[idx]!;
      final z = _zoneOf(w);
      m[z] = (m[z] ?? 0) + w.sets;
    }

    var weeksWithRecords = 0;
    var maxTotal = 0;
    for (var i = 0; i < weeks; i++) {
      if (weekHasRecords[i] == true) weeksWithRecords++;
      final total = perWeek[i]!.values.fold<int>(0, (a, b) => a + b);
      if (total > maxTotal) maxTotal = total;
    }

    int totalOf(int i) => perWeek[i]!.values.fold<int>(0, (a, b) => a + b);

    /// Короткая дата понедельника недели (dd.MM).
    String weekLabel(int i) {
      final mon = DateTime(start.year, start.month, start.day + i * 7);
      return '${mon.day.toString().padLeft(2, '0')}.'
          '${mon.month.toString().padLeft(2, '0')}';
    }

    const barAreaHeight = 62.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('RPE-зоны по неделям (подходы)'),
            style: theme.textTheme.labelMedium
                ?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 2),
        Text(
          tr('RPE указан на запись целиком — подходы отнесены к её зоне.'),
          style:
              theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        if (weeksWithRecords < 3)
          Text(
            tr('Мало данных ({n}) недель с тренировками — нужно минимум 3.',
                {'n': weeksWithRecords}),
            style: theme.textTheme.labelSmall
                ?.copyWith(color: cs.onSurfaceVariant),
          )
        else ...[
          SizedBox(
            height: barAreaHeight + 18,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < weeks; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            totalOf(i) > 0 ? '${totalOf(i)}' : '',
                            style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 9, color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 2),
                          if (totalOf(i) > 0 && maxTotal > 0)
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final z in _zones)
                                  if ((perWeek[i]![z] ?? 0) > 0)
                                    Container(
                                      height: (barAreaHeight *
                                              (perWeek[i]![z] ?? 0) /
                                              maxTotal)
                                          .clamp(2.0, barAreaHeight),
                                      color: _zoneColor(z),
                                    ),
                              ],
                            )
                          else
                            Container(
                              height: 2,
                              decoration: BoxDecoration(
                                color: cs.outlineVariant.withValues(alpha: 0.4),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              for (var i = 0; i < weeks; i++)
                Expanded(
                  child: Center(
                    child: Text(weekLabel(i),
                        style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 9, color: cs.onSurfaceVariant)),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 6),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            for (final z in _zones)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: _zoneColor(z),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(_zoneLabel(z),
                      style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 9, color: cs.onSurfaceVariant)),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// План Синего: недельные тренды — сумма метрики за неделю (пн–вс) за последние
/// 12 недель + скользящее среднее окна 4 недели. Недели без записей — разрыв
/// линии (не ноль), точки только там, где есть данные. Порог: нужно ≥3 недели
/// с записями, иначе заглушка; записей нет — SizedBox.shrink().
class _WeeklyTrendCard extends StatefulWidget {
  final List<FitnessWorkout> items;
  final ThemeData theme;
  final ColorScheme cs;
  const _WeeklyTrendCard(
      {required this.items, required this.theme, required this.cs});

  @override
  State<_WeeklyTrendCard> createState() => _WeeklyTrendCardState();
}

class _WeeklyTrendCardState extends State<_WeeklyTrendCard> {
  String _mode = 'sets';

  static const _modes = ['sets', 'reps', 'tons', 'srpe', 'min'];

  String _label(String m) => switch (m) {
        'reps' => tr('Повторы'),
        'tons' => tr('Тоннаж'),
        'srpe' => tr('sRPE'),
        'min' => tr('Минуты'),
        _ => tr('Подходы'),
      };

  double _valueOf(FitnessWorkout w, String m) => switch (m) {
        'reps' => (w.sets * w.reps).toDouble(),
        'tons' => w.volumeKg,
        'srpe' => (w.rpe ?? 0) * (w.durationMin ?? 0),
        'min' => (w.durationMin ?? 0).toDouble(),
        _ => w.sets.toDouble(),
      };

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final cs = widget.cs;
    if (widget.items.isEmpty) return const SizedBox.shrink();

    // Последние 12 недель (пн–вс); monday — понедельник текущей недели.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final monday =
        DateTime(today.year, today.month, today.day - (today.weekday - 1));
    const weeks = 12;
    final start =
        DateTime(monday.year, monday.month, monday.day - (weeks - 1) * 7);

    // Сумма метрики по неделям + факт наличия записей.
    final sums = List<double>.filled(weeks, 0);
    final hasRecords = List<bool>.filled(weeks, false);
    for (final w in widget.items) {
      final t = w.occurredAt;
      final d = DateTime(t.year, t.month, t.day);
      if (d.isBefore(start) || d.isAfter(today)) continue;
      final idx = d.difference(start).inDays ~/ 7;
      if (idx < 0 || idx >= weeks) continue;
      hasRecords[idx] = true;
      sums[idx] += _valueOf(w, _mode);
    }

    var weeksWithRecords = 0;
    for (var i = 0; i < weeks; i++) {
      if (hasRecords[i]) weeksWithRecords++;
    }

    // Скользящее среднее окна 4 недели — только по неделям с данными;
    // если в окне <3 недель с данными — null (точку не рисуем).
    final ma = List<double?>.filled(weeks, null);
    for (var i = 0; i < weeks; i++) {
      final window = <double>[];
      for (var j = i - 3; j <= i; j++) {
        if (j >= 0 && hasRecords[j]) window.add(sums[j]);
      }
      if (window.length >= 3) {
        ma[i] = window.reduce((a, b) => a + b) / window.length;
      }
    }

    /// Короткая дата понедельника недели (dd.MM).
    String weekLabel(int i) {
      final mon = DateTime(start.year, start.month, start.day + i * 7);
      return '${mon.day.toString().padLeft(2, '0')}.'
          '${mon.month.toString().padLeft(2, '0')}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Недельные тренды (12 недель)'),
            style: theme.textTheme.labelMedium
                ?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 2),
        Text(
          tr('Линия — сумма за неделю, тонкая — скользящее среднее за 4 недели'),
          style:
              theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final m in _modes)
            ChoiceChip(
              label: Text(_label(m), style: const TextStyle(fontSize: 11)),
              selected: m == _mode,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => setState(() => _mode = m),
            ),
        ]),
        const SizedBox(height: 8),
        if (weeksWithRecords < 3)
          Text(
            tr('Мало данных ({n}) недель с тренировками — нужно минимум 3.',
                {'n': weeksWithRecords}),
            style: theme.textTheme.labelSmall
                ?.copyWith(color: cs.onSurfaceVariant),
          )
        else
          SizedBox(
            height: 140,
            child: CustomPaint(
              painter: _WeeklyTrendPainter(
                sums: sums,
                hasRecords: hasRecords,
                movingAverage: ma,
                weekLabels: [for (var i = 0; i < weeks; i++) weekLabel(i)],
                color: cs.primary,
                maColor: cs.tertiary,
                labelColor: cs.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

/// План Синего: ломаная недельных сумм (cs.primary) с разрывами на неделях
/// без записей + скользящее среднее окна 4 недели (cs.tertiary, тоньше).
/// Подписи min/max на оси Y, первая и последняя дата недели (dd.MM
/// понедельника) на оси X.
class _WeeklyTrendPainter extends CustomPainter {
  final List<double> sums;
  final List<bool> hasRecords;
  final List<double?> movingAverage;
  final List<String> weekLabels;
  final Color color;
  final Color maColor;
  final Color labelColor;

  const _WeeklyTrendPainter({
    required this.sums,
    required this.hasRecords,
    required this.movingAverage,
    required this.weekLabels,
    required this.color,
    required this.maColor,
    required this.labelColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final n = sums.length;
    // min/max по всем рисуемым значениям (суммы и скользящее среднее).
    var minV = double.infinity;
    var maxV = double.negativeInfinity;
    for (var i = 0; i < n; i++) {
      if (hasRecords[i]) {
        if (sums[i] < minV) minV = sums[i];
        if (sums[i] > maxV) maxV = sums[i];
      }
      final m = movingAverage[i];
      if (m != null) {
        if (m < minV) minV = m;
        if (m > maxV) maxV = m;
      }
    }
    if (minV == double.infinity) return;
    final range = (maxV - minV).abs() < 0.001 ? 1.0 : maxV - minV;

    const leftPad = 36.0;
    const rightPad = 8.0;
    const topPad = 8.0;
    const bottomPad = 18.0;
    final w = size.width - leftPad - rightPad;
    final h = size.height - topPad - bottomPad;
    final xStep = w / (n - 1);

    double xOf(int i) => leftPad + xStep * i;
    double yOf(double v) => topPad + h * (1 - (v - minV) / range);

    // Горизонтальная сетка.
    final gridPaint = Paint()
      ..color = labelColor.withValues(alpha: 0.12)
      ..strokeWidth = 1;
    for (var i = 0; i <= 2; i++) {
      final y = topPad + h * i / 2;
      canvas.drawLine(
          Offset(leftPad, y), Offset(size.width - rightPad, y), gridPaint);
    }

    // Подписи min/max на оси Y.
    final labelStyle = TextStyle(fontSize: 9, color: labelColor);
    final maxTp = TextPainter(
      text: TextSpan(
          text: maxV.toStringAsFixed(maxV >= 100 ? 0 : 1), style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    maxTp.paint(canvas, Offset(0, topPad - maxTp.height / 2));

    final minTp = TextPainter(
      text: TextSpan(
          text: minV.toStringAsFixed(minV >= 100 ? 0 : 1), style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    minTp.paint(canvas, Offset(0, topPad + h - minTp.height / 2));

    // Ломаная сумм: разрыв на неделях без записей.
    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    var penDown = false;
    for (var i = 0; i < n; i++) {
      if (!hasRecords[i]) {
        penDown = false;
        continue;
      }
      final x = xOf(i);
      final y = yOf(sums[i]);
      if (penDown) {
        path.lineTo(x, y);
      } else {
        path.moveTo(x, y);
        penDown = true;
      }
    }
    canvas.drawPath(path, linePaint);

    // Скользящее среднее — тонкая линия, тоже с разрывами.
    final maPaint = Paint()
      ..color = maColor
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final maPath = Path();
    var maPenDown = false;
    for (var i = 0; i < n; i++) {
      final m = movingAverage[i];
      if (m == null) {
        maPenDown = false;
        continue;
      }
      final x = xOf(i);
      final y = yOf(m);
      if (maPenDown) {
        maPath.lineTo(x, y);
      } else {
        maPath.moveTo(x, y);
        maPenDown = true;
      }
    }
    canvas.drawPath(maPath, maPaint);

    // Точки только там, где есть данные.
    final dotPaint = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      if (!hasRecords[i]) continue;
      canvas.drawCircle(Offset(xOf(i), yOf(sums[i])), 3, dotPaint);
    }
    final maDotPaint = Paint()..color = maColor;
    for (var i = 0; i < n; i++) {
      final m = movingAverage[i];
      if (m == null) continue;
      canvas.drawCircle(Offset(xOf(i), yOf(m)), 2, maDotPaint);
    }

    // Даты первой и последней недели на оси X.
    final firstTp = TextPainter(
      text: TextSpan(text: weekLabels.first, style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    firstTp.paint(canvas, Offset(leftPad, size.height - bottomPad + 4));

    final lastTp = TextPainter(
      text: TextSpan(text: weekLabels.last, style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    lastTp.paint(canvas,
        Offset(size.width - rightPad - lastTp.width, size.height - bottomPad + 4));
  }

  @override
  bool shouldRepaint(covariant _WeeklyTrendPainter oldDelegate) {
    if (oldDelegate.color != color ||
        oldDelegate.maColor != maColor ||
        oldDelegate.labelColor != labelColor) {
      return true;
    }
    if (oldDelegate.sums.length != sums.length) {
      return true;
    }
    for (var i = 0; i < sums.length; i++) {
      if (oldDelegate.sums[i] != sums[i] ||
          oldDelegate.hasRecords[i] != hasRecords[i] ||
          oldDelegate.movingAverage[i] != movingAverage[i]) {
        return true;
      }
    }
    return false;
  }
}

/// План Синего (фитнес, остаток): спарклайн в списке записей — мини-линия
/// тренда этого упражнения за 30 дней. Для записи ищем другие записи с тем
/// же title за последние 30 дней, значение по дню: если weightKg > 0 →
/// максимум weightKg*reps, иначе максимум reps (или durationMin если reps==0).
/// Если точек <2 — ничего не рисуем (SizedBox.shrink).
class _WorkoutSpark extends StatelessWidget {
  final List<FitnessWorkout> all;
  final FitnessWorkout item;
  final Color color;
  const _WorkoutSpark(
      {required this.all, required this.item, required this.color});

  double _valueOf(FitnessWorkout w) {
    if (w.weightKg > 0) return w.reps * w.weightKg;
    if (w.reps > 0) return w.reps.toDouble();
    return (w.durationMin ?? 0).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final from = now.subtract(const Duration(days: 30));
    final same = all
        .where((w) => w.title == item.title)
        .where((w) => w.occurredAt.isAfter(from))
        .toList();
    if (same.length < 2) return const SizedBox.shrink();

    // Максимум значения по каждому дню.
    final byDay = <DateTime, double>{};
    for (final w in same) {
      final t = w.occurredAt;
      final d = DateTime(t.year, t.month, t.day);
      final v = _valueOf(w);
      byDay.update(d, (old) => v > old ? v : old, ifAbsent: () => v);
    }
    final days = byDay.keys.toList()..sort();
    if (days.length < 2) return const SizedBox.shrink();

    final values = [for (final d in days) byDay[d]!];
    final minV = values.reduce((a, b) => b < a ? b : a);
    final maxV = values.reduce((a, b) => b > a ? b : a);
    final range = (maxV - minV).abs() < 0.001 ? 1.0 : maxV - minV;

    return SizedBox(
      width: 64,
      height: 18,
      child: CustomPaint(
        painter: _SparkPainter(
          values: values,
          minV: minV,
          range: range,
          color: color,
        ),
      ),
    );
  }
}

/// Ломаная без осей: точки по дате (равные шаги по X), значение по Y.
class _SparkPainter extends CustomPainter {
  final List<double> values;
  final double minV;
  final double range;
  final Color color;
  const _SparkPainter({
    required this.values,
    required this.minV,
    required this.range,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    const pad = 2.0;
    final w = size.width - pad * 2;
    final h = size.height - pad * 2;
    final n = values.length;
    final xStep = w / (n - 1);

    double xOf(int i) => pad + xStep * i;
    double yOf(double v) => pad + h * (1 - (v - minV) / range);

    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    for (var i = 0; i < n; i++) {
      final x = xOf(i);
      final y = yOf(values[i]);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, linePaint);

    final dotPaint = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      canvas.drawCircle(Offset(xOf(i), yOf(values[i])), 1.5, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SparkPainter oldDelegate) =>
      oldDelegate.values.length != values.length ||
      oldDelegate.color != color ||
      oldDelegate.minV != minV ||
      oldDelegate.range != range;
}
