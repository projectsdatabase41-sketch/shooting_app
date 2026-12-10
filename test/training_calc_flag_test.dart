import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/shot.dart';
import 'package:shooting_app/models/training_session.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/state/app_data_store.dart';

Future<AppDataStore> _store() async {
  final db = LocalDbService();
  await db.open(overridePath: ':memory:');
  db.db.execute(
    "INSERT INTO exercises (id, code, name, target_face_code, total_shots, series_size, gender) "
    "VALUES ('ex1', 'ex1', 'ВП-4, стоя', 'rifle_10m', 60, 10, 'mixed')",
  );
  return AppDataStore(db)..loadAll();
}

TrainingSession _session(String id, {bool calc = false}) => TrainingSession(
      id: id,
      exerciseId: 'ex1',
      targetFaceCode: 'rifle_10m',
      status: SessionStatus.finished,
      finishedAt: DateTime(2026, 12, 10, 7),
      calcForBots: calc,
      shots: [
        Shot(
          id: '$id-1',
          shotNumber: 1,
          seriesNo: 1,
          xMm: 1,
          yMm: 1,
          score: 9.5,
          time: DateTime(2026, 12, 10, 7),
        ),
      ],
    );

void main() {
  test('по умолчанию тренировка НЕ считается расчётной', () async {
    final store = await _store();
    store.upsertSession(_session('s1'));
    expect(store.sessions.single.calcForBots, false);
    // И в базе то же самое, а не только в памяти.
    final kept = AppDataStore(store.db)..loadAll();
    expect(kept.sessions.single.calcForBots, false);
  });

  test('отметка «по правилам» сохраняется в базе и переживает перезапуск',
      () async {
    final store = await _store();
    store.upsertSession(_session('s1', calc: true));
    expect(store.sessions.single.calcForBots, true);
    final kept = AppDataStore(store.db)..loadAll();
    expect(kept.sessions.single.calcForBots, true);
  });

  test('снятие отметки меняет и список, и строку в базе', () async {
    final store = await _store();
    store.upsertSession(_session('s1', calc: true));
    store.setCalcForBots('s1', false);
    expect(store.sessions.single.calcForBots, false);
    final kept = AppDataStore(store.db)..loadAll();
    expect(kept.sessions.single.calcForBots, false);
  });

  test('json тренировки несёт отметку (для обмена и импорта)', () {
    final json = _session('s1', calc: true).toJson();
    expect(json['calc_for_bots'], true);
    expect(TrainingSession.fromJson(json).calcForBots, true);
  });
}
