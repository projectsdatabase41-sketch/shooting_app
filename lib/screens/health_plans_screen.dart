import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/health_plan.dart';
import '../models/self_report.dart';
import '../models/test_norms.dart';
import '../models/gto_norms.dart';
import '../models/user_test_norm.dart';
import '../services/user_test_norm_repository.dart';
import '../services/health_plan_repository.dart';
import '../services/self_report_repository.dart';
import '../services/personal_health_sync.dart';
import '../services/user_profile.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

String _planDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

/// Отзыв 25 (2): доля срока плана, прошедшая к моменту [now] (0..1).
/// Выполненный план — 100%, план без даты окончания прогресс по времени не
/// имеет (0). Просроченный — 100%.
double _planProgressValue(HealthPlan p, DateTime now) {
  if (p.done) return 1;
  final end = p.end;
  if (end == null) return 0;
  final total = end.difference(p.start).inMilliseconds;
  if (total <= 0) return now.isBefore(p.start) ? 0 : 1;
  final passed = now.difference(p.start).inMilliseconds;
  return (passed / total).clamp(0.0, 1.0);
}

String _planStatusText(HealthPlan p, DateTime now) {
  if (p.done) return tr('Выполнен');
  if (p.end != null && now.isAfter(p.end!)) return tr('Срок вышел');
  if (now.isBefore(p.start)) return tr('Запланирован');
  return tr('В работе');
}

String _planProgressCaption(HealthPlan p, DateTime now) {
  if (p.done) return tr('100%');
  if (p.end == null) return tr('без срока');
  return '${(_planProgressValue(p, now) * 100).round()}%';
}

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
  /// Отзыв: свои нормативы пользователя (приоритетнее ГТО/справочных).
  Map<String, UserTestNorm> _norms = const {};
  List<SelfReport> _reports = const [];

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
    _norms = UserTestNormRepository(_repo.db).byKind();
        _reports = SelfReportRepository(_repo.db).list();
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
    // Возраст и пол из профиля — для справочных нормативов тестов.
    final birthDate = UserProfile.birthDateOf(_repo.db);
    final birthYear = UserProfile.birthYearOf(_repo.db);
    final now = DateTime.now();
    int? age;
    if (birthDate != null) {
      age = now.year - birthDate.year;
      if (now.month < birthDate.month ||
          (now.month == birthDate.month && now.day < birthDate.day)) {
        age--;
      }
    } else if (birthYear != null) {
      age = now.year - birthYear;
    }
    final gender = UserProfile.genderOf(_repo.db);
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
                  onTap: () => showDialog<void>(
                      context: context,
                      builder: (_) => _PlanProgressDialog(plan: p)),
                  leading: Icon(
                      p.done ? Icons.check_circle : Icons.flag_outlined,
                      color: p.done ? cs.primary : null),
                  title: Text(p.kindTitle),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text([
                        '${_df(p.start)}'
                            '${p.end == null ? '' : ' — ${_df(p.end!)}'}',
                        if (p.target.isNotEmpty) p.target,
                      ].join(' · ')),
                      const SizedBox(height: 6),
                      Row(children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: _planProgressValue(p, DateTime.now()),
                              minHeight: 5,
                              backgroundColor:
                                  cs.surfaceContainerHighest,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(_planProgressCaption(p, DateTime.now()),
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant)),
                      ]),
                    ],
                  ),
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
            _PlanVsWellbeingCard(
              plans: _plans,
              reports: _reports,
              theme: theme,
              cs: cs,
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
            if (_tests.isNotEmpty) ...[
              _TestProgressCard(
                  tests: _tests, theme: theme, cs: cs, age: age, gender: gender,
                  norms: _norms, onEditNorm: _editTestNorm),
              const SizedBox(height: 12),
            ],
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
  Future<void> _editTestNorm(String kind, String unit) async {
    final repo = UserTestNormRepository(_repo.db);
    final cur = repo.byKind()[kind];
    final val = TextEditingController(
        text: cur == null ? '' : (cur.value == cur.value.roundToDouble() ? '${cur.value.toStringAsFixed(0)}' : '${cur.value}'));
    final unitCtl = TextEditingController(
        text: (cur != null && cur.unit.isNotEmpty) ? cur.unit : unit);
    final note = TextEditingController(text: cur?.note ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Своя норма · {k}', {'k': kind})),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: val, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Значение нормы'))),
          TextField(controller: unitCtl, decoration: InputDecoration(labelText: tr('Единица'))),
          TextField(controller: note, decoration: InputDecoration(labelText: tr('Заметка'))),
        ]),
        actions: [
          if (cur != null)
            TextButton(
                onPressed: () { repo.delete(kind); Navigator.pop(ctx, false); },
                child: Text(tr('Удалить свою норму'))),
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Сохранить'))),
        ],
      ),
    );
    if (ok == true) {
      final v = double.tryParse(val.text.trim().replaceAll(',', '.'));
      if (v != null) {
        repo.upsert(UserTestNorm(
            id: cur?.id ?? UserTestNormRepository.newId(),
            kind: kind, value: v, unit: unitCtl.text.trim(), note: note.text.trim()));
      }
    }
    if (mounted) setState(() { _norms = repo.byKind(); });
  }

}

