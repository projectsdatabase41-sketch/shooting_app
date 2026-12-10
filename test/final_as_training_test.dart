import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/finals/logic/final_as_training.dart';
import 'package:shooting_app/models/exercise.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/state/app_data_store.dart';

Map<String, dynamic> _record({String face = 'rifle_10m'}) => {
      'face': face,
      'format': 'air_rifle_10m',
      'finishedAt': '2026-12-10T06:00:00Z',
      'standings': [
        {'id': 'me', 'name': 'Я', 'place': 1, 'total': 126.0, 'user': true},
      ],
      'shots': [
        for (var i = 0; i < 12; i++)
          {'who': 'me', 'i': i, 'x': 2.0 + i, 'y': -1.0, 's': 10.5, 't': 0},
        {'who': 'me', 'i': 12, 'x': 0.0, 'y': 0.0, 's': 10.9, 't': 0, 'so': true},
      ],
    };

Future<AppDataStore> _store({bool withExercise = true}) async {
  final db = LocalDbService();
  await db.open(overridePath: ':memory:');
  final store = AppDataStore(db);
  if (withExercise) {
    store.exercises = [
      const Exercise(
        id: 'ex1',
        name: 'ВП-4, стоя',
        targetFaceCode: 'rifle_10m',
        totalShots: 60,
        seriesSize: 10,
      ),
    ];
  }
  return store;
}

void main() {
  test('финал становится тренировкой: свои выстрелы, пристрелка отброшена', () async {
    final store = await _store();
    final err = FinalAsTraining.makeCountable(store, finalId: 'f1', record: _record());
    expect(err, isNull);
    final s = store.sessions.single;
    expect(s.id, 'final-calc-f1');
    expect(s.exerciseId, 'ex1');
    expect(s.targetFaceCode, 'rifle_10m');
    expect(s.shots.length, 12, reason: 'пристрелочный выстрел (so) не в зачёт');
    expect(s.countingShots.length, 12);
    expect(s.extra?[FinalAsTraining.finalIdKey], 'f1');
    expect(s.extra?[FinalAsTraining.sourceKey], FinalAsTraining.sourceFinal);
  });

  test('изготовка, дистанция и калибр берутся из упражнения и мишени', () async {
    final store = await _store();
    FinalAsTraining.makeCountable(store, finalId: 'f1', record: _record());
    final s = store.sessions.single;
    final ex = store.exerciseFor(s);
    expect(ex?.name, contains('стоя'));
    expect(ex?.targetFaceCode, s.targetFaceCode);
  });

  test('второй раз тот же финал не дублируется', () async {
    final store = await _store();
    FinalAsTraining.makeCountable(store, finalId: 'f1', record: _record());
    final err = FinalAsTraining.makeCountable(store, finalId: 'f1', record: _record());
    expect(err, contains('уже в расчёте'));
    expect(store.sessions.length, 1);
  });

  test('без упражнения на этой мишени — отказ с объяснением', () async {
    final store = await _store(withExercise: false);
    final err = FinalAsTraining.makeCountable(store, finalId: 'f1', record: _record());
    expect(err, contains('изготовка, дистанция и калибр'));
    expect(store.sessions, isEmpty);
  });

  test('без своих выстрелов — отказ', () async {
    final store = await _store();
    final rec = _record();
    for (final s in (rec['shots'] as List).cast<Map<String, dynamic>>()) {
      s['who'] = 'other';
    }
    final err = FinalAsTraining.makeCountable(store, finalId: 'f1', record: rec);
    expect(err, contains('нет ваших выстрелов'));
  });
}
