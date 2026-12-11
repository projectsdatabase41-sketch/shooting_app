import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../models/series_spec.dart';
import '../models/target_face.dart';
import '../logic/stance_plan.dart';
import '../state/app_data_store.dart';
import '../widgets/glass_pill.dart';
import '../i18n/i18n.dart';

/// Создание упражнения со свободной структурой серий.
///
/// Прежний диалог умел ровно одно упражнение: «столько-то выстрелов, по
/// столько-то в серии». Реальное задание так не описывается — бывает
/// «пристрелка 15 минут, потом 10 лёжа, потом 10 стоя», где у каждой
/// части своя длина, своя граница (выстрелы или время) и свой ответ на
/// вопрос, идёт ли она в зачёт.
///
/// Это отдельный экран, а не диалог: серий может быть шесть, у каждой
/// три поля, и в диалоге такое не помещается.
class ExerciseEditorScreen extends StatefulWidget {
  const ExerciseEditorScreen({super.key});

  @override
  State<ExerciseEditorScreen> createState() => _ExerciseEditorScreenState();
}

class _ExerciseEditorScreenState extends State<ExerciseEditorScreen> {
  final _name = TextEditingController();
  String _faceCode = TargetFace.rifle10m.code;

  /// Простой режим — одинаковые серии, как было раньше. Он закрывает
  /// девять случаев из десяти, и заставлять расписывать шесть
  /// одинаковых серий руками было бы издевательством.
  bool _simple = true;
  final _totalShots = TextEditingController(text: '60');
  final _seriesSize = TextEditingController(text: '10');
  /// Зачётных серий (отзыв 13: непонятно, зачем «всего выстрелов»).
  /// Итог считается как серии × выстрелов в серии, а пристрелка — отдельно.
  final _seriesCount = TextEditingController(text: '6');

  /// Режим пристрелки для первой серии. Применяется только в простом
  /// режиме и если первая серия — пристрелка (counts == false).
  SightingMode _sightingMode = SightingMode.byTime;

  /// Сколько длится пристрелка и сколько в ней выстрелов. Раньше здесь
  /// были зашитые 15 минут и «столько же, сколько в серии» — выбрать
  /// своё было нельзя (отзыв 20.11: «может я хочу 5 минут поставить»).
  final _sightingMinutes = TextEditingController(text: '15');
  final _sightingShots = TextEditingController(text: '10');

  final List<SeriesSpec> _series = [
    SeriesSpec(name: tr('Пристрелка'), timeLimit: const Duration(minutes: 15), counts: false, sightingMode: SightingMode.byTime),
    SeriesSpec(name: tr('Лёжа'), shotCount: 10),
  ];

  @override
  void dispose() {
    _name.dispose();
    _totalShots.dispose();
    _seriesCount.dispose();
    _seriesSize.dispose();
    _sightingMinutes.dispose();
    _sightingShots.dispose();
    super.dispose();
  }

  int get _plannedShots {
    var total = 0;
    for (final s in _series) {
      total += s.shotCount ?? 0;
    }
    return total;
  }

  bool get _canSave {
    if (_name.text.trim().isEmpty) return false;
    if (_simple) return true;
    return _series.isNotEmpty;
  }

