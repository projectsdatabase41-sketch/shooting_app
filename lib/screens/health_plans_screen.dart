import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/health_plan.dart';
import '../services/health_plan_repository.dart';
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
    _reload();
  }

  Future<void> _addTest() async {
    final test = await showDialog<TestResult>(
      context: context,
      builder: (_) => const _TestDialog(),
    );
    if (test == null) return;
    _repo.saveTest(test);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(tr('Планы и тесты'))),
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
                        _reload();
                      },
                    ),
                    IconButton(
                      tooltip: tr('Удалить'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () {
                        _repo.deletePlan(p.id);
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
