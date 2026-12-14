
part of '../target_screen.dart';

class _ShotsListSection extends StatelessWidget {
  final TargetViewModel vm;
  const _ShotsListSection({required this.vm});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // Отзыв f8cda488: пристрелочные выстрелы тоже показываем в списке —
    // отдельной группой «Пристрелка» и без попадания в итог.
    final shots = vm.session.shots;
    if (shots.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 4),
        child: Text(
          tr('Зачётных выстрелов пока нет'),
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      );
    }

    // Раскладка считается по зачётным выстрелам: пристрелка не занимает
    // серию и не съедает лимит, лишние — только сверх суммы серий.
    final layout = layoutExercise(vm.exercise, shots);
    var totalTenths = 0.0;
    var totalWhole = 0;
    final blocks = <Widget>[];

    void addSeriesBlock(String title, List<dynamic> rows, {bool sighting = false}) {
      if (rows.isEmpty) return;
      var sum = 0.0;
      var whole = 0;
      for (final s in rows) {
        sum += (s.score as num).toDouble();
        whole += (s.score as num).toDouble().floor();
      }
      final centers =
          rows.where((s) => (s.score as num).toDouble() >= _centralScore).length;
      if (!sighting) {
        totalTenths += sum;
        totalWhole += whole;
      }
      // ТЗ Синего (1.2): воздух между сериями — 16 вместо 10, без линий.
      blocks.add(Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 2),
        child: Row(children: [
          Text(title,
              style: theme.textTheme.labelLarge
                  ?.copyWith(fontWeight: FontWeight.w700)),
        ]),
      ));
      for (var i = 0; i < rows.length; i++) {
        // Номер в списке — позиция, а не хранимый shot_number: у пристрелки
        // своя нумерация П1…Пn, у зачётных 1…N по зачётным выстрелам
        // (отзыв 05.12: «первый зачётный в лупе как 14-й»).
        final label = sighting
            ? 'P${i + 1}'
            : '${vm.session.countingShots.indexOf(rows[i]) + 1}';
        blocks.add(_row(context, rows[i],
            last: i == rows.length - 1, sighting: sighting, label: label));
      }
      blocks.add(Padding(
        padding: const EdgeInsets.only(left: 28, top: 1, bottom: 6),
        child: Text(
          '${sum.toStringAsFixed(1)} -$centers*',
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: sighting ? cs.onSurfaceVariant : cs.primary,
          ),
        ),
      ));
    }

    final showSighting = !((vm.currentSeriesSpec?.counts ?? true) ||
        vm.sightingManuallyCompleted);
    if (showSighting) addSeriesBlock(tr('Пристрелка'), layout.sighting, sighting: true);
    for (var i = 0; i < layout.series.length; i++) {
      addSeriesBlock(tr('Серия {n}', {'n': i + 1}), layout.series[i]);
    }
    if (layout.extra.isNotEmpty) {
      blocks.add(Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 2),
        child: Row(children: [
          Text(tr('Лишние выстрелы'),
              style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700, color: cs.error)),
        ]),
      ));
      for (final s in layout.extra) {
        blocks.add(_row(context, s, extra: true));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...blocks,
        // Итог — только когда появились все зачётные серии: иначе в конце
        // упражнения он «прыгал» (отзыв 02.12).
        if ((totalWhole > 0 || totalTenths > 0) && layout.allSeriesPresent)
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 10, 16, 0),
            child: Row(
              children: [
                Text(
                  tr('Итого'),
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                Text(
                  '${totalTenths.toStringAsFixed(1)} / $totalWhole',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Одна строка: номер, результат, стрелка направления от центра.
  Widget _row(BuildContext context, dynamic s,
      {bool last = false,
      bool sighting = false,
      bool extra = false,
      String? label}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final score = (s.score as num).toDouble();
    final x = (s.xMm as num).toDouble();
    final y = (s.yMm as num).toDouble();
    final center = x == 0 && y == 0;
    final idx = vm.session.shots.indexOf(s);
    final selected = idx >= 0 && idx == vm.selectedIndex;
    // Последний выстрел серии — крупнее на 50% и цветом темы (макет 30.11).
    final scoreStyle = last
        ? theme.textTheme.bodyMedium?.copyWith(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            color: cs.primary,
            fontFeatures: const [FontFeature.tabularFigures()],
          )
        : theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          );
    // Тап по строке выбирает выстрел — его потом можно править кнопкой
    // «Правка» (отзыв 30.11: «выбрал выстрел, который надо поправить»).
    return Material(
      color: selected ? cs.primary.withValues(alpha: 0.16) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: idx < 0 ? null : () => vm.selectIndex(idx),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: last ? 1 : 3, horizontal: 4),
          child: Row(
            children: [
              SizedBox(
                width: 26,
                child: Text(
                label ??
                    (sighting || extra
                        ? '${s.shotNumber}'
                        : '${vm.session.countingShots.indexOf(s) + 1}'),
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
              ),
              // Ширина под результат: крупный шрифт последнего выстрела
              // (21 sp) вместе с «10.8» не должен обрезаться (отзыв 14.12).
              SizedBox(
                width: last ? 64 : 58,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    score.toStringAsFixed(1),
                    maxLines: 1,
                    softWrap: false,
                    style: scoreStyle,
                  ),
                ),
              ),
              if (sighting || extra)
                SizedBox(
                  width: 14,
                  child: Text(sighting ? 'P' : 'E',
                      maxLines: 1,
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                ),
              const SizedBox(width: 2),
              if (center)
                Text('*', style: theme.textTheme.bodyMedium)
              else
                _arrow(context, x, y),
            ],
          ),
        ),
      ),
    );
  }

  /// Стрелка отклонения от центра: экранные оси (X вправо, Y вверх).
  ///
  /// Владелец жаловался (отзыв 23.11, №11), что при «0.0 / −0.1» стрелка
  /// рисовалась вниз-влево — то есть ось Y была перевёрнута. Здесь знак
  /// берётся ровно тот же, что печатают плитки: положительный Y — вверх.
  Widget _arrow(BuildContext context, double xMm, double yMm) {
    final r = math.sqrt(xMm * xMm + yMm * yMm);
    if (r < 0.15) return const SizedBox(width: 16);
    final angle = math.atan2(xMm, yMm); // 0 — вверх, положительный — вправо
    return Transform.rotate(
      angle: angle,
      child: Icon(Icons.arrow_upward_rounded, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
  }
}