  void _save() {
    final store = context.read<AppDataStore>();
    final Exercise created;
    if (_simple) {
      // Строим серии вручную, чтобы учесть выбранный режим пристрелки.
      // Отзыв 13: считаем от зачётных серий, а не от «всего выстрелов».
      final seriesSize = int.tryParse(_seriesSize.text) ?? 10;
      final seriesCount = int.tryParse(_seriesCount.text) ??
          ((int.tryParse(_totalShots.text) ?? 60) /
                  (seriesSize <= 0 ? 1 : seriesSize))
              .ceil();
      final totalShots = seriesSize > 0 && seriesCount > 0
          ? seriesCount * seriesSize
          : (int.tryParse(_totalShots.text) ?? 60);
      final specs = <SeriesSpec>[];
      if (_sightingMode != SightingMode.none) {
        // Значения из полей под выбором режима; при пустом/нулевом вводе
        // откатываемся к прежним умолчаниям (15 минут и выстрелов в серии).
        final minutes = int.tryParse(_sightingMinutes.text) ?? 15;
        final sightingShots = int.tryParse(_sightingShots.text) ?? seriesSize;
        final safeMinutes = minutes > 0 ? minutes : 15;
        final safeShots = sightingShots > 0 ? sightingShots : seriesSize;
        SeriesSpec sighting;
        switch (_sightingMode) {
          case SightingMode.byTime:
            sighting = SeriesSpec(
              name: tr('Пристрелка'),
              timeLimit: Duration(minutes: safeMinutes),
              counts: false,
              sightingMode: SightingMode.byTime,
            );
          case SightingMode.byShots:
            sighting = SeriesSpec(
              name: tr('Пристрелка'),
              shotCount: safeShots,
              counts: false,
              sightingMode: SightingMode.byShots,
            );
          case SightingMode.byReadiness:
            sighting = SeriesSpec(
              name: tr('Пристрелка'),
              counts: false,
              sightingMode: SightingMode.byReadiness,
            );
          default:
            sighting = SeriesSpec(
              name: tr('Пристрелка'),
              timeLimit: const Duration(minutes: 15),
              counts: false,
              sightingMode: SightingMode.byTime,
            );
        }
        specs.add(sighting);
      }
      for (var i = 0; i < seriesCount; i++) {
        specs.add(SeriesSpec(name: tr('Серия {n}', {'n': i + 1}), shotCount: seriesSize));
      }
      created = store.createExercise(
        name: _name.text.trim(),
        targetFaceCode: _faceCode,
        totalShots: totalShots,
        seriesSize: seriesSize,
        series: specs,
      );
    } else {
      // totalShots и seriesSize остаются заполненными и в гибком
      // режиме: на них опирается старый код (нумерация серий у
      // упражнений без описания, подписи в списках). Считаем их по
      // фактическому набору серий.
      final counted = _plannedShots;
      final firstWithCount = _series.firstWhere(
        (s) => s.shotCount != null,
        orElse: () => const SeriesSpec(name: '', shotCount: 10),
      );
      created = store.createExercise(
        name: _name.text.trim(),
        targetFaceCode: _faceCode,
        totalShots: counted > 0 ? counted : 60,
        seriesSize: firstWithCount.shotCount ?? 10,
        series: List.of(_series),
      );
    }
    store.syncNewExercise(created);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Новое упражнение'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
        actions: [
          GlassCircleButton(
            icon: Icon(Icons.check, color: _canSave ? cs.primary : cs.onSurfaceVariant.withValues(alpha: 0.4)),
            tooltip: tr('Создать'),
            onTap: _canSave ? _save : null,
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, topInset + GlassHeader.height + 8, 16, 32),
        children: [
          TextField(
            controller: _name,
            decoration: InputDecoration(labelText: tr('Название')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _faceCode,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr('Мишень')),
            items: [
              for (final f in TargetFace.selectable(keep: _faceCode))
                DropdownMenuItem(
                  value: f.code,
                  child: Text(f.name, overflow: TextOverflow.ellipsis, maxLines: 1),
                ),
            ],
            onChanged: (v) => setState(() => _faceCode = v ?? _faceCode),
          ),
          // Запрос владельца 26.11: при выборе мишени сразу видно, какая
          // изготовка (и в каком порядке, если их три).
          if (StancePlan.hintForFace(_faceCode).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(
                tr(StancePlan.hintForFace(_faceCode)),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ),
          const SizedBox(height: 20),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text(tr('Одинаковые серии'))),
              ButtonSegment(value: false, label: Text(tr('Своя структура'))),
            ],
            selected: {_simple},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _simple = v.first),
          ),
          const SizedBox(height: 16),
          if (_simple) ...[
            // Выбор режима пристрелки
            Text(
              tr('Пристрелка'),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            // Отзыв 13: каждая кнопка круглая со значком, при выборе
            // раздвигается в овал и показывает текст вместо значка.
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in const [
                (mode: SightingMode.none, icon: Icons.close, label: 'Нет'),
                (mode: SightingMode.byTime, icon: Icons.timer, label: 'По времени'),
                (mode: SightingMode.byShots, icon: Icons.numbers, label: 'По выстрелам'),
                (mode: SightingMode.byReadiness, icon: Icons.check_circle, label: 'По готовности'),
              ])
                _SightingButton(
                  icon: e.icon,
                  label: tr(e.label),
                  selected: _sightingMode == e.mode,
                  onTap: () => setState(() => _sightingMode = e.mode),
                ),
            ]),
            // Своя длительность/количество пристрелки — поля появляются
            // только у выбранного режима, чтобы не путать с полями серии.
            if (_sightingMode == SightingMode.byTime) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _sightingMinutes,
                decoration: InputDecoration(
                  labelText: tr('Пристрелка, минут'),
                  helperText: tr('Например, 5 — тогда пристрелка закроется через 5 минут'),
                ),
                keyboardType: TextInputType.number,
              ),
            ],
            if (_sightingMode == SightingMode.byShots) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _sightingShots,
                decoration: InputDecoration(
                  labelText: tr('Пристрелка, выстрелов'),
                  helperText: tr('Сколько выстрелов отводится на пристрелку'),
                ),
                keyboardType: TextInputType.number,
              ),
            ],
            const SizedBox(height: 12),
            // Отзывы 13: «зачётных серий» вместо «всего выстрелов», и оба поля
            // в одной строке — места хватает.
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _seriesCount,
                  decoration:
                      InputDecoration(labelText: tr('Зачётных серий')),
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _seriesSize,
                  decoration:
                      InputDecoration(labelText: tr('Выстрелов в серии')),
                  keyboardType: TextInputType.number,
                ),
              ),
            ]),
          ] else ...[
            Text(
              tr('Серии идут сверху вниз. Каждая заканчивается либо по числу выстрелов, либо по времени. Снятый зачёт означает, что серия записывается и видна на мишени, но в сумму и статистику не идёт.'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < _series.length; i++)
              _SeriesCard(
                index: i,
                spec: _series[i],
                onChanged: (s) => setState(() => _series[i] = s),
                onRemove: _series.length > 1
                    ? () => setState(() => _series.removeAt(i))
                    : null,
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => setState(() {
                _series.add(SeriesSpec(name: tr('Стоя'), shotCount: 10));
              }),
              icon: const Icon(Icons.add),
              label: Text(tr('Добавить серию')),
            ),
            const SizedBox(height: 12),
            Text(
              tr('Всего в зачёт: {p} из {plannedShots} выстрелов', {'p': _countingShots(), 'plannedShots': _plannedShots}),
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ],
      ),
    );
  }

  int _countingShots() {
    var total = 0;
    for (final s in _series) {
      if (s.counts) total += s.shotCount ?? 0;
    }
    return total;
  }
}

