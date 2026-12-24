import 'dart:convert';

import '../../../services/local_db_service.dart';

/// Сохранённый финал (запись хода: выстрелы, паузы, места).
class FinalRecord {
  final String id;
  final String formatId;
  final DateTime finishedAt;
  final int? userPlace;
  final double userTotal;
  final Map<String, dynamic> data;
  FinalRecord(this.id, this.formatId, this.finishedAt, this.userPlace, this.userTotal, this.data);
}

/// Хранилище финалов в локальной базе (обязательная запись хода финала).
class FinalsRepository {
  final LocalDbService db;
  FinalsRepository(this.db);

  /// Сохраняет итог ([record] — `FinalRunController.toRecord`).
  String save(Map<String, dynamic> record) {
    final id = 'final-${DateTime.now().microsecondsSinceEpoch}';
    final standings = (record['standings'] as List).cast<Map<String, dynamic>>();
    final me = standings.firstWhere((s) => s['user'] == true, orElse: () => const {});
    db.db.execute(
      'INSERT INTO finals_runs (id, format_id, finished_at, user_place, user_total, json) VALUES (?, ?, ?, ?, ?, ?)',
      [
        id,
        record['format'],
        record['finishedAt'],
        me['place'],
        (me['total'] as num?)?.toDouble() ?? 0,
        jsonEncode(record),
      ],
    );
    return id;
  }

  void delete(String id) => db.db.execute('DELETE FROM finals_runs WHERE id = ?', [id]);

  List<FinalRecord> list() => [
        for (final r in db.db.select('SELECT * FROM finals_runs ORDER BY finished_at DESC'))
          FinalRecord(
            r['id'] as String,
            r['format_id'] as String,
            DateTime.tryParse('${r['finished_at']}') ?? DateTime.now(),
            r['user_place'] as int?,
            (r['user_total'] as num?)?.toDouble() ?? 0,
            (jsonDecode(r['json'] as String) as Map).cast<String, dynamic>(),
          )
      ];
}

/// Настройки финалов (в локальной базе).
///
/// Параметр `role` включает индивидуальные настройки роли ('host', 'athlete',
/// 'coach', 'helper', 'spectator', 'chief'): ключ `= ${base}_$role`
/// (например `finals_voice_spectator`). Если ключа роли ещё нет, при чтении
/// берётся общий ключ — так настройки хоста из лобби наследуются, пока роль
/// их не переопределила своими переключателями. Вызовы без `role` работают
/// как раньше — с общим ключом.
class FinalsPrefs {
  FinalsPrefs._();
  static const _kLayout = 'finals_layout';
  static const _kVoice = 'finals_voice';
  static const _kVoiceAll = 'finals_voice_all';

  static String _key(String base, String role) => role.isEmpty ? base : '${base}_$role';

  /// Значение ключа; при непустом [role] и отсутствии ключа роли — общий ключ.
  static String? _read(LocalDbService db, String base, String role) {
    final rows = db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [_key(base, role)]);
    if (rows.isNotEmpty) return '${rows.first['hex']}';
    if (role.isNotEmpty) {
      final common = db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [base]);
      if (common.isNotEmpty) return '${common.first['hex']}';
    }
    return null;
  }

  /// 'classic' — мишень сверху, боты сеткой; 'side' — рядом с большой мишенью
  /// три мишени ботов, остальные рядами по три.
  static String layout(LocalDbService db, {String role = ''}) {
    final v = _read(db, _kLayout, role) ?? '';
    return (v == 'side' || v == 'table') ? v : 'classic';
  }

  /// Озвучка рейтингов диктором (по умолчанию включена).
  static bool voice(LocalDbService db, {String role = ''}) {
    final v = _read(db, _kVoice, role);
    return v == null || v != '0';
  }

  /// Озвучка у всех участников (иначе — только у ведущего или, если он стреляет сам, у главного жюри).
  static bool voiceAll(LocalDbService db, {String role = ''}) => _read(db, _kVoiceAll, role) == '1';

  static void setVoiceAll(LocalDbService db, bool v, {String role = ''}) => db.db.execute(
        'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
        [_key(_kVoiceAll, role), v ? '1' : '0'],
      );

  static void setVoice(LocalDbService db, bool v, {String role = ''}) => db.db.execute(
        'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
        [_key(_kVoice, role), v ? '1' : '0'],
      );

  static void setLayout(LocalDbService db, String v, {String role = ''}) => db.db.execute(
        'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
        [_key(_kLayout, role), v],
      );
}
