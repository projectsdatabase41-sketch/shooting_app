import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/logic/series_layout.dart';
import 'package:shooting_app/models/series_spec.dart';
import 'package:shooting_app/models/shot.dart';

Shot _shot(int n, {bool counts = true, double score = 10}) => Shot(
      id: 's$n',
      shotNumber: n,
      seriesNo: 1,
      xMm: 0,
      yMm: 0,
      score: score,
      counts: counts,
      time: DateTime.utc(2026, 1, 1).add(Duration(seconds: n)),
    );

void main() {
  test('пристрелка не занимает серию и не съедает лимит', () {
    final shots = [
      for (var i = 1; i <= 5; i++) _shot(i, counts: false),
      for (var i = 6; i <= 25; i++) _shot(i),
    ];
    final layout = layoutSeries(
      const [
        SeriesSpec(name: 'Пристрелка', shotCount: 5, counts: false),
        SeriesSpec(name: 'Серия 1', shotCount: 10),
        SeriesSpec(name: 'Серия 2', shotCount: 10),
      ],
      shots,
    );
    expect(layout.sighting, hasLength(5));
    expect(layout.series, hasLength(2));
    expect(layout.series.every((s) => s.length == 10), isTrue);
    expect(layout.extra, isEmpty);
  });

  test('61-й выстрел не попадает в шестую серию и в её сумму', () {
    final shots = [
      for (var i = 1; i <= 5; i++) _shot(i, counts: false),
      for (var i = 6; i <= 65; i++) _shot(i),
      _shot(66),
    ];
    final layout = layoutSeries(
      [
        const SeriesSpec(name: 'Пристрелка', shotCount: 5, counts: false),
        for (var i = 1; i <= 6; i++)
          const SeriesSpec(name: 'Серия', shotCount: 10),
      ],
      shots,
      seriesSize: 10,
      totalShots: 60,
    );
    expect(layout.series, hasLength(6));
    expect(layout.series.every((s) => s.length == 10), isTrue);
    expect(layout.extra, hasLength(1));
    final sum = layout.series[5].fold<double>(0, (a, s) => a + s.score);
    expect(sum, 100.0);
  });

  test('лишние — только сверх суммы зачётных серий', () {
    final shots = [
      for (var i = 1; i <= 6; i++) _shot(i, counts: false),
      for (var i = 7; i <= 24; i++) _shot(i),
    ];
    final layout = layoutSeries(
      const [SeriesSpec(name: 'Пристрелка', shotCount: 6, counts: false), SeriesSpec(name: 'Серия 1', shotCount: 10)],
      shots,
      seriesSize: 10,
      totalShots: 20,
    );
    expect(layout.series.single, hasLength(10));
    expect(layout.extra, hasLength(8));
  });
}