/// Отзыв 25 (2): окно статистики и графика по плану (открывается по нажатию
/// на карточку плана).
class _PlanProgressDialog extends StatelessWidget {
  final HealthPlan plan;
  const _PlanProgressDialog({required this.plan});

  Widget _row(ThemeData theme, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 112,
            child: Text(label,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodySmall)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final now = DateTime.now();
    final end = plan.end;
    final progress = _planProgressValue(plan, now);
    final totalDays = end == null
        ? null
        : end.difference(plan.start).inDays + 1;
    final elapsedDays = now.difference(plan.start).inDays;
    final leftDays = end?.difference(now).inDays;
    return AlertDialog(
      title: Text(plan.kindTitle),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (plan.target.isNotEmpty) ...[
                Text(plan.target, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 8),
              ],
              _row(theme, tr('Начало'), _planDate(plan.start)),
              _row(theme, tr('Окончание'),
                  end == null ? tr('без срока') : _planDate(end)),
              if (totalDays != null)
                _row(theme, tr('Длительность'),
                    tr('{n} дн.', {'n': totalDays})),
              _row(
                  theme,
                  tr('Прошло'),
                  elapsedDays < 0
                      ? tr('ещё не начался')
                      : tr('{n} дн.', {'n': elapsedDays})),
              if (leftDays != null)
                _row(
                    theme,
                    tr('Осталось'),
                    leftDays < 0
                        ? tr('срок вышел')
                        : tr('{n} дн.', {'n': leftDays})),
              _row(theme, tr('Статус'), _planStatusText(plan, now)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: Text(tr('Прогресс'),
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                Text('${(progress * 100).round()}%',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  backgroundColor: cs.surfaceContainerHighest,
                ),
              ),
              const SizedBox(height: 12),
              if (end != null) ...[
                Text(tr('График: доля срока от начала до окончания'),
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 4),
                SizedBox(
                  height: 120,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _PlanProgressPainter(
                      progress: progress,
                      color: cs.primary,
                      grid: cs.outlineVariant,
                    ),
                  ),
                ),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Text(_planDate(plan.start),
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                  Text(_planDate(end),
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ] else
                Text(
                  tr('У плана нет даты окончания — прогресс по времени не считается.'),
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Закрыть')),
        ),
      ],
    );
  }
}

class _PlanProgressPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color grid;
  const _PlanProgressPainter(
      {required this.progress, required this.color, required this.grid});

  @override
  void paint(Canvas canvas, Size size) {
    final g = Paint()
      ..color = grid
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), g);
    }
    final start = Offset(0, size.height);
    final finish = Offset(size.width, 0);
    canvas.drawLine(
        start,
        finish,
        Paint()
          ..color = color.withValues(alpha: 0.35)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke);
    final t = progress.clamp(0.0, 1.0);
    final cur = Offset(size.width * t, size.height * (1 - t));
    canvas.drawLine(
        start,
        cur,
        Paint()
          ..color = color
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke);
    canvas.drawCircle(cur, 5, Paint()..color = color);
    canvas.drawCircle(cur, 2.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PlanProgressPainter old) =>
      old.progress != progress || old.color != color || old.grid != grid;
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

/// Отзыв 26 (3.1): мини-графики прогресса по каждому виду теста — точки и
/// ломаная по датам; разрыв линии, если между замерами больше 30 дней.
class _TestProgressCard extends StatelessWidget {
  final List<TestResult> tests;
  final ThemeData theme;
  final ColorScheme cs;
  final int? age; // лет, из профиля (birthDateOf/birthYearOf)
  final String gender; // 'm' | 'f' | '' (UserProfile.genderOf)
  final Map<String, UserTestNorm> norms;
  final void Function(String kind, String unit) onEditNorm;
  const _TestProgressCard(
      {required this.tests,
      required this.theme,
      required this.cs,
      required this.age,
      required this.gender,
      required this.norms,
      required this.onEditNorm});

