
part of '../target_screen.dart';

class _ShotWheelBar extends StatelessWidget {
  const _ShotWheelBar();

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TargetViewModel>();
    final total = vm.session.shots.length;

    final Widget wheel;
    if (vm.isEditing) {
      // Колесо двигает пробоину по её лучу в обе стороны: вправо-влево
      // от центра, на одну десятую долю за щелчок, через границы колец.
      // Ограничение «только внутри своего габарита» убрано — из-за него
      // выстрел на 9.0 крутился лишь в сторону 9.9.
      wheel = ShotWheel(
        value: vm.draftInwardSteps,
        minValue: 0,
        maxValue: vm.maxDraftSteps,
        enabled: vm.maxDraftSteps > 0,
        onChanged: vm.setDraftInwardSteps,
        height: 25, // ниже ещё на 40% (решение пользователя)
      );
    } else {
      final index = vm.selectedIndex;
      wheel = ShotWheel(
        value: index < 0 ? 0 : index,
        minValue: 0,
        maxValue: total == 0 ? 0 : total - 1,
        enabled: total > 1,
        onChanged: vm.selectIndex,
        height: 25, // ниже ещё на 40% (решение пользователя)
      );
    }

    // Фон прозрачный: полоса под колесом сливается с фоном экрана.
    // Раньше здесь стоял bottomPanelBg из цветовой схемы мишени — на
    // светлой схеме под тёмным барабаном получалась белая плашка,
    // которая ни к чему не относилась.
    return Material(
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          // 90% ширины экрана (решение пользователя) — колесо тем
          // чувствительнее к жесту, чем оно шире, а по краям остаётся
          // поле, чтобы барабан не упирался в рамку окна.
          child: FractionallySizedBox(
            widthFactor: 0.9,
            child: wheel,
          ),
        ),
      ),
    );
  }
}

/// Полоса серий под мишенью в горизонтальном режиме тренировки (отзыв 26.11).

/// Правая колонка серий в горизонтали: сумма и число центральных «-N*»,
/// активная серия — цветом темы. Автопрокрутка к последней серии.

class _SeriesColumn extends StatefulWidget {
  final TargetViewModel vm;
  const _SeriesColumn({required this.vm});

  @override
  State<_SeriesColumn> createState() => _SeriesColumnState();
}

class _SeriesColumnState extends State<_SeriesColumn> {
  final _scroll = ScrollController();
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    _lastCount = widget.vm.session.shots.length;
  }

  @override
  void didUpdateWidget(_SeriesColumn old) {
    super.didUpdateWidget(old);
    final n = widget.vm.session.shots.length;
    if (n > _lastCount) {
      _lastCount = n;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final cs = Theme.of(context).colorScheme;
    final layout = layoutExercise(vm.exercise, vm.session.shots);
    final shots = layout.countingShots;
    if (shots.isEmpty) {
      // ТЗ Синего (1.1): вместо прочерка — подсказка, что здесь появится.
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            tr('Сводка по сериям будет здесь'),
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant.withValues(alpha: 0.6)),
          ),
        ),
      );
    }
    // Суммы строго по раскладке серий: «лишние» выстрелы в сумму не идут,
    // даже если у них counts == true (отзыв 04.12: последняя серия 180).
    final sums = <int, double>{};
    final centers = <int, int>{};
    for (var i = 0; i < layout.series.length; i++) {
      final s = layout.series[i];
      sums[i + 1] = s.fold<double>(0, (a, sh) => a + sh.score);
      centers[i + 1] = s.where((sh) => sh.score >= _centralScore).length;
    }
    final active = vm.currentSeriesNo;
    final keys = sums.keys.toList()..sort();
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      children: [
        for (final n in keys)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text(
              '${sums[n]!.toStringAsFixed(1)} -${centers[n] ?? 0}*',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: n == active ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
          ),
        // Свободная строка после последней серии (макет 30.11).
        const SizedBox(height: 24),
      ],
    );
  }
}

