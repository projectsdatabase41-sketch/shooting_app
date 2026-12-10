import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/finals/logic/final_comparison.dart';
import 'package:shooting_app/features/finals/logic/plausibility.dart';
import 'package:shooting_app/models/shot.dart';
import 'package:shooting_app/models/training_session.dart';

Shot _shot(int i, double score, {bool counts = true}) => Shot(
      id: 'sh$i',
      shotNumber: i,
      seriesNo: 1,
      xMm: 0,
      yMm: 0,
      score: score,
      time: DateTime(2026, 12, 9, 10),
      counts: counts,
    );

TrainingSession _session(String id, String face, List<double> scores,
        {Set<int> practice = const {}, bool calc = true}) =>
    TrainingSession(
      id: id,
      exerciseId: 'ex-$id',
      targetFaceCode: face,
      status: SessionStatus.finished,
      calcForBots: calc,
      finishedAt: DateTime(2026, 12, 9, 10),
      shots: [
        for (var i = 0; i < scores.length; i++)
          _shot(i, scores[i], counts: !practice.contains(i))
      ],
    );

Map<String, dynamic> _record({double score = 10.6, int n = 12}) => {
      'face': 'rifle_10m',
      'format': 'air_rifle_10m',
      'standings': [
        {'id': 'me', 'name': 'Я', 'place': 1, 'total': score * n, 'user': true},
      ],
      'shots': [
        for (var i = 0; i < n; i++) {'who': 'me', 'i': i, 'x': 0.0, 'y': 0.0, 's': score, 't': 0},
        {'who': 'me', 'i': 99, 'x': 0.0, 'y': 0.0, 's': 10.9, 't': 0, 'so': true},
      ],
    };

void main() {
  test('в сравнение идут только тренировки той же мишени и зачётные выстрелы', () {
    final cmp = FinalComparison.of(
      [
        _session('a', 'rifle_10m', [9.0, 9.5, 9.2], practice: {0}),
        _session('b', 'pistol_10m', [8.0, 8.0]), // другая мишень
        _session('c', 'rifle_10m', []), // без выстрелов
      ],
      face: 'rifle_10m',
      finalShots: [10.5, 10.4],
    );
    expect(cmp.sessionIds, ['a']);
    expect(cmp.trainingShots, 2, reason: 'пристрелка не считается');
  });

  test('мало тренировок — «не знаем», а не «подозрительно»', () {
    final cmp = FinalComparison.of([_session('a', 'rifle_10m', [9.0, 9.1])],
        face: 'rifle_10m', finalShots: [10.6, 10.7]);
    expect(cmp.verdict, Plausibility.unknown);
    expect(cmp.enoughData, false);
    expect(cmp.suspicious, false);
  });

  test('явно выше тренировок — подозрительно, и это видно по флагу', () {
    final many = [for (var i = 0; i < 40; i++) 8.0 + (i % 3) * 0.1];
    final cmp = FinalComparison.of([_session('a', 'rifle_10m', many)],
        face: 'rifle_10m', finalShots: [10.7, 10.8, 10.6, 10.7, 10.5, 10.8, 10.6, 10.7, 10.9, 10.6]);
    expect(cmp.suspicious, true);
  });

  test('из записи финала берутся свои выстрелы; пристрелка отбрасывается', () {
    expect(FinalComparison.myShots(_record()).length, 12);
    final cmp = FinalComparison.ofRecord(
        [_session('a', 'rifle_10m', [9.0, 9.1, 9.2])], _record());
    expect(cmp.face, 'rifle_10m');
    expect(cmp.sessionIds, ['a']);
  });

  test('самодельный режим (не «по правилам») в сравнение не попадает', () {
    final cmp = FinalComparison.of(
      [
        _session('good', 'rifle_10m', [9.6, 9.4, 9.5]),
        _session('one_leg', 'rifle_10m', [3.0, 2.5], calc: false),
      ],
      face: 'rifle_10m',
      finalShots: [10.5, 10.4],
    );
    expect(cmp.sessionIds, ['good']);
    expect(cmp.trainingShots, 3, reason: 'выстрелы «на одной ноге» не считаются');
  });

  test('без расчётных тренировок сравнение пустое и не обвиняет', () {
    final cmp = FinalComparison.of(
      [_session('one_leg', 'rifle_10m', [3.0, 2.5], calc: false)],
      face: 'rifle_10m',
      finalShots: [10.5, 10.4],
    );
    expect(cmp.sessionIds, isEmpty);
    expect(cmp.trainingShots, 0);
    expect(cmp.suspicious, false);
    expect(cmp.verdict, Plausibility.unknown);
  });

  test('writeTo кладёт в запись список тренировок и вердикт', () {
    final rec = _record();
    FinalComparison.of([_session('a', 'rifle_10m', [9.0])],
            face: 'rifle_10m', finalShots: [10.1])
        .writeTo(rec);
    expect(rec['comparedSessionIds'], ['a']);
    expect(rec['plausibility'], Plausibility.unknown.name);
  });
}