  @override
  Widget build(BuildContext context) {
    final byKind = <String, List<TestResult>>{};
    for (final t in tests) {
      byKind.putIfAbsent(t.kind, () => []).add(t);
    }
    final sections = <Widget>[];
    for (final e in byKind.entries) {
      final list = [...e.value]
        ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
      final last = list.last;
      // Отзыв: приоритет — своя норма → ГТО/справочная по возрасту-полу.
      final own = norms[e.key];
      final gto = age == null ? null : gtoNormFor(kind: e.key, gender: gender, age: age!);
      final norm = age == null
          ? null
          : normFor(kind: e.key, gender: gender, age: age!);
      final normLabel = own != null
          ? 'своя · ${own.value.toStringAsFixed(1)} ${own.unit}'.trim()
          : (gto != null
              ? gtoNormText(gto)
              : (age == null ? null : normText(kind: e.key, gender: gender, age: age!)));
      // Линия нормы на графике — только если единицы совпадают (у женщин
      // «Подтягивания» — вис в секундах, а не разы). ГТО — серебро.
      final normValue = own != null && (own.unit.isEmpty || own.unit == last.unit)
          ? own.value
          : (gto != null && gto.unit == last.unit
              ? gto.silver.toDouble()
              : (norm != null && norm.unit == last.unit ? norm.referenceValue : null));
      sections.add(Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(children: [
          Expanded(
            child: Text([
              '${e.key} · ${last.value.toStringAsFixed(1)} ${last.unit}',
              if (normLabel != null) '· норма: $normLabel',
            ].join(' '),
                style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
          ),
          IconButton(
            tooltip: tr('Своя норма'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.tune, size: 18),
            onPressed: () => onEditNorm(e.key, last.unit),
          ),
        ]),
      ));
      if (list.length < 2) {
        sections.add(Text(
          tr('Мало данных ({n}) — нужно минимум 2 измерения',
              {'n': '${list.length}'}),
          style: theme.textTheme.labelSmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ));
      } else {
        sections.add(SizedBox(
          height: 110,
          width: double.infinity,
          child: CustomPaint(
            painter: _TestProgressPainter(
              points: list,
              color: cs.primary,
              grid: cs.outlineVariant,
              normValue: normValue,
              normColor: cs.tertiary.withValues(alpha: 0.6),
            ),
          ),
        ));
      }
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('Прогресс по тестам'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            ...sections,
            const SizedBox(height: 6),
            Text(tr('Нормы: своя → ГТО → справочная (не ГТО)'),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class _TestProgressPainter extends CustomPainter {
  /// Точки одного вида теста, отсортированные по occurredAt.
  final List<TestResult> points;
  final Color color;
  final Color grid;
  /// Справочная линия нормы (нижняя граница диапазона / уровень Novice).
  final double? normValue;
  final Color normColor;
  const _TestProgressPainter(
      {required this.points,
      required this.color,
      required this.grid,
      this.normValue,
      this.normColor = const Color(0x00000000)});

  /// Разрыв ломаных между замерами дальше этого интервала.
  static const int _maxGapDays = 30;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    const pad = 10.0;
    final first = points.first.occurredAt;
    final last = points.last.occurredAt;
    final spanMs =
        last.millisecondsSinceEpoch - first.millisecondsSinceEpoch;
    var minValue = points.first.value;
    var maxValue = points.first.value;
    for (final p in points) {
      if (p.value < minValue) minValue = p.value;
      if (p.value > maxValue) maxValue = p.value;
    }
    // Линия нормы должна попасть в окно графика.
    if (normValue != null) {
      if (normValue! < minValue) minValue = normValue!;
      if (normValue! > maxValue) maxValue = normValue!;
    }
    final valueSpan = maxValue - minValue;

    double xOf(DateTime d) {
      if (spanMs <= 0) return size.width / 2;
      final t = (d.millisecondsSinceEpoch - first.millisecondsSinceEpoch) /
          spanMs;
      return pad + t * (size.width - 2 * pad);
    }

    double yOf(double v) {
      if (valueSpan <= 0) return size.height / 2;
      final t = (v - minValue) / valueSpan;
      return size.height - pad - t * (size.height - 2 * pad);
    }

    final g = Paint()
      ..color = grid
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (var i = 0; i <= 2; i++) {
      final y = pad + (size.height - 2 * pad) * i / 2;
      canvas.drawLine(Offset(pad, y), Offset(size.width - pad, y), g);
    }
    if (normValue != null) {
      // Пунктирная горизонтальная линия нормы.
      final y = yOf(normValue!);
      final np = Paint()
        ..color = normColor
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke;
      const dash = 6.0, gap = 4.0;
      var x = pad;
      while (x < size.width - pad) {
        final xe = math.min(x + dash, size.width - pad);
        canvas.drawLine(Offset(x, y), Offset(xe, y), np);
        x = xe + gap;
      }
    }
    final line = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final dot = Paint()..color = color;

    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final cur = Offset(xOf(p.occurredAt), yOf(p.value));
      if (i > 0) {
        final prev = points[i - 1];
        final gapDays = p.occurredAt.difference(prev.occurredAt).inDays;
        if (gapDays <= _maxGapDays) {
          canvas.drawLine(
              Offset(xOf(prev.occurredAt), yOf(prev.value)), cur, line);
        }
      }
      canvas.drawCircle(cur, 4, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _TestProgressPainter old) =>
      old.points != points ||
      old.color != color ||
      old.grid != grid ||
      old.normValue != normValue ||
      old.normColor != normColor;
}

/// План Синего: «План vs самочувствие» (NSV) — средние шкалы самочувствия
/// за 14 дней до старта активного плана и в первые 14 дней плана. Справочно,
/// не диагноз.
class _PlanVsWellbeingCard extends StatelessWidget {
  final List<HealthPlan> plans;
  final List<SelfReport> reports;
  final ThemeData theme;
  final ColorScheme cs;
  const _PlanVsWellbeingCard(
      {required this.plans,
      required this.reports,
      required this.theme,
      required this.cs});

  static const _scales = <(String, String)>[
    ('energy', 'Энергия'),
    ('sleep', 'Сон'),
    ('mood', 'Настроение'),
    ('pain', 'Боль'),
  ];

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  static List<SelfReport> _inPeriod(
      List<SelfReport> reports, DateTime from, DateTime to) {
    final f = _day(from);
    final t = _day(to);
    return [
      for (final r in reports)
        if (!_day(r.date).isBefore(f) && !_day(r.date).isAfter(t)) r
    ];
  }

  /// Среднее по шкале; стресс и боль инвертированы (6 - x), выше — лучше.
  static double? _avg(List<SelfReport> list, String scale) {
    if (list.isEmpty) return null;
    var sum = 0.0;
    for (final r in list) {
      final v = r.values[scale] ?? 0;
      sum += SelfReport.invertedScales.contains(scale) ? 6 - v : v;
    }
    return sum / list.length;
  }

  @override
  Widget build(BuildContext context) {
    final active = plans.where((p) => !p.done).toList();
    if (active.isEmpty) return const SizedBox.shrink();
    final now = _day(DateTime.now());
    final sections = <Widget>[];
    for (final p in active) {
      final start = _day(p.start);
      final duringEnd = start.add(const Duration(days: 13));
      final duringTo = now.isBefore(duringEnd) ? now : duringEnd;
      final before = _inPeriod(
          reports, start.subtract(const Duration(days: 14)), start.subtract(const Duration(days: 1)));
      final during = duringTo.isBefore(start)
          ? const <SelfReport>[]
          : _inPeriod(reports, start, duringTo);
      sections.add(Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(p.kindTitle,
            style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
      ));
      if (during.isEmpty) {
        sections.add(Text(
          tr('Нет отчётов самочувствия за период плана'),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ));
        continue;
      }
      for (final s in _scales) {
        final duringAvg = _avg(during, s.$1)!;
        final beforeAvg = _avg(before, s.$1);
        final text = beforeAvg == null
            ? '${s.$2}: ${duringAvg.toStringAsFixed(1)}'
            : '${s.$2}: ${beforeAvg.toStringAsFixed(1)} → '
                '${duringAvg.toStringAsFixed(1)} '
                '(${duringAvg - beforeAvg >= 0 ? '+' : ''}${(duringAvg - beforeAvg).toStringAsFixed(1)})';
        sections.add(Text(text, style: theme.textTheme.bodySmall));
      }
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('План vs самочувствие'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            Text(
              tr('Средние до и во время плана; выше — лучше (стресс и боль '
                  'инвертированы). Справочно, не диагноз.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            ...sections,
          ],
        ),
      ),
    );
  }
}
