import 'dart:convert';

import '../models/self_report.dart';
import 'local_db_service.dart';

/// Самочувствие по дням. Одна запись на день: повторное сохранение
/// перезаписывает день, а не плодит дубли.
class SelfReportRepository {
  final LocalDbService db;
  const SelfReportRepository(this.db);

  /// Поля, по которым возможно слияние при синхронизации.
  static const mergeFields = [
    'mood', 'energy', 'sleep', 'stress', 'pain', 'appetite', 'focus', 'note',
  ];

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

  /// Время правки каждого поля: побеждает то, которое меняли позже
  /// (ревью Синего — построчный LWW затирает поля другого устройства).
  static Map<String, String> fieldVersionsOf(Object? raw) {
    if (raw == null || '$raw'.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode('$raw');
      if (decoded is Map) {
        return {
          for (final e in decoded.entries) '${e.key}': '${e.value}'
        };
      }
    } catch (_) {}
    return {};
  }

  void save(SelfReport report) {
    final day = SelfReport.dayKey(report.date);
    final now = report.updatedAt.toUtc().toIso8601String();
    final values = <String, Object?>{
      'mood': report.mood,
      'energy': report.energy,
      'sleep': report.sleep,
      'stress': report.stress,
      'pain': report.pain,
      'appetite': report.appetite,
      'focus': report.focus,
      'note': report.note,
    };
    final existing =
        db.db.select('SELECT * FROM self_reports WHERE day = ?', [day]);
    final versions = existing.isEmpty
        ? <String, String>{}
        : fieldVersionsOf(existing.first['field_versions']);
    // Поле, которое не менялось, сохраняет своё время правки — иначе при
    // слиянии правка с другого устройства по нему всегда проигрывала бы.
    for (final f in mergeFields) {
      if (existing.isEmpty || '${existing.first[f]}' != '${values[f]}') {
        versions[f] = now;
      }
    }
    db.db.execute(
      'INSERT INTO self_reports '
      '(id, day, mood, energy, sleep, stress, pain, appetite, focus, note, '
      'updated_at, field_versions) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(day) DO UPDATE SET mood = excluded.mood, '
      'energy = excluded.energy, sleep = excluded.sleep, '
      'stress = excluded.stress, pain = excluded.pain, '
      'appetite = excluded.appetite, focus = excluded.focus, '
      'note = excluded.note, updated_at = excluded.updated_at, '
      'field_versions = excluded.field_versions',
      [
        report.id,
        day,
        report.mood,
        report.energy,
        report.sleep,
        report.stress,
        report.pain,
        report.appetite,
        report.focus,
        report.note,
        now,
        jsonEncode(versions),
      ],
    );
  }

  SelfReportAverages averages(int days) => SelfReportAverages.of(
        list(limit: days * 3),
        from: DateTime.now().subtract(Duration(days: days - 1)),
      );
}
