import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/models/shot.dart';
import 'package:shooting_app/models/training_session.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/state/app_data_store.dart';

TrainingSession _session(String id, DateTime at,
    {bool synced = true, SessionStatus status = SessionStatus.finished}) {
  return TrainingSession(
    id: id,
    exerciseId: 'ex',
    targetFaceCode: 'rifle_10m',
    status: status,
    startedAt: at,
    finishedAt: at.add(const Duration(minutes: 10)),
    syncedToCloud: synced,
    shots: [
      Shot(
        id: '$id-shot',
        shotNumber: 1,
        seriesNo: 1,
        xMm: 0,
        yMm: 0,
        score: 10,
        time: at,
      ),
    ],
  );
}

void main() {
  test('лимит хранения удаляет только старые синхронизированные тренировки',
      () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = AppDataStore(db)..loadAll();
    final now = DateTime(2026, 12, 3, 10);
    store.upsertSession(_session('old', now.subtract(const Duration(days: 3))));
    store.upsertSession(_session('new', now));
    store.upsertSession(_session('local', now.subtract(const Duration(days: 2)),
        synced: false));
    store.setStorageKeepCount(1);
    final removed = store.enforceStorageLimit();
    expect(removed, 1);
    expect(store.sessions.map((s) => s.id), containsAll(['new', 'local']));
    expect(store.sessions.map((s) => s.id), isNot(contains('old')));
    db.close();
  });
}
