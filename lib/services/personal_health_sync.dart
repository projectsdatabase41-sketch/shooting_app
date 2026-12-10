import 'dart:convert';

import 'package:http/http.dart' as http;

import 'local_db_service.dart';
import 'supabase_auth_service.dart';

/// Одна синхронизируемая таблица: как она называется в личном Supabase, как
/// в локальной SQLite и какие колонки переносим.
class SyncTable {
  const SyncTable({
    required this.remote,
    required this.local,
    required this.columns,
  });

  /// Имя таблицы в проекте пользователя.
  final String remote;

  /// Имя таблицы в локальной SQLite.
  final String local;

  /// Колонки, общие для обеих сторон (порядок важен для INSERT).
  final List<String> columns;
}

/// Синхронизация личных данных здоровья с **личной** базой пользователя
/// (BYOS), по схеме из ревью Синего (`docs/sync-review-2026-12-10.md`):
///
///  * `updated_at` в облаке ставит сервер (триггер), клиент его не передаёт;
///  * push — идемпотентный upsert по `id`, повтор после таймаута не плодит дубль;
///  * pull — `updated_at >= курсор`, строка, изменённая локально и ещё не
///    отправленная, не перезаписывается;
///  * удаление — tombstone `deleted_at`: локальная строка убирается только когда
///    облачная копия помечена удалённой.
///
/// Нашего сервера в цепочке нет: запросы идут с устройства по токену владельца.
class PersonalHealthSync {
  PersonalHealthSync(this.db, {this.clientFactory}) : auth = SupabaseAuthService(db);

  final LocalDbService db;
  final SupabaseAuthService auth;
  final http.Client Function()? clientFactory;

  /// Таблицы в порядке внедрения из ревью: питание, затем физупражнения.
  static const meals = SyncTable(
    remote: 'nutrition_meals',
    local: 'nutrition_meals',
    columns: [
      'id', 'occurred_at', 'description', 'grams', 'kcal', 'protein_g',
      'fat_g', 'carbs_g', 'confidence', 'source',
    ],
  );

  static const dishes = SyncTable(
    remote: 'nutrition_dishes',
    local: 'nutrition_dishes',
    columns: [
      'id', 'name', 'kcal_per_100g', 'protein_per_100g', 'fat_per_100g',
      'carbs_per_100g', 'default_portion_g', 'created_at',
    ],
  );

  static const workouts = SyncTable(
    remote: 'fitness_workouts',
    local: 'fitness_workouts',
    columns: [
      'id', 'occurred_at', 'title', 'sets', 'reps', 'weight_kg', 'rpe',
      'note', 'activity', 'duration_min',
    ],
  );

  static const all = [meals, dishes, workouts];

  Map<String, String>? _headers(String token) => {
        'apikey': auth.anonKey,
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
        'Prefer': 'resolution=merge-duplicates',
      };

  /// Отправить локальные строки в личную базу. Возвращает текст ошибки или
  /// `null`; при отсутствии таблицы — подсказку выполнить SQL.
  Future<String?> push({List<SyncTable> tables = all}) async {
    if (!auth.hasBase) return 'Сначала подключите свою базу Supabase (Настройки → Данные).';
    final token = await auth.ensureFreshToken();
    if (token == null) return 'Нужен вход в свою базу Supabase.';
    final owner = auth.userId;
    if (owner.isEmpty) return 'Нужен вход в свою базу Supabase.';
    final headers = _headers(token)!;
    final client = clientFactory?.call() ?? http.Client();
    try {
      for (final t in tables) {
        final hasDeleted = _hasColumn(t.local, 'deleted_at');
        // Отправляем и tombstones: иначе удаление с этого устройства не дойдёт
        // до других (ревью Синего — жёсткое удаление «воскрешает» строки).
        final rows = db.db.select('SELECT ${t.columns.join(', ')}'
            '${hasDeleted ? ', deleted_at' : ''} FROM ${t.local}');
        if (rows.isEmpty) continue;
        // Локальное время правки: ставим сейчас, чтобы после push знать, что
        // эта версия уехала (по нему pull решает, чья правка новее).
        final now = DateTime.now().toUtc().toIso8601String();
        final tombstones = <String>[];
        final body = <Map<String, Object?>>[];
        for (final r in rows) {
          final row = Map<String, Object?>.from(r);
          final deleted = hasDeleted ? row.remove('deleted_at') : null;
          if (deleted != null) tombstones.add('${row['id']}');
          body.add({
            ...row,
            'owner_id': owner,
            if (deleted != null) 'deleted_at': deleted,
          });
        }
        final res = await client
            .post(Uri.parse('${auth.url}/rest/v1/${t.remote}?on_conflict=id'),
                headers: headers, body: jsonEncode(body))
            .timeout(const Duration(seconds: 20));
        if (res.statusCode == 404) return _missingTable(t.remote);
        if (res.statusCode >= 300) {
          return 'Не удалось отправить ${t.remote}: ${res.statusCode}';
        }
        // Облако уже знает про удаление — локальную строку можно убрать.
        for (final id in tombstones) {
          db.db.execute('DELETE FROM ${t.local} WHERE id = ?', [id]);
        }
        if (_hasColumn(t.local, 'updated_at')) {
          db.db.execute('UPDATE ${t.local} SET updated_at = ?', [now]);
        }
      }
      return null;
    } catch (e) {
      return 'Нет связи с вашей базой: $e';
    } finally {
      client.close();
    }
  }

