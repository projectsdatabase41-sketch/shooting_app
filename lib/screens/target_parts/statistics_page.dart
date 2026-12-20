
part of '../target_screen.dart';

class _StatisticsPage extends StatefulWidget {
  final TrainingSession session;
  final TargetFace face;
  final String exerciseName;
  final Exercise exercise;

  const _StatisticsPage({
    required this.session,
    required this.face,
    required this.exerciseName,
    required this.exercise,
  });

  @override
  State<_StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<_StatisticsPage> {
  int? _seriesNo;

  @override
  Widget build(BuildContext context) {
    // Пристрелка в разбор не идёт — только зачётные выстрелы. Номера серий —
    // из раскладки «описание серий + число выстрелов» (отзыв 26), а не из
    // сохранённого seriesNo: он мог устареть после правки выстрелов.
    final all = shotsWithCountingSeries(widget.exercise, widget.session.shots);
    final seriesNos = all.map((s) => s.seriesNo).toSet().toList()..sort();
    final shots = _seriesNo == null
        ? all
        : all.where((s) => s.seriesNo == _seriesNo).toList();

    // Используем Column вместо ListView: прокрутка обеспечивает родительский
    // SingleChildScrollView, вложенный скролл убираем.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(widget.exerciseName,
              style: Theme.of(context).textTheme.titleMedium),
        ),
        const SizedBox(height: 12),
        if (seriesNos.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: DropdownButtonFormField<int>(
              initialValue: seriesNos.contains(_seriesNo) ? _seriesNo : null,
              decoration: InputDecoration(labelText: tr('Серия')),
              items: [
                DropdownMenuItem<int>(
                    value: null, child: Text(tr('Все серии'))),
                for (final n in seriesNos)
                  DropdownMenuItem(
                      value: n, child: Text(tr('Серия {n}', {'n': n}))),
              ],
              onChanged: (v) => setState(() => _seriesNo = v),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          child: AnalyticsPanel(
            shots: shots,
            face: widget.face,
            showSeries: _seriesNo == null,
            dynamics: shots.isEmpty
                ? null
                : [
                    AnalyticsDynamics(
                      title: _seriesNo == null
                          ? tr('Динамика выстрелов')
                          : tr('Динамика серии {seriesNo}',
                              {'seriesNo': _seriesNo}),
                      subtitle: '',
                      points: shots,
                      maxY: 10.9,
                    ),
                  ],
          ),
        ),
      ],
    );
  }
}

/// Кнопки действий на самой мишени во время активной правки.
///
/// Тот же `Raised3DButton`, что и у панели просмотра (Выстрел/Править/
/// Фото) — решение пользователя: обе панели живут на одном и том же
/// месте под мишенью и должны выглядеть одной системой, а не парой
/// разных стилей кнопок вперемешку.
