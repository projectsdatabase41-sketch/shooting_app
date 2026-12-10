import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/exercise.dart';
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

void main() {
  test('по умолчанию упражнение НЕ учитывается в расчёте ботов', () async {
    final store = await _store();
    expect(store.exercises.single.calcForBots, false);
  });

  test('эмблема сохраняется в базе и переживает перезапуск', () async {
    final store = await _store();
    store.setExerciseCalcForBots('ex1', true);
    expect(store.exercises.single.calcForBots, true);
    final kept = AppDataStore(store.db)..loadAll();
    expect(kept.exercises.single.calcForBots, true);
  });

  test('снятие эмблемы меняет и список, и строку в базе', () async {
    final store = await _store();
    store.setExerciseCalcForBots('ex1', true);
    store.setExerciseCalcForBots('ex1', false);
    expect(store.exercises.single.calcForBots, false);
    final kept = AppDataStore(store.db)..loadAll();
    expect(kept.exercises.single.calcForBots, false);
  });

  test('json упражнения несёт эмблему (обмен и облако)', () {
    const ex = Exercise(
      id: 'ex1',
      name: 'ВП-4, стоя',
      targetFaceCode: 'rifle_10m',
      totalShots: 60,
      seriesSize: 10,
      calcForBots: true,
    );
    expect(ex.toJson()['calc_for_bots'], true);
    expect(Exercise.fromJson(ex.toJson()).calcForBots, true);
    expect(ex.copyWith(calcForBots: false).calcForBots, false);
  });
}
