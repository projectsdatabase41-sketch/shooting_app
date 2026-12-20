import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/logic/series_layout.dart';
import 'package:shooting_app/models/exercise.dart';
import 'package:shooting_app/models/series_spec.dart';
import 'package:shooting_app/models/shot.dart';

/// Отзыв 26: «подсчёт серий должен быть везде из кол-ва выстрелов серий и
/// самих серий — перепроверить».
///
/// Проверяем центральный помощник: серии считаются по описанию упражнения и
/// числу зачётных выстрелов, а не по сохранённому `seriesNo` (он мог
/// устареть после правки/удаления выстрела). Пристрелка и лишние выстрелы
/// сверх задания в счёт серий не идут.
Shot _shot(int no, {bool counts = true, int seriesNo = 1}) => Shot(
      id: 's$no',
      shotNumber: no,
      seriesNo: seriesNo,
      xMm: 0,
      yMm: 0,
      score: 9.0,
      time: DateTime(2026, 12, 20, 10, 0, no),
      counts: counts,
    );

void main() {
  const exercise = Exercise(
    id: 'e1',
    name: 'Тест',
    targetFaceCode: 'rifle_10m',
    totalShots: 5,
    seriesSize: 3,
    series: [
      SeriesSpec(name: 'Пристрелка', timeLimit: Duration(minutes: 15), counts: false),
      SeriesSpec(name: 'Серия 1', shotCount: 3),
      SeriesSpec(name: 'Серия 2', shotCount: 2),
    ],
  );

  test('серии — по описанию упражнения, пристрелка и лишние не в счёт', () {
    final shots = [
      _shot(1, counts: false, seriesNo: 1),
      _shot(2, counts: false, seriesNo: 1),
      // У зачётных сохранённый номер устарел: все будто бы из серии 1.
      _shot(3, seriesNo: 1),
      _shot(4, seriesNo: 1),
      _shot(5, seriesNo: 1),
      _shot(6, seriesNo: 1),
      _shot(7, seriesNo: 1),
      _shot(8, seriesNo: 1), // лишний сверх задания
    ];

    final groups = countingSeriesOf(exercise, shots);
    expect(groups.length, 2, reason: 'две зачётные серии, пристрелка не серия');
    expect(groups[0].map((s) => s.shotNumber), [3, 4, 5]);
    expect(groups[1].map((s) => s.shotNumber), [6, 7]);

    final canonical = shotsWithCountingSeries(exercise, shots);
    expect(canonical.map((s) => s.shotNumber), [3, 4, 5, 6, 7]);
    expect(canonical.map((s) => s.seriesNo), [1, 1, 1, 2, 2]);
    // Пристрелка и лишний выстрел в статистику не попадают.
    expect(canonical.any((s) => s.shotNumber == 1 || s.shotNumber == 2), isFalse);
    expect(canonical.any((s) => s.shotNumber == 8), isFalse);
  });

  test('неполная серия считается серией из фактического числа выстрелов', () {
    final shots = [
      _shot(1, counts: false),
      _shot(2, seriesNo: 1),
      _shot(3, seriesNo: 1),
      _shot(4, seriesNo: 1),
      _shot(5, seriesNo: 1),
    ];
    final groups = countingSeriesOf(exercise, shots);
    expect(groups.length, 2);
    expect(groups[0].length, 3);
    expect(groups[1].length, 1, reason: 'начатая вторая серия — один выстрел');
  });

  test('подписи зачётных серий не сдвигаются из-за пристрелки первой', () {
    // Пристрелка первой (counts:false): первая зачётная — «Серия 1», а не
    // «Пристрелка»; в списке не должно быть двух «Пристрелка».
    expect(exercise.countingSeriesLabel(0), 'Серия 1');
    expect(exercise.countingSeriesLabel(1), 'Серия 2');
    // Пристрелка в середине описания тоже не занимает номер зачётной серии.
    const withMiddle = Exercise(
      id: 'e2',
      name: 'Тест',
      targetFaceCode: 'rifle_10m',
      totalShots: 10,
      seriesSize: 5,
      series: [
        SeriesSpec(name: 'Серия A', shotCount: 5),
        SeriesSpec(name: 'Пристрелка', timeLimit: Duration(minutes: 15), counts: false),
        SeriesSpec(name: 'Серия B', shotCount: 5),
      ],
    );
    expect(withMiddle.countingSeriesLabel(0), 'Серия 1');
    expect(withMiddle.countingSeriesLabel(1), 'Серия 2');
    // Упражнение без описания серий — просто номер.
    const plain = Exercise(
      id: 'e3',
      name: 'Без описания',
      targetFaceCode: 'rifle_10m',
      totalShots: 10,
      seriesSize: 5,
    );
    expect(plain.countingSeriesLabel(0), 'Серия 1');
    expect(plain.countingSeriesLabel(2), 'Серия 3');
  });

  test('упражнение старого вида: серии из числа выстрелов и размера серии', () {
    const legacy = Exercise(
      id: 'e0',
      name: 'Старое',
      targetFaceCode: 'rifle_10m',
      totalShots: 5,
      seriesSize: 3,
    );
    final shots = [
      _shot(1, seriesNo: 7),
      _shot(2, seriesNo: 7),
      _shot(3, seriesNo: 7),
      _shot(4, seriesNo: 7),
      _shot(5, seriesNo: 7),
    ];
    final groups = countingSeriesOf(legacy, shots);
    expect(groups.map((g) => g.length), [3, 2]);
    final canonical = shotsWithCountingSeries(legacy, shots);
    expect(canonical.map((s) => s.seriesNo), [1, 1, 1, 2, 2]);
  });
}