  /// Забрать изменения из личной базы. Возвращает текст ошибки или `null`.
  Future<String?> pull({List<SyncTable> tables = all}) async {
    if (!auth.hasBase) return 'Сначала подключите свою базу Supabase (Настройки → Данные).';
    final token = await auth.ensureFreshToken();
    if (token == null) return 'Нужен вход в свою базу Supabase.';
    final owner = auth.userId;
    if (owner.isEmpty) return 'Нужен вход в свою базу Supabase.';
    final headers = _headers(token)!;
    final client = clientFactory?.call() ?? http.Client();
    try {
      for (final t in tables) {
        final hasUpdated = _hasColumn(t.local, 'updated_at');
        final hasDeleted = _hasColumn(t.local, 'deleted_at');
        final cursor = _cursor(t.remote);
        final cols = '${t.columns.join(', ')},updated_at,deleted_at';
        final res = await client.get(
          Uri.parse('${auth.url}/rest/v1/${t.remote}'
              '?owner_id=eq.$owner&select=$cols'
              '${cursor == null ? '' : '&updated_at=gte.$cursor'}'
              '&order=updated_at.asc&limit=1000'),
          headers: headers,
        ).timeout(const Duration(seconds: 20));
        if (res.statusCode == 404) return _missingTable(t.remote);
        if (res.statusCode != 200) {
          return 'Не удалось загрузить ${t.remote}: ${res.statusCode}';
        }
        final rows = jsonDecode(utf8.decode(res.bodyBytes));
        if (rows is! List) continue;
        var newest = cursor;
        for (final row in rows) {
          if (row is! Map) continue;
          final cloud = Map<String, Object?>.from(row);
          final cloudAt = '${cloud['updated_at'] ?? ''}';
          if (newest == null || cloudAt.compareTo(newest) > 0) newest = cloudAt;
          final id = '${cloud['id']}';
          final local = db.db.select(
              'SELECT ${hasUpdated ? 'updated_at' : 'id'}, '
              '${hasDeleted ? 'deleted_at' : 'NULL AS deleted_at'} '
              'FROM ${t.local} WHERE id = ?',
              [id]);
          final localRow = local.isEmpty ? null : local.first;
          final deleted = cloud['deleted_at'] != null;
          if (deleted) {
            // Облачная копия помечена удалённой — убираем и локальную.
            if (localRow != null) {
              db.db.execute('DELETE FROM ${t.local} WHERE id = ?', [id]);
            }
            continue;
          }
          final localAt = localRow == null ? null : '${localRow['updated_at'] ?? ''}';
          final localNewer = localAt != null && localAt.isNotEmpty &&
              cloudAt.isNotEmpty && localAt.compareTo(cloudAt) > 0;
          if (localNewer) continue; // неотправленная правка главнее
          final values = [for (final c in t.columns) cloud[c]];
          db.db.execute(
            'INSERT INTO ${t.local} (${t.columns.join(', ')}'
            '${hasUpdated ? ', updated_at' : ''}'
            '${hasDeleted ? ', deleted_at' : ''}) '
            'VALUES (${List.filled(t.columns.length, '?').join(', ')}'
            '${hasUpdated ? ', ?' : ''}${hasDeleted ? ', ?' : ''}) '
            'ON CONFLICT(id) DO UPDATE SET '
            '${t.columns.where((c) => c != 'id').map((c) => '$c = excluded.$c').join(', ')}'
            '${hasUpdated ? ', updated_at = excluded.updated_at' : ''}'
            '${hasDeleted ? ', deleted_at = NULL' : ''}',
            [
              ...values,
              if (hasUpdated) cloudAt,
              if (hasDeleted) null,
            ],
          );
        }
        if (newest != null && newest.isNotEmpty) _setCursor(t.remote, newest);
      }
      return null;
    } catch (e) {
      return 'Нет связи с вашей базой: $e';
    } finally {
      client.close();
    }
  }

  String _missingTable(String remote) =>
      'В вашей базе нет таблицы $remote — выполните docs/sql/2026-12-10-health-sync.sql в SQL Editor.';

  bool _hasColumn(String table, String column) {
    try {
      final rows = db.db.select('PRAGMA table_info($table)');
      return rows.any((r) => '${r['name']}' == column);
    } catch (_) {
      return false;
    }
  }

  static const _cursorPrefix = 'sync_cursor_';

  String? _cursor(String table) {
    final rows = db.db.select(
        'SELECT hex FROM color_prefs WHERE key = ?', ['$_cursorPrefix$table']);
    if (rows.isEmpty) return null;
    final v = '${rows.first['hex']}';
    return v.isEmpty ? null : v;
  }

  void _setCursor(String table, String value) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      ['$_cursorPrefix$table', value],
    );
  }
}
