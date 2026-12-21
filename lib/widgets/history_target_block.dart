import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/target_view_model.dart';
import 'shot_wheel.dart';
import 'target_canvas.dart';

/// Мишень с колесом для истории тренировки — общая для спортсмена и тренера.
/// Раньше `_TargetBlock` был почти одинаково продублирован в двух экранах
/// (аудит DeepSeek). Квадрат 1:1, колесо листает уже записанные выстрелы.
class HistoryTargetBlock extends StatelessWidget {
  /// Сторона мишени (высота и ширина).
  final double height;

  /// Отступ колеса по вертикали: в разборе спортсмена 8, у тренера 4.
  final double padVertical;

  const HistoryTargetBlock({
    super.key,
    required this.height,
    this.padVertical = 8,
  });

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TargetViewModel>();
    final total = vm.session.shots.length;
    return Column(children: [
      SizedBox(
        height: height,
        child: Center(
          child: AspectRatio(
            aspectRatio: 1,
            child: const ClipRect(child: TargetCanvas(tapToSelect: true)),
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.symmetric(vertical: padVertical),
        // Отзыв 29: «колесо тоже уже сделать» — в истории под мишенью
        // полоса колеса уже (0.7 от ширины колонки вместо 0.9), чтобы
        // не занимать место у статистики справа.
        child: FractionallySizedBox(
          widthFactor: 0.7,
          child: ShotWheel(
            value: vm.selectedIndex < 0 ? 0 : vm.selectedIndex,
            minValue: 0,
            maxValue: total == 0 ? 0 : total - 1,
            enabled: total > 1,
            onChanged: vm.selectIndex,
            height: 26,
          ),
        ),
      ),
    ]);
  }
}
