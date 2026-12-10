import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/finals/logic/final_comparison.dart';
import 'package:shooting_app/features/finals/logic/plausibility.dart';
import 'package:shooting_app/models/exercise.dart';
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

TrainingSession _session(
  String id,
  String face,
  List<double> scores, {
  Set<int> practice = const {},
  String exerciseId = 'ex-a',
}) =>
    TrainingSession(
      id: id,
      exerciseId: exerciseId,
      targetFaceCode: face,
      status: SessionStatus.finished,
      finishedAt: DateTime(2026, 12, 9, 10),
      shots: [
        for (var i = 0; i < scores.length; i++)
          _shot(i, scores[i], counts: !practice.contains(i))
      ],
    );

/// Упражнение с эмблемой «учитывать в расчёте ботов» или без неё.
Exercise _ex(String id, {bool calc = true}) => Exercise(
      id: id,
      name: 'ВП-4, стоя',
      targetFaceCode: 'rifle_10m',
      totalShots: 60,
      seriesSize: 10,
      calcForBots: calc,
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
      exercises: [_ex('ex-a')],
      face: 'rifle_10m',
      finalShots: [10.5, 10.4],
    );
    expect(cmp.sessionIds, ['a']);
    expect(cmp.trainingShots, 2, reason: 'пристрелка не считается');
  });

  test('мало тренировок — «не знаем», а не «подозрительно»', () {
    final cmp = FinalComparison.of([_session('a', 'rifle_10m', [9.0, 9.1])],
        exercises: [_ex('ex-a')],
        face: 'rifle_10m',
        finalShots: [10.6, 10.7]);
    expect(cmp.verdict, Plausibility.unknown);
    expect(cmp.enoughData, false);
    expect(cmp.suspicious, false);
  });

  test('явно выше тренировок — подозрительно, и это видно по флагу', () {
    final many = [for (var i = 0; i < 40; i++) 8.0 + (i % 3) * 0.1];
    final cmp = FinalComparison.of([_session('a', 'rifle_10m', many)],
        exercises: [_ex('ex-a')],
        face: 'rifle_10m',
        finalShots: [10.7, 10.8, 10.6, 10.7, 10.5, 10.8, 10.6, 10.7, 10.9, 10.6]);
    expect(cmp.suspicious, true);
  });

  test('из записи финала берутся свои выстрелы; пристрелка отбрасывается', () {
    expect(FinalComparison.myShots(_record()).length, 12);
    final cmp = FinalComparison.ofRecord(
        [_session('a', 'rifle_10m', [9.0, 9.1, 9.2])], _record(),
        exercises: [_ex('ex-a')]);
    expect(cmp.face, 'rifle_10m');
    expect(cmp.sessionIds, ['a']);
  });

  test('упражнение без эмблемы в сравнение не попадает', () {
    final cmp = FinalComparison.of(
      [
        _session('good', 'rifle_10m', [9.6, 9.4, 9.5], exerciseId: 'ex-a'),
        _session('one_leg', 'rifle_10m', [3.0, 2.5], exerciseId: 'ex-leg'),
      ],
      exercises: [_ex('ex-a'), _ex('ex-leg', calc: false)],
      face: 'rifle_10m',
      finalShots: [10.5, 10.4],
    );
    expect(cmp.sessionIds, ['good']);
    expect(cmp.trainingShots, 3, reason: '«на одной ноге» не считается');
  });

  test('без помеченных упражнений сравнение пустое и не обвиняет', () {
    final cmp = FinalComparison.of(
      [_session('one_leg', 'rifle_10m', [3.0, 2.5], exerciseId: 'ex-leg')],
      exercises: [_ex('ex-leg', calc: false)],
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
            exercises: [_ex('ex-a')],
            face: 'rifle_10m',
            finalShots: [10.1])
        .writeTo(rec);
    expect(rec['comparedSessionIds'], ['a']);
    expect(rec['plausibility'], Plausibility.unknown.name);
  });
}
