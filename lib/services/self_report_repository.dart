import '../models/self_report.dart';
import 'local_db_service.dart';

/// Самочувствие по дням. Одна запись на день: повторное сохранение
/// перезаписывает день, а не плодит дубли.
class SelfReportRepository {
  final LocalDbService db;
  const SelfReportRepository(this.db);

  List<SelfReport> list({int limit = 120}) {
    final rows = db.db.select(
      'SELECT * FROM self_reports ORDER BY day DESC LIMIT ?',
      [limit],
    );
    return [
      for (final r in rows) SelfReport.fromMap(Map<String, Object?>.from(r))
    ];
  }

  SelfReport? today() {
    final rows = db.db.select(
      'SELECT * FROM self_reports WHERE day = ?',
      [SelfReport.dayKey(DateTime.now())],
    );
    if (rows.isEmpty) return null;
    return SelfReport.fromMap(Map<String, Object?>.from(rows.first));
  }

  void save(SelfReport report) {
    db.db.execute(
      'INSERT INTO self_reports '
      '(id, day, mood, energy, sleep, stress, pain, appetite, focus, note, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(day) DO UPDATE SET mood = excluded.mood, '
      'energy = excluded.energy, sleep = excluded.sleep, '
      'stress = excluded.stress, pain = excluded.pain, '
      'appetite = excluded.appetite, focus = excluded.focus, '
      'note = excluded.note, updated_at = excluded.updated_at',
      [
        report.id,
        SelfReport.dayKey(report.date),
        report.mood,
        report.energy,
        report.sleep,
        report.stress,
        report.pain,
        report.appetite,
        report.focus,
        report.note,
        report.updatedAt.toUtc().toIso8601String(),
      ],
    );
  }

  SelfReportAverages averages(int days) => SelfReportAverages.of(
        list(limit: days * 3),
        from: DateTime.now().subtract(Duration(days: days - 1)),
      );
}
