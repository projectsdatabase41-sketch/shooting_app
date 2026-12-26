import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'local_db_service.dart';
import 'supabase_auth_service.dart';

/// Таблицы Supabase по пространствам (BYOS — личная база пользователя).
/// Состав подобран по sql/*.sql и lib/services/personal_health_sync.dart,
/// lib/screens/readers_access_screen.dart (_spaceTables).
const spaceTables = <String, List<String>>{
  'shooting': [
    'training_packages', 'exercises', 'exercise_templates', 'shots', 'series',
    'shot_samples', 'comments', 'training_notes', 'target_faces', 'file_assets',
    'photo_import_jobs', 'tasks', 'task_steps', 'task_runs', 'task_events',
    'task_reports', 'task_shots', 'task_series_notes', 'task_stages',
    'task_clarifications', 'task_devices', 'task_drafts', 'finals_sessions',
    'finals_session_members', 'finals_events', 'finals_board', 'finals_champions',
    'finals_flags', 'finals_appeals', 'finals_user_strikes', 'archived_packages',
    'remote_athlete_sources', 'share_grants', 'share_events', 'shot_note_templates',
  ],
  'health': [
    'self_reports', 'nutrition_meals', 'nutrition_dishes', 'health_plans',
    'test_results', 'fitness_workouts', 'health_records', 'health_inbox',
    'anthropometry',
  ],
  'chat': [
    'chat_profiles', 'chat_friends', 'chat_messages', 'chat_global_messages',
    'chat_push_tokens', 'chat_blocks', 'chat_groups', 'chat_group_members',
    'chat_push_config', 'chat_push_last', 'chat_backup', 'coach_chat',
  ],
  'ai': ['ai_conversation_summaries'],
  'knowledge': ['knowledge_documents', 'knowledge_chunks'],
  'common': ['project_settings'],
};

/// Итог экспорта пространств в Nexus Backup (.nexus.zip).
class ExportReport {
  final Uint8List bytes;
  final String fileName;
  final int rows;
  final String sha256;
  final DateTime time;
  final int spaces;

  const ExportReport({
    required this.bytes,
    required this.fileName,
    required this.rows,
    required this.sha256,
    required this.time,
    required this.spaces,
  });
}

/// Сводка Nexus Backup (.nexus.zip) перед восстановлением.
class BackupInfo {
  final String fileName;
  final Set<String> spaces;
  final Map<String, int> rowsBySpace;
  final int tables;
  final int rows;

  const BackupInfo({
    required this.fileName,
    required this.spaces,
    required this.rowsBySpace,
    required this.tables,
    required this.rows,
  });
}

/// Экспорт/удаление данных пространств из личной Supabase-базы (BYOS).
///
/// Формат бэкапа — Nexus Backup: zip с manifest.json, data.json, schema.sql.
/// Чтение идёт через [SupabaseAuthService.rest] с токеном владельца;
/// удаление — PostgREST DELETE с фильтром по id (если колонки нет —
/// пробуем альтернативные фильтры, ошибки глотаем).
class DbExportService {
  DbExportService(this.db);

  final LocalDbService db;

  late final SupabaseAuthService _auth = SupabaseAuthService(db);

  /// Экспортирует таблицы выбранных пространств в ZIP (Nexus Backup).
  ///
  /// [spaceIds] — ключи из [spaceTables] ('shooting', 'health', ...).
  /// [onProgress] — вызывается с подписью перед каждой таблицей.
  Future<ExportReport> exportSpaces(
    LocalDbService db,
    Set<String> spaceIds,
    void Function(String label)? onProgress,
  ) async {
    final tables = <String>[];
    for (final space in spaceIds) {
      tables.addAll(spaceTables[space] ?? const []);
    }
    // Дедупликация (общие таблицы вроде coach_chat могут повторяться).
    final uniqueTables = tables.toSet().toList();

    final data = <String, List<dynamic>>{};
    var totalRows = 0;
    for (final table in uniqueTables) {
      onProgress?.call(table);
      try {
        final result = await _auth.rest(
          'GET',
          '$table?select=*&limit=100000',
        );
        if (result is List) {
          data[table] = result;
          totalRows += result.length;
        } else {
          data[table] = [];
        }
      } catch (_) {
        // Таблица может отсутствовать в базе — не роняем весь экспорт.
        data[table] = [];
      }
    }

    final now = DateTime.now().toUtc();
    final manifest = {
      'format': 'nexus-backup',
      'version': 1,
      'createdAt': now.toIso8601String(),
      'spaces': spaceIds.toList()..sort(),
      'tables': uniqueTables,
      'rows': totalRows,
    };

    // schema.sql — простые CREATE TABLE по ключам первой строки.
    final schemaBuffer = StringBuffer();
    for (final entry in data.entries) {
      final table = entry.key;
      final rows = entry.value;
      schemaBuffer.writeln('CREATE TABLE IF NOT EXISTS $table (');
      if (rows.isNotEmpty && rows.first is Map) {
        final first = (rows.first as Map).cast<String, dynamic>();
        final cols = first.keys.toList();
        for (var i = 0; i < cols.length; i++) {
          final col = cols[i];
          final val = first[col];
          final type = _sqlType(val);
          final comma = i < cols.length - 1 ? ',' : '';
          schemaBuffer.writeln('  $col $type$comma');
        }
      } else {
        schemaBuffer.writeln('  id text');
      }
      schemaBuffer.writeln(');');
      schemaBuffer.writeln();
    }

    // Пакуем ZIP.
    final archive = Archive();
    archive.addFile(ArchiveFile(
      'manifest.json',
      utf8.encode(jsonEncode(manifest)).length,
      utf8.encode(jsonEncode(manifest)),
    ));
    archive.addFile(ArchiveFile(
      'data.json',
      utf8.encode(jsonEncode(data)).length,
      utf8.encode(jsonEncode(data)),
    ));
    archive.addFile(ArchiveFile(
      'schema.sql',
      utf8.encode(schemaBuffer.toString()).length,
      utf8.encode(schemaBuffer.toString()),
    ));

    final encoder = ZipEncoder();
    final zipBytes = encoder.encode(archive) as Uint8List;

    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final fileName = 'nexus_backup_$stamp.nexus.zip';

    return ExportReport(
      bytes: zipBytes,
      fileName: fileName,
      rows: totalRows,
      sha256: sha256.convert(zipBytes).toString(),
      time: now,
      spaces: spaceIds.length,
    );
  }

