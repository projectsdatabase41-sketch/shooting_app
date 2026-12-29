import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/nutrition_dish.dart';
import '../models/nutrition_meal.dart';
import '../services/ai_service.dart';
import '../services/nutrition_service.dart';
import '../services/personal_health_sync.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';
import '../widgets/nutrition_trend_card.dart';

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
    // Открывая дневник, подтягиваем изменения из личной базы: записи,
    // добавленные с другого устройства или ИИ через Supabase, не появятся,
    // пока не сделать ручной pull. Ошибки сети не мешают локальному списку.
    unawaited(PersonalHealthSync(context.read<AppDataStore>().db).pull().then((_) {
      if (mounted) _reload();
    }));
  }

  /// Отзыв 21: ручная правка питания сразу уходит в личную базу (своя
  /// таблица). Нет сети — таблица встаёт в очередь health_sync_pending.
  void _pushToBase(List<SyncTable> tables) {
    unawaited(PersonalHealthSync(context.read<AppDataStore>().db)
        .pushNowOrQueue(tables: tables));
  }

  void _reload() {
    final items = _service.list();
    setState(() {
      _items = items;
      _week = NutritionWeekSummary.of(items,
          from: DateTime.now().subtract(const Duration(days: 6)));
    });
  }

  /// «Своя база»: отправить/загрузить питание, блюда и физупражнения.
  /// Нашего сервера в цепочке нет — данные идут с устройства в проект
  /// пользователя по его токену (BYOS).
  Future<void> _sync() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.cloud_upload_outlined),
            title: Text(tr('Отправить в свою базу')),
            subtitle: Text(tr('Питание, блюда, физупражнения и самочувствие уйдут в ваш проект Supabase; заметки — зашифрованными')),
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
    // Всё, что синхронизируется сейчас: питание, блюда, физупражнения и самочувствие.
    final error = choice == 'push'
        ? await sync.pushNowOrQueue()
        : await sync.pull();
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ??
          (choice == 'push' ? tr('Отправлено в свою базу') : tr('Загружено из своей базы'))),
    ));
  }

  /// Отзыв 21: синхронизация питания свайпом сверху вниз — в обе стороны:
  /// отправляем локальное в свою базу и забираем новое с других устройств.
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

  Future<void> _analyze() async {
    final meal = await showDialog<NutritionMeal>(
      context: context,
      builder: (_) => _AnalyzerDialog(service: _service),
    );
    if (meal == null) return;
    _service.save(meal);
    _reload();
    _pushToBase([PersonalHealthSync.meals]);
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
    _pushToBase([PersonalHealthSync.meals]);
  }

  /// Управление личными блюдами: создать, посмотреть, удалить.
  Future<void> _dishes() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _DishesDialog(service: _service),
    );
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
    _pushToBase([PersonalHealthSync.meals]);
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
          // Отзыв 21: вместо четырёх кнопок в шапке — одна основная
          // («Анализатор калорий») и меню «⋮» с остальными действиями.
          PopupMenuButton<String>(
            tooltip: tr('Ещё'),
            position: PopupMenuPosition.under,
            onSelected: (v) {
              switch (v) {
                case 'sync':
                  _sync();
                case 'refresh':
                  _refreshSync();
                case 'repeat':
                  _repeatLast();
                case 'dishes':
                  _dishes();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'sync',
                  child: Text(tr('Своя база: отправить и загрузить'))),
              PopupMenuItem(
                  value: 'refresh',
                  child: Text(tr('Синхронизировать сейчас (в обе стороны)'))),
              if (_items.isNotEmpty)
                PopupMenuItem(
                    value: 'repeat', child: Text(tr('Повторить последний приём'))),
              PopupMenuItem(value: 'dishes', child: Text(tr('Мои блюда'))),
            ],
            child: const GlassCircleButton(icon: BoldIcon(Icons.more_vert)),
          ),
          // Отзыв 19: «Добавить вручную» и «Анализатор калорий» открывали один
          // и тот же диалог с записью в базу — оставлена одна кнопка.
          GlassCircleButton(
            tooltip: tr('Анализатор калорий'),
            onTap: _analyze,
            icon: const Icon(Icons.calculate_outlined),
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
                    const SizedBox(height: 10),
              // Отзыв 30b: графики питания за неделю (калории/БЖУ против нормы) —
              // карточка уже была, но нигде не показывалась.
              NutritionTrendCard(meals: _items),
                    const SizedBox(height: 10),
                    for (final m in _items) ...[
                      _mealCard(theme, cs, m),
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
              Row(children: [
                _metric(theme, tr('Приёмов'), '${_week.meals}'),
                // Отзыв 30b: если КБЖУ не заполнены — не показываем ноль как факт.
        _metric(theme, tr('Ккал'),
            _week.kcal > 0 ? _week.kcal.toStringAsFixed(0) : (_week.meals > 0 ? '—' : '0')),
                _metric(theme, tr('В среднем/день'),
                    _week.kcalPerDay > 0 ? _week.kcalPerDay.toStringAsFixed(0) : (_week.meals > 0 ? '—' : '0')),
              ]),
              const SizedBox(height: 6),
              Text(
                tr(
              _week.kcal > 0
                  ? 'Б {p} · Ж {f} · У {c} за неделю'
                  : 'КБЖУ не заполнены — откройте приём и укажите вручную',
              {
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
            Text('$df · ${m.kcal > 0 ? '${m.kcal.toStringAsFixed(0)} ккал' : tr('ккал не указаны')}'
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

  /// Выбрать блюдо и порцию — КБЖУ подставятся из расчёта на 100 г.
  Future<void> _pickDish() async {
    final picked = await showDialog<({NutritionDish dish, double grams})>(
      context: context,
      builder: (_) => _PickDishDialog(service: widget.service),
    );
    if (picked == null || !mounted) return;
    final meal = NutritionService.mealFromDish(picked.dish, picked.grams);
    setState(() {
      _desc.text = meal.description;
      _grams.text = meal.grams.toStringAsFixed(0);
      _kcal.text = meal.kcal.toStringAsFixed(0);
      _protein.text = meal.proteinG.toStringAsFixed(1);
      _fat.text = meal.fatG.toStringAsFixed(1);
      _carbs.text = meal.carbsG.toStringAsFixed(1);
      _confidence = 1;
      _source = 'dish';
      _assumptions = '';
    });
  }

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
      // Отзыв 19: при клавиатуре окно уходило под шапку — заголовок и
      // содержимое больше не наезжают, диалог прокручивается.
      scrollable: true,
      insetPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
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
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _pickDish,
                icon: const Icon(Icons.restaurant_menu, size: 18),
                label: Text(tr('Из моих блюд')),
              ),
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

/// Управление личными блюдами: список, создание, удаление.
class _DishesDialog extends StatefulWidget {
  final NutritionService service;
  const _DishesDialog({required this.service});

  @override
  State<_DishesDialog> createState() => _DishesDialogState();
}

class _DishesDialogState extends State<_DishesDialog> {
  late final TextEditingController _name;
  late final TextEditingController _kcal;
  late final TextEditingController _protein;
  late final TextEditingController _fat;
  late final TextEditingController _carbs;
  late final TextEditingController _portion;
  List<NutritionDish> _items = const [];

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    _kcal = TextEditingController();
    _protein = TextEditingController();
    _fat = TextEditingController();
    _carbs = TextEditingController();
    _portion = TextEditingController(text: '100');
    _load();
  }

  void _load() => setState(() => _items = widget.service.dishes());

  double _n(TextEditingController c) =>
      double.tryParse(c.text.trim().replaceAll(',', '.')) ?? 0;

  @override
  void dispose() {
    for (final c in [_name, _kcal, _protein, _fat, _carbs, _portion]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Мои блюда')),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_items.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final d in _items)
                      ListTile(
                        dense: true,
                        title: Text(d.name),
                        subtitle: Text(tr(
                            '{k} ккал · Б {p} · Ж {f} · У {c} на 100 г', {
                          'k': d.kcalPer100g.toStringAsFixed(0),
                          'p': d.proteinPer100g.toStringAsFixed(1),
                          'f': d.fatPer100g.toStringAsFixed(1),
                          'c': d.carbsPer100g.toStringAsFixed(1),
                        })),
                        trailing: IconButton(
                          tooltip: tr('Удалить'),
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () {
                            widget.service.deleteDish(d.id);
                            _load();
                            unawaited(PersonalHealthSync(widget.service.db)
                                .pushNowOrQueue(tables: [PersonalHealthSync.dishes]));
                          },
                        ),
                      ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(tr('Пока нет своих блюд.'),
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            const Divider(),
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: tr('Название блюда')),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _kcal,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Ккал/100 г')),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _protein,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Б/100')),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _fat,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Ж/100')),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _carbs,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('У/100')),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            TextField(
              controller: _portion,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Порция по умолчанию, г')),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Закрыть'))),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) return;
            widget.service.saveDish(NutritionDish(
              id: NutritionService.newId(),
              name: name,
              kcalPer100g: _n(_kcal),
              proteinPer100g: _n(_protein),
              fatPer100g: _n(_fat),
              carbsPer100g: _n(_carbs),
              defaultPortionG: _n(_portion) == 0 ? 100 : _n(_portion),
              createdAt: DateTime.now(),
            ));
            unawaited(PersonalHealthSync(widget.service.db)
                .pushNowOrQueue(tables: [PersonalHealthSync.dishes]));
            _name.clear();
            _kcal.clear();
            _protein.clear();
            _fat.clear();
            _carbs.clear();
            _portion.text = '100';
            _load();
          },
          child: Text(tr('Сохранить блюдо')),
        ),
      ],
    );
  }
}

/// Выбор блюда и порции для подстановки в приём пищи.
class _PickDishDialog extends StatelessWidget {
  final NutritionService service;
  const _PickDishDialog({required this.service});

  @override
  Widget build(BuildContext context) {
    final dishes = service.dishes();
    return AlertDialog(
      title: Text(tr('Из моих блюд')),
      content: SizedBox(
        width: 420,
        child: dishes.isEmpty
            ? Text(tr('Своих блюд пока нет — создайте их в «Моих блюдах».'))
            : ListView(
                shrinkWrap: true,
                children: [
                  for (final d in dishes)
                    ListTile(
                      dense: true,
                      title: Text(d.name),
                      subtitle: Text(tr('{k} ккал на 100 г', {
                        'k': d.kcalPer100g.toStringAsFixed(0)
                      })),
                      trailing: Wrap(spacing: 4, children: [
                        for (final g in NutritionDish.portions)
                          TextButton(
                            onPressed: () => Navigator.pop(
                                context, (dish: d, grams: g)),
                            child: Text(tr('{n} г', {'n': '${g.toStringAsFixed(0)}'})),
                          ),
                      ]),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Отмена'))),
      ],
    );
  }
}
