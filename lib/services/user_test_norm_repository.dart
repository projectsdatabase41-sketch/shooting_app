import 'dart:math' as math;

import '../models/user_test_norm.dart';
import 'local_db_service.dart';

/// Свои нормативы пользователя (таблица `user_test_norms`).
/// Таблица создаётся лениво — на уже существующих базах тоже.
class UserTestNormRepository {
  final LocalDbService db;
  UserTestNormRepository(this.db);

  void _ensure() {
    db.db.execute('CREATE TABLE IF NOT EXISTS user_test_norms ('
        'id TEXT PRIMARY KEY, kind TEXT NOT NULL, label TEXT NOT NULL DEFAULT \'\', '
        'value REAL NOT NULL, unit TEXT NOT NULL DEFAULT \'\', gender TEXT NOT NULL DEFAULT \'\', '
        'age_from INTEGER, age_to INTEGER, note TEXT NOT NULL DEFAULT \'\', updated_at TEXT)');
  }

  List<UserTestNorm> list() {
    _ensure();
    final rows = db.db.select('SELECT * FROM user_test_norms');
    return [
      for (final r in rows)
        UserTestNorm.fromMap(Map<String, Object?>.from(r as Map)),
    ];
  }

  Map<String, UserTestNorm> byKind() => {for (final n in list()) n.kind: n};

  /// Одна своя норма на вид теста (upsert по kind).
  void upsert(UserTestNorm n) {
    _ensure();
    db.db.execute(
      'INSERT OR REPLACE INTO user_test_norms '
      '(id, kind, label, value, unit, gender, age_from, age_to, note, updated_at) '
      'VALUES (?,?,?,?,?,?,?,?,?,?)',
      [
        n.id,
        n.kind,
        n.label,
        n.value,
        n.unit,
        n.gender,
        n.ageFrom,
        n.ageTo,
        n.note,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }

  void delete(String kind) {
    _ensure();
    db.db.execute('DELETE FROM user_test_norms WHERE kind = ?', [kind]);
  }

  static String newId() => 'utn_${DateTime.now().microsecondsSinceEpoch}_${math.Random().nextInt(1 << 20)}';
}