  /// Удаляет строки таблиц выбранных пространств из Supabase.
  ///
  /// Для каждой таблицы пробует `DELETE ...?id=not.is.null`; если колонки
  /// `id` нет — пробует другие фильтры. Ошибки глотаем: удаление best-effort,
  /// пользователь должен увидеть результат в отчёте экспорта.
  Future<void> deleteSpaces(LocalDbService db, Set<String> spaceIds) async {
    final tables = <String>[];
    for (final space in spaceIds) {
      tables.addAll(spaceTables[space] ?? const []);
    }
    for (final table in tables.toSet()) {
      // Пробуем фильтры по возрастанию надёжности.
      final filters = [
        'id=not.is.null',
        'owner_id=not.is.null',
        'user_id=not.is.null',
        'created_at=not.is.null',
      ];
      for (final filter in filters) {
        try {
          await _auth.rest('DELETE', '$table?$filter');
          break; // Удалось — переходим к следующей таблице.
        } catch (_) {
          // Колонки нет или ошибка — пробуем следующий фильтр.
          continue;
        }
      }
    }
  }

  /// Читает Nexus Backup (.nexus.zip) и возвращает сводку для предпросмотра.
  ///
  /// Распаковывает ZIP, разбирает manifest.json (списки пространств) и
  /// data.json (строки таблиц); количество строк на пространство считается
  /// через [spaceTables].
  Future<BackupInfo> readBackup(Uint8List zipBytes,
      {String fileName = ''}) async {
    final data = _readDataJson(zipBytes);
    final archive = ZipDecoder().decodeBytes(zipBytes);
    String? manifestText;
    for (final file in archive.files) {
      if (file.name == 'manifest.json') {
        manifestText = utf8.decode(file.content);
      }
    }
    if (manifestText == null) {
      throw Exception('Файл не является Nexus Backup: нет manifest.json');
    }
    final manifest = jsonDecode(manifestText) as Map;
    final spaces =
        (manifest['spaces'] as List? ?? const []).map((e) => '$e').toSet();

    final rowsBySpace = <String, int>{};
    for (final space in spaces) {
      var count = 0;
      for (final table in spaceTables[space] ?? const []) {
        final rows = data[table];
        if (rows is List) count += rows.length;
      }
      rowsBySpace[space] = count;
    }

    var tables = 0;
    var rows = 0;
    for (final entry in data.entries) {
      final value = entry.value;
      if (value is List && value.isNotEmpty) {
        tables++;
        rows += value.length;
      }
    }

    return BackupInfo(
      fileName: fileName,
      spaces: spaces,
      rowsBySpace: rowsBySpace,
      tables: tables,
      rows: rows,
    );
  }

  /// Восстанавливает выбранные пространства из Nexus Backup в Supabase.
  ///
  /// Строки таблиц выбранных пространств из data.json отправляются POST-ом;
  /// если в строках есть `id` — upsert с `on_conflict=id` и
  /// `resolution=merge-duplicates` (существующие строки обновляются),
  /// иначе обычный POST. Ошибки пробрасываются вызывающему коду.
  Future<void> restoreSpaces(
    LocalDbService db,
    Uint8List zipBytes,
    Set<String> spaceIds,
  ) async {
    final data = _readDataJson(zipBytes);
    final auth = SupabaseAuthService(db);
    for (final space in spaceIds) {
      for (final table in spaceTables[space] ?? const []) {
        final rows = data[table];
        if (rows is! List || rows.isEmpty) continue;
        final hasId = rows.any((r) => r is Map && r['id'] != null);
        if (hasId) {
          await auth.rest(
            'POST',
            '$table?on_conflict=id',
            body: rows,
            prefer: 'resolution=merge-duplicates,return=minimal',
          );
        } else {
          await auth.rest('POST', table, body: rows);
        }
      }
    }
  }

  /// Разбирает data.json из ZIP бэкапа: { таблица: [строки] }.
  Map<String, dynamic> _readDataJson(Uint8List zipBytes) {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    for (final file in archive.files) {
      if (file.name == 'data.json') {
        return jsonDecode(utf8.decode(file.content)) as Map<String, dynamic>;
      }
    }
    throw Exception('Файл не является Nexus Backup: нет data.json');
  }

  /// Определяет SQL-тип по значению из JSON (первая строка).
  static String _sqlType(dynamic value) {
    if (value is num) {
      return value is int ? 'integer' : 'numeric';
    }
    if (value is bool) return 'boolean';
    return 'text';
  }
}
