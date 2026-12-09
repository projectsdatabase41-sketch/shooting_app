import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/nutrition_meal.dart';
import '../services/ai_service.dart';
import '../services/nutrition_service.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Анализатор калорий (модуль `nutrition`).
///
/// Пользователь описывает еду словами, ИИ по инструкции `nutrition.calories`
/// возвращает КБЖУ; числа можно поправить руками и сохранить. Недельный итог
/// считается по сохранённым записям, приблизительные помечены.
class NutritionScreen extends StatefulWidget {
  const NutritionScreen({super.key});

  @override
  State<NutritionScreen> createState() => _NutritionScreenState();
}

class _NutritionScreenState extends State<NutritionScreen> {
  late NutritionService _service;
  List<NutritionMeal> _items = const [];
  NutritionWeekSummary _week = NutritionWeekSummary.empty;

  @override
  void initState() {
    super.initState();
    _service = NutritionService(context.read<AppDataStore>().db);
    _reload();
  }

  void _reload() {
    final items = _service.list();
    setState(() {
      _items = items;
      _week = NutritionWeekSummary.of(items,
          from: DateTime.now().subtract(const Duration(days: 6)));
    });
  }

  Future<void> _analyze() async {
    final meal = await showDialog<NutritionMeal>(
      context: context,
      builder: (_) => _AnalyzerDialog(service: _service),
    );
    if (meal == null) return;
    _service.save(meal);
    _reload();
  }

  /// Ручной ввод без ИИ: работает офлайн и когда анализатор недоступен.
  /// Повторить последний приём: значения из последней записи, время — сейчас.
  Future<void> _repeatLast() async {
    if (_items.isEmpty) return;
    final last = _items.first;
    final meal = await showDialog<NutritionMeal>(
      context: context,
      builder: (_) => _AnalyzerDialog(service: _service, initial: last),
    );
    if (meal == null) return;
    _service.save(meal);
    _reload();
  }

  Future<void> _manual() async {
    final meal = await showDialog<NutritionMeal>(
      context: context,
      builder: (_) => _AnalyzerDialog(service: _service),
    );
    if (meal == null) return;
    _service.save(meal);
    _reload();
  }

  Future<void> _delete(NutritionMeal meal) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Удалить приём пищи?')),
        content: Text(meal.description),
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
    _service.delete(meal.id);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Питание · калории')),
        actions: [
          if (_items.isNotEmpty)
            IconButton(
              tooltip: tr('Повторить последний приём'),
              onPressed: _repeatLast,
              icon: const Icon(Icons.repeat),
            ),
          IconButton(
            tooltip: tr('Добавить вручную'),
            onPressed: _manual,
            icon: const Icon(Icons.edit_note),
          ),
          IconButton(
            tooltip: tr('Анализатор калорий'),
            onPressed: _analyze,
            icon: const Icon(Icons.calculate_outlined),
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
                  for (final m in _items) ...[
                    _mealCard(theme, cs, m),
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
              Row(children: [
                _metric(theme, tr('Приёмов'), '${_week.meals}'),
                _metric(theme, tr('Ккал'), _week.kcal.toStringAsFixed(0)),
                _metric(theme, tr('В среднем/день'),
                    _week.kcalPerDay.toStringAsFixed(0)),
              ]),
              const SizedBox(height: 6),
              Text(
                tr('Б {p} · Ж {f} · У {c} за неделю', {
                  'p': _week.proteinG.toStringAsFixed(0),
                  'f': _week.fatG.toStringAsFixed(0),
                  'c': _week.carbsG.toStringAsFixed(0),
                }),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant),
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

  Widget _mealCard(ThemeData theme, ColorScheme cs, NutritionMeal m) {
    final df = '${m.occurredAt.day.toString().padLeft(2, '0')}.'
        '${m.occurredAt.month.toString().padLeft(2, '0')}.'
        '${m.occurredAt.year}';
    final macros = 'Б ${m.proteinG.toStringAsFixed(1)} · '
        'Ж ${m.fatG.toStringAsFixed(1)} · У ${m.carbsG.toStringAsFixed(1)}';
    return Card(
      child: ListTile(
        title: Text(m.description,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$df · ${m.kcal.toStringAsFixed(0)} ккал'
                '${m.grams > 0 ? ' · ${m.grams.toStringAsFixed(0)} г' : ''}'),
            Text(macros,
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
            if (m.approximate)
              Text(tr('Приблизительно (уверенность {v})',
                      {'v': (m.confidence * 100).round()}),
                  style: theme.textTheme.labelSmall?.copyWith(color: cs.error)),
          ],
        ),
        isThreeLine: m.approximate,
        trailing: IconButton(
          tooltip: tr('Удалить'),
          icon: Icon(Icons.delete_outline, color: cs.onSurfaceVariant),
          onPressed: () => _delete(m),
        ),
      ),
    );
  }

  Widget _empty(ThemeData theme) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.restaurant_outlined,
                  size: 48, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(tr('Дневник питания пуст'),
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                tr('Опишите еду словами — анализатор оценит калории и БЖУ. '
                    'Оценку можно поправить перед сохранением.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _analyze,
                icon: const Icon(Icons.calculate_outlined),
                label: Text(tr('Открыть анализатор')),
              ),
            ],
          ),
        ),
      );
}

