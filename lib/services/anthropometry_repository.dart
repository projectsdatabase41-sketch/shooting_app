import 'package:uuid/uuid.dart';

import '../models/anthropometry.dart';
import 'local_db_service.dart';

/// Хранилище антропометрических измерений (модули fitness и medical).
///
/// Локальная SQLite, без синхронизации: персональные параметры владельца.
/// Мягкое удаление через deleted_at, как в fitness_workouts.
class AnthropometryRepository {
  final LocalDbService db;
  const AnthropometryRepository(this.db);

  /// Все живые измерения, свежие сверху.
  List<AnthropometryEntry> list() {
    final rows = db.db.select(
      'SELECT * FROM anthropometry WHERE deleted_at IS NULL '
      'ORDER BY measured_at DESC',
    );
    return [
      for (final r in rows)
        AnthropometryEntry.fromMap(Map<String, Object?>.from(r))
    ];
  }

  /// Последнее измерение параметра с таким именем (или null).
  AnthropometryEntry? latest(String name) {
    final rows = db.db.select(
      'SELECT * FROM anthropometry WHERE name = ? AND deleted_at IS NULL '
      'ORDER BY measured_at DESC LIMIT 1',
      [name],
    );
    if (rows.isEmpty) return null;
    return AnthropometryEntry.fromMap(Map<String, Object?>.from(rows.first));
  }

  /// Группировка живых измерений по имени параметра.
  Map<String, List<AnthropometryEntry>> byName() {
    final grouped = <String, List<AnthropometryEntry>>{};
    for (final e in list()) {
      grouped.putIfAbsent(e.name, () => []).add(e);
    }
    return grouped;
  }

  void save(AnthropometryEntry entry) {
    db.db.execute(
      'INSERT INTO anthropometry '
      '(id, measured_at, name, value, unit, grp, note, source, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET measured_at = excluded.measured_at, '
      'name = excluded.name, value = excluded.value, unit = excluded.unit, '
      'grp = excluded.grp, note = excluded.note, source = excluded.source, '
      'updated_at = excluded.updated_at',
      [
        entry.id,
        entry.measuredAt.toUtc().toIso8601String(),
        entry.name,
        entry.value,
        entry.unit,
        entry.grp,
        entry.note,
        entry.source,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }

  /// Мягкое удаление: строка остаётся в базе с deleted_at.
  void delete(String id) {
    final now = DateTime.now().toUtc().toIso8601String();
    db.db.execute(
        'UPDATE anthropometry SET deleted_at = ?, updated_at = ? WHERE id = ?',
        [now, now, id]);
  }

  static String newId() => const Uuid().v4();
}
