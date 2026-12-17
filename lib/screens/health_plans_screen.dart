import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/health_plan.dart';
import '../services/health_plan_repository.dart';
import '../services/personal_health_sync.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Планы по здоровью и результаты тестов (ГТО-подобные). Всё создаётся
/// вручную: приложение не назначает план и не ставит оценок.
class HealthPlansScreen extends StatefulWidget {
  const HealthPlansScreen({super.key});

  @override
  State<HealthPlansScreen> createState() => _HealthPlansScreenState();
}

class _HealthPlansScreenState extends State<HealthPlansScreen> {
  late HealthPlanRepository _repo;
  List<HealthPlan> _plans = const [];
  List<TestResult> _tests = const [];

  @override
  void initState() {
    super.initState();
    _repo = HealthPlanRepository(context.read<AppDataStore>().db);
    _reload();
  }

  /// Отзыв 21: ручная правка планов/тестов сразу уходит в личную базу — в
  /// свою таблицу; нет сети — встанет в очередь health_sync_pending.
  void _push(SyncTable t) {
    unawaited(PersonalHealthSync(context.read<AppDataStore>().db)
        .pushNowOrQueue(tables: [t]));
  }

  void _reload() => setState(() {
        _plans = _repo.plans();
        _tests = _repo.tests();
      });

  String _df(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  Future<void> _addPlan() async {
    final plan = await showDialog<HealthPlan>(
      context: context,
      builder: (_) => const _PlanDialog(),
    );
    if (plan == null) return;
    _repo.savePlan(plan);
    _push(PersonalHealthSync.plans);
    _reload();
  }

  Future<void> _addTest() async {
    final test = await showDialog<TestResult>(
      context: context,
      builder: (_) => const _TestDialog(),
    );
    if (test == null) return;
    _repo.saveTest(test);
    _push(PersonalHealthSync.tests);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(tr('Планы и тесты')), actions: [
        // Отзыв 20: таймер/секундомер для упражнений «на время» (запекание).
        IconButton(
          tooltip: tr('Таймер / секундомер'),
          icon: const Icon(Icons.timer_outlined),
          onPressed: () => showDialog<void>(
              context: context, builder: (_) => const _TimerDialog()),
        ),
      ]),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + GlassHeader.height + 12,
              16,
              32),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(tr('Планы'),
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                TextButton.icon(
                  onPressed: _addPlan,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('План')),
                ),
              ],
            ),
            if (_plans.isEmpty)
              Text(tr('Планов пока нет. Создайте свой — набор, похудение или поддержание.'),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant)),
            for (final p in _plans)
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  leading: Icon(
                      p.done ? Icons.check_circle : Icons.flag_outlined,
                      color: p.done ? cs.primary : null),
                  title: Text(p.kindTitle),
                  subtitle: Text([
                    '${_df(p.start)}'
                        '${p.end == null ? '' : ' — ${_df(p.end!)}'}',
                    if (p.target.isNotEmpty) p.target,
                  ].join(' · ')),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: tr('Отметить выполненным'),
                      icon: Icon(p.done
                          ? Icons.undo
                          : Icons.check),
                      onPressed: () {
                        _repo.savePlan(HealthPlan(
                          id: p.id,
                          kind: p.kind,
                          start: p.start,
                          end: p.end,
                          target: p.target,
                          done: !p.done,
                          createdAt: p.createdAt,
                        ));
                        _push(PersonalHealthSync.plans);
                        _reload();
                      },
                    ),
                    IconButton(
                      tooltip: tr('Удалить'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () {
                        _repo.deletePlan(p.id);
                        _push(PersonalHealthSync.plans);
                        _reload();
                      },
                    ),
                  ]),
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(tr('Тесты'),
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                TextButton.icon(
                  onPressed: _addTest,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('Результат')),
                ),
              ],
            ),
            if (_tests.isEmpty)
              Text(tr('Планка, подтягивания, приседания — запишите максимум.'),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant)),
            for (final t in _tests)
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  title: Text('${t.kind}: ${t.value.toStringAsFixed(1)} ${t.unit}'),
                  subtitle: Text([
                    _df(t.occurredAt),
                    if (t.note.isNotEmpty) t.note,
                  ].join(' · ')),
                  trailing: IconButton(
                    tooltip: tr('Удалить'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () {
                      _repo.deleteTest(t.id);
                      _reload();
                    },
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                tr('Приложение не назначает тренировки и не оценивает здоровье.'),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlanDialog extends StatefulWidget {
  const _PlanDialog();

  @override
  State<_PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends State<_PlanDialog> {
  String _kind = 'gain';
  final _target = TextEditingController();
  DateTime _start = DateTime.now();
  DateTime? _end;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Новый план')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _kind,
            decoration: InputDecoration(labelText: tr('Вид')),
            items: [
              for (final e in HealthPlan.kinds.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _kind = v ?? _kind),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _target,
            decoration: InputDecoration(
                labelText: tr('Цель (например, 75 кг к марту)')),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _start,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                  );
                  if (d != null) setState(() => _start = d);
                },
                child: Text(tr('Начало: {d}', {
                  'd': '${_start.day.toString().padLeft(2, '0')}.'
                      '${_start.month.toString().padLeft(2, '0')}'
                })),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _end ?? DateTime.now(),
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                  );
                  if (d != null) setState(() => _end = d);
                },
                child: Text(_end == null
                    ? tr('Без срока')
                    : tr('До: {d}', {
                        'd': '${_end!.day.toString().padLeft(2, '0')}.'
                            '${_end!.month.toString().padLeft(2, '0')}'
                      })),
              ),
            ),
          ]),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Отмена'))),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            HealthPlan(
              id: 'hp_${DateTime.now().millisecondsSinceEpoch}',
              kind: _kind,
              start: _start,
              end: _end,
              target: _target.text.trim(),
              createdAt: DateTime.now(),
            ),
          ),
          child: Text(tr('Создать')),
        ),
      ],
    );
  }
}