/// Диалог анализатора: описание → оценка ИИ → правка → сохранение.
class _AnalyzerDialog extends StatefulWidget {
  final NutritionService service;
  final NutritionMeal? initial;
  const _AnalyzerDialog({required this.service, this.initial});

  @override
  State<_AnalyzerDialog> createState() => _AnalyzerDialogState();
}

class _AnalyzerDialogState extends State<_AnalyzerDialog> {
  late final TextEditingController _desc = TextEditingController(
      text: widget.initial?.description ?? '');
  late final TextEditingController _grams = TextEditingController(
      text: widget.initial == null || widget.initial!.grams == 0
          ? ''
          : widget.initial!.grams.toStringAsFixed(0));
  late final TextEditingController _kcal = _numController(widget.initial?.kcal);
  late final TextEditingController _protein =
      _numController(widget.initial?.proteinG);
  late final TextEditingController _fat = _numController(widget.initial?.fatG);
  late final TextEditingController _carbs = _numController(widget.initial?.carbsG);

  static TextEditingController _numController(double? v) =>
      TextEditingController(
          text: v == null || v == 0 ? '' : v.toStringAsFixed(1));

  bool _busy = false;
  String? _error;
  double _confidence = 0;
  String _source = 'manual';
  String _assumptions = '';

  @override
  void dispose() {
    _desc.dispose();
    _grams.dispose();
    _kcal.dispose();
    _protein.dispose();
    _fat.dispose();
    _carbs.dispose();
    super.dispose();
  }

  double _num(TextEditingController c) =>
      double.tryParse(c.text.trim().replaceAll(',', '.')) ?? 0;

  Future<void> _estimate() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final m = await widget.service.estimate(_desc.text);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _grams.text = m.grams > 0 ? m.grams.toStringAsFixed(0) : '';
        _kcal.text = m.kcal.toStringAsFixed(0);
        _protein.text = m.proteinG.toStringAsFixed(1);
        _fat.text = m.fatG.toStringAsFixed(1);
        _carbs.text = m.carbsG.toStringAsFixed(1);
        _confidence = m.confidence;
        _source = 'ai';
        _assumptions = '';
        _desc.text = m.description;
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(tr('Анализатор калорий')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _desc,
              autofocus: true,
              minLines: 2,
              maxLines: 3,
              decoration: InputDecoration(
                  labelText: tr('Что съедено'),
                  hintText: tr('Тарелка борща и ломоть ржаного хлеба')),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _grams,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Порция, г')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _kcal,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Ккал')),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _protein,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Белки, г')),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _fat,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Жиры, г')),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _carbs,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Углеводы, г')),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            if (_assumptions.isNotEmpty)
              Text(_assumptions,
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            if (_confidence > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _confidence < 0.7
                      ? tr('Оценка приблизительная ({v}%)',
                          {'v': (_confidence * 100).round()})
                      : tr('Уверенность {v}%',
                          {'v': (_confidence * 100).round()}),
                  style: theme.textTheme.labelSmall?.copyWith(
                      color: _confidence < 0.7
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!,
                    style: TextStyle(color: theme.colorScheme.error)),
              ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                tr('Это дневник питания, не медицинская рекомендация.'),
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
        OutlinedButton(
          onPressed: _busy ? null : _estimate,
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(tr('Оценить ИИ')),
        ),
        FilledButton(
          onPressed: () {
            final description = _desc.text.trim();
            if (description.isEmpty) return;
            Navigator.pop(
              context,
              NutritionMeal(
                id: NutritionService.newId(),
                occurredAt: DateTime.now(),
                description: description,
                grams: _num(_grams),
                kcal: _num(_kcal),
                proteinG: _num(_protein),
                fatG: _num(_fat),
                carbsG: _num(_carbs),
                confidence: _confidence,
                source: _source,
              ),
            );
          },
          child: Text(tr('Сохранить')),
        ),
      ],
    );
  }
}
