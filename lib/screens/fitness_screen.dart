import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/fitness_workout.dart';
import '../services/fitness_repository.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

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

  Future<void> _edit([FitnessWorkout? workout]) async {
    final result = await showDialog<FitnessWorkout>(
      context: context,
      builder: (_) => _WorkoutDialog(initial: workout),
    );
    if (result == null) return;
    _repo.save(result);
    _reload();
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
          if (_items.isNotEmpty)
            IconButton(
              tooltip: tr('Повторить последнюю'),
              onPressed: _repeatLast,
              icon: const Icon(Icons.repeat),
            ),
          IconButton(
            tooltip: tr('Добавить запись'),
            onPressed: () => _edit(),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: _items.isEmpty
            ? _empty(theme)
            : ListView(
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
                  _metric(theme, tr('Объём, кг'),
                      _week.volumeKg.toStringAsFixed(0)),
                ],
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
      '${w.volumeKg.toStringAsFixed(0)} кг объёма',
    ].join(' · ');
    return Card(
      child: ListTile(
        title: Text(w.title,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Text('$df · $detail'),
        trailing: IconButton(
          tooltip: tr('Удалить'),
          icon: Icon(Icons.delete_outline, color: cs.onSurfaceVariant),
          onPressed: () => _delete(w),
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