/// Одна серия в редакторе: название, граница, зачёт.
class _SeriesCard extends StatelessWidget {
  final int index;
  final SeriesSpec spec;
  final ValueChanged<SeriesSpec> onChanged;
  final VoidCallback? onRemove;

  const _SeriesCard({
    required this.index,
    required this.spec,
    required this.onChanged,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final byTime = spec.isTimed;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('${index + 1}', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    initialValue: spec.name,
                    decoration: InputDecoration(
                      labelText: tr('Название'),
                      isDense: true,
                    ),
                    onChanged: (v) => onChanged(spec.copyWith(name: v)),
                  ),
                ),
                if (onRemove != null)
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: tr('Убрать серию'),
                    onPressed: onRemove,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: spec.stance.isEmpty ? '' : spec.stance,
              decoration: InputDecoration(
                labelText: tr('Изготовка серии'),
                isDense: true,
                helperText: tr('Для малокалиберной винтовки: лёжа / с колена / стоя'),
              ),
              items: [
                DropdownMenuItem(value: '', child: Text(tr('Не задана'))),
                DropdownMenuItem(value: 'prone', child: Text(tr('Лёжа'))),
                DropdownMenuItem(value: 'kneeling', child: Text(tr('С колена'))),
                DropdownMenuItem(value: 'standing', child: Text(tr('Стоя'))),
              ],
              onChanged: (v) => onChanged(spec.copyWith(stance: v ?? '')),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: false, label: Text(tr('Выстрелы'))),
                      ButtonSegment(value: true, label: Text(tr('Время'))),
                    ],
                    selected: {byTime},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => onChanged(
                      v.first
                          ? spec.copyWith(
                              clearShotCount: true,
                              timeLimit: spec.timeLimit ?? const Duration(minutes: 15),
                            )
                          : spec.copyWith(
                              clearTimeLimit: true,
                              shotCount: spec.shotCount ?? 10,
                            ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextFormField(
              key: ValueKey('limit_${index}_$byTime'),
              initialValue: byTime
                  ? '${spec.timeLimit?.inMinutes ?? 15}'
                  : '${spec.shotCount ?? 10}',
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: byTime ? tr('Минут') : tr('Выстрелов'),
                isDense: true,
              ),
              onChanged: (v) {
                final n = int.tryParse(v);
                if (n == null || n <= 0) return;
                onChanged(byTime
                    ? spec.copyWith(timeLimit: Duration(minutes: n))
                    : spec.copyWith(shotCount: n));
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Идёт в зачёт')),
              value: spec.counts,
              onChanged: (v) => onChanged(spec.copyWith(counts: v)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Круглая кнопка пристрелки: не выбрана — только значок, выбрана — овал
/// с подписью (отзыв 13).
class _SightingButton extends StatelessWidget {
  const _SightingButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.symmetric(horizontal: selected ? 14 : 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? cs.primaryContainer : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: selected ? cs.primary : cs.outlineVariant),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon,
              size: 18,
              color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant),
          if (selected) ...[
            const SizedBox(width: 8),
            Text(label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: cs.onPrimaryContainer, fontWeight: FontWeight.w700)),
          ],
        ]),
      ),
    );
  }
}