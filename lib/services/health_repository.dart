import 'package:uuid/uuid.dart';

import '../models/health_record.dart';
import 'local_db_service.dart';

/// Локальное хранилище медкарты. Намеренно без синхронизации: медицинские
/// данные остаются на устройстве, в личную базу не уходят.
class HealthRepository {
  final LocalDbService db;
  const HealthRepository(this.db);

  List<HealthRecord> list({MedicalDiscipline? discipline, int limit = 500}) {
    final rows = db.db.select(
      'SELECT * FROM health_records '
      '${discipline == null ? '' : 'WHERE discipline = ? '}'
      'ORDER BY occurred_at DESC LIMIT ?',
      [if (discipline != null) discipline.key, limit],
    );
    return [
      for (final r in rows) HealthRecord.fromMap(Map<String, Object?>.from(r))
    ];
  }

  /// Сколько записей по каждой дисциплине — для подписей фильтра.
  Map<MedicalDiscipline, int> counts() {
    final rows = db.db.select(
      'SELECT discipline, COUNT(*) AS n FROM health_records GROUP BY discipline',
    );
    final out = <MedicalDiscipline, int>{};
    for (final r in rows) {
      out[MedicalDiscipline.byKey('${r['discipline']}')] =
          (r['n'] as num?)?.toInt() ?? 0;
    }
    return out;
  }

  void save(HealthRecord record) {
    db.db.execute(
      'INSERT INTO health_records '
      '(id, occurred_at, discipline, kind, title, note, source, icd10, '
      'sys, dia, pulse, dose, frequency, days) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET occurred_at = excluded.occurred_at, '
      'discipline = excluded.discipline, kind = excluded.kind, '
      'title = excluded.title, note = excluded.note, source = excluded.source, '
      'icd10 = excluded.icd10, sys = excluded.sys, dia = excluded.dia, '
      'pulse = excluded.pulse, dose = excluded.dose, '
      'frequency = excluded.frequency, days = excluded.days',
      [
        record.id,
        record.occurredAt.toUtc().toIso8601String(),
        record.discipline.key,
        record.kind.key,
        record.title,
        record.note,
        record.source,
        record.icd10,
        record.systolic,
        record.diastolic,
        record.pulse,
        record.dose,
        record.frequency,
        record.durationDays,
      ],
    );
  }

  void delete(String id) =>
      db.db.execute('DELETE FROM health_records WHERE id = ?', [id]);

  static String newId() => const Uuid().v4();
}