class _TestDialog extends StatefulWidget {
  const _TestDialog();

  @override
  State<_TestDialog> createState() => _TestDialogState();
}

class _TestDialogState extends State<_TestDialog> {
  String _kind = TestResult.kinds.first;
  final _value = TextEditingController();
  String _unit = 'раз';
  final _note = TextEditingController();

  @override
  void dispose() {
    _value.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Результат теста')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _kind,
            decoration: InputDecoration(labelText: tr('Тест')),
            items: [
              for (final k in TestResult.kinds)
                DropdownMenuItem(value: k, child: Text(k)),
            ],
            onChanged: (v) => setState(() => _kind = v ?? _kind),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _value,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: tr('Значение')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _unit,
                decoration: InputDecoration(labelText: tr('Ед.')),
                items: [
                  for (final u in ['раз', 'с', 'кг', 'см'])
                    DropdownMenuItem(value: u, child: Text(u)),
                ],
                onChanged: (v) => setState(() => _unit = v ?? _unit),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            decoration: InputDecoration(labelText: tr('Заметка (необязательно)')),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Отмена'))),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            TestResult(
              id: 'tr_${DateTime.now().millisecondsSinceEpoch}',
              kind: _kind,
              value: double.tryParse(_value.text.trim().replaceAll(',', '.')) ??
                  0,
              unit: _unit,
              occurredAt: DateTime.now(),
              note: _note.text.trim(),
            ),
          ),
          child: Text(tr('Сохранить')),
        ),
      ],
    );
  }
}

/// Таймер и секундомер для упражнений «на время» (отзыв 20): обратный
/// отсчёт по введённым минутам или секундомер вперёд, вибрация по окончании.
class _TimerDialog extends StatefulWidget {
  const _TimerDialog();

  @override
  State<_TimerDialog> createState() => _TimerDialogState();
}

class _TimerDialogState extends State<_TimerDialog> {
  Timer? _tick;
  bool _running = false;
  bool _countdown = false;
  int _elapsed = 0;
  final _minutes = TextEditingController(text: '5');

  @override
  void dispose() {
    _tick?.cancel();
    _minutes.dispose();
    super.dispose();
  }

  int get _limit {
    final m = int.tryParse(_minutes.text.trim()) ?? 0;
    return (m * 60).clamp(0, 86400);
  }

  void _startStop() {
    if (_running) {
      _tick?.cancel();
      setState(() => _running = false);
      return;
    }
    if (_countdown && _limit <= 0) return;
    setState(() => _running = true);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _elapsed += 1;
        if (_countdown && _elapsed >= _limit) {
          _running = false;
          _tick?.cancel();
          HapticFeedback.vibrate();
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(tr('Время вышло')), duration: const Duration(seconds: 5)));
        }
      });
    });
  }

  void _reset() {
    _tick?.cancel();
    setState(() {
      _running = false;
      _elapsed = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final shown = _countdown ? (_limit - _elapsed).clamp(0, 86400) : _elapsed;
    final mm = (shown ~/ 60).toString().padLeft(2, '0');
    final ss = (shown % 60).toString().padLeft(2, '0');
    return AlertDialog(
      title: Text(tr('Таймер')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(tr('Секундомер'))),
            ButtonSegment(value: true, label: Text(tr('Обратный отсчёт'))),
          ],
          selected: {_countdown},
          showSelectedIcon: false,
          onSelectionChanged: _running
              ? null
              : (v) => setState(() {
                    _countdown = v.first;
                    _elapsed = 0;
                  }),
        ),
        const SizedBox(height: 12),
        if (_countdown)
          TextField(
            controller: _minutes,
            enabled: !_running,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('Минут')),
            onChanged: (_) => setState(() => _elapsed = 0),
          ),
        const SizedBox(height: 12),
        Text('$mm:$ss',
            style: const TextStyle(
                fontSize: 44,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()])),
      ]),
      actions: [
        TextButton(onPressed: _reset, child: Text(tr('Сброс'))),
        FilledButton(
          onPressed: (_countdown && _limit <= 0) ? null : _startStop,
          child: Text(_running ? tr('Пауза') : tr('Старт')),
        ),
      ],
    );
  }
}