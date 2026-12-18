import 'dart:convert';

import 'package:http/http.dart' as http;

import 'local_db_service.dart';
import 'secret_box.dart';
import 'supabase_auth_service.dart';

/// Одна синхронизируемая таблица: как она называется в личном Supabase, как
/// в локальной SQLite и какие колонки переносим.
class SyncTable {
  const SyncTable({
    required this.remote,
    required this.local,
    required this.columns,
    this.conflict = 'id',
    this.matchColumn = 'id',
    this.mergeFields = false,
    this.sealedColumns = const [],
  });

  /// Имя таблицы в проекте пользователя.
  final String remote;

  /// Имя таблицы в локальной SQLite.
  final String local;

  /// Колонки, общие для обеих сторон (порядок важен для INSERT).
  final List<String> columns;

  /// Колонки конфликта для upsert: `id` обычно, у самочувствия — `owner_id,day`
  /// (одна запись на день).
  final String conflict;

  /// По какой локальной колонке искать существующую строку.
  final String matchColumn;

  /// Сливать по полям (самочувствие), а не строкой целиком.
  final bool mergeFields;

  /// Чувствительные поля: в облако уходят зашифрованными (`enc1:`), локально
  /// остаются открытыми. Ключ живёт в Keystore/Keychain устройства и в облако
  /// не попадает (ревью Синего, пункт про 152-ФЗ).
  final List<String> sealedColumns;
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

  /// Самочувствие: одна запись на день, слияние по полям.
  static const selfReports = SyncTable(
    remote: 'self_reports',
    local: 'self_reports',
    columns: [
      'id', 'day', 'mood', 'energy', 'sleep', 'stress', 'pain', 'appetite',
      'focus', 'note', 'field_versions',
    ],
    conflict: 'owner_id,day',
    matchColumn: 'day',
    mergeFields: true,
    sealedColumns: ['note'],
  );

  /// Планы по здоровью.
  static const plans = SyncTable(
    remote: 'health_plans',
    local: 'health_plans',
    columns: ['id', 'kind', 'start', 'end', 'target', 'done', 'created_at'],
  );

  /// Результаты тестов (планка, подтягивания и т. п.).
  static const tests = SyncTable(
    remote: 'test_results',
    local: 'test_results',
    columns: ['id', 'kind', 'value', 'unit', 'occurred_at', 'note'],
  );

  /// Отзыв 21: готовые шаблоны отзывов к выстрелам. Живут локально и
  /// синхронизируются в личную базу — чтобы ИИ (в приложении и внешний,
  /// подключённый к базе) мог их читать и дополнять.
  static const noteTemplates = SyncTable(
    remote: 'shot_note_templates',
    local: 'shot_note_templates',
    columns: ['id', 'text', 'direction', 'usage_count', 'source', 'created_at'],
  );

  static const all = [meals, dishes, workouts, selfReports, plans, tests, noteTemplates];

  // ---- Отзыв 21: очередь отправки после сортировки ИИ ----
  // «При сортировке ИИ внутри приложения данные сразу отправлять в базу
  // (и ставить в очередь, если сети нет)». Очередь — список имён таблиц,
  // которые надо отправить; лежит в color_prefs, переживает перезапуск.
  static const _pendingKey = 'health_sync_pending';

  List<SyncTable> pendingTables() {
    try {
      final rows = db.db
          .select('SELECT hex FROM color_prefs WHERE key = ?', [_pendingKey]);
      if (rows.isEmpty) return const [];
      final names = (jsonDecode('${rows.first['hex']}') as List)
          .map((e) => '$e')
          .toSet();
      return [for (final t in all) if (names.contains(t.remote)) t];
    } catch (_) {
      return const [];
    }
  }

  bool get hasPending => pendingTables().isNotEmpty;

  void _addPending(List<SyncTable> tables) {
    final names = {
      for (final t in pendingTables()) t.remote,
      for (final t in tables) t.remote,
    };
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_pendingKey, jsonEncode(names.toList())],
    );
  }

  void _removePending(List<SyncTable> tables) {
    final drop = {for (final t in tables) t.remote};
    final left = [
      for (final t in pendingTables())
        if (!drop.contains(t.remote)) t.remote
    ];
    if (left.isEmpty) {
      db.db.execute('DELETE FROM color_prefs WHERE key = ?', [_pendingKey]);
    } else {
      db.db.execute(
        'UPDATE color_prefs SET hex = ? WHERE key = ?',
        [jsonEncode(left), _pendingKey],
      );
    }
  }

  /// Отправить сейчас; если не вышло (нет сети, не вошли, нет таблицы) —
  /// таблицы остаются в очереди до следующего раза. Возвращает текст ошибки
  /// или `null`.
  Future<String?> pushNowOrQueue({List<SyncTable> tables = all}) async {
    _addPending(tables);
    final err = await push(tables: tables);
    if (err == null) _removePending(tables);
    return err;
  }

  /// Повторить очередь. Вызывается при запуске и возврате в приложение,
  /// а также может зваться вручную. Ничего не делает, если очередь пуста
  /// или личная база не подключена.
  Future<String?> flushPending() async {
    final pending = pendingTables();
    if (pending.isEmpty || !auth.hasBase || !auth.isSignedIn) return null;
    final err = await push(tables: pending);
    if (err == null) _removePending(pending);
    return err;
  }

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
          // Чувствительные поля в облако только зашифрованными.
          for (final c in t.sealedColumns) {
            final v = row[c];
            if (v is String && v.isNotEmpty) row[c] = SecretBox.seal(v);
          }
          body.add({
            ...row,
            'owner_id': owner,
            if (deleted != null) 'deleted_at': deleted,
          });
        }
        final res = await client
            .post(Uri.parse('${auth.url}/rest/v1/${t.remote}?on_conflict=${t.conflict}'),
                headers: headers, body: jsonEncode(body))
            .timeout(const Duration(seconds: 20));
        if (res.statusCode == 404) return _missingTable(t.remote);
        if (res.statusCode >= 300) {
          return 'Не удалось отправить ${t.remote}: ${res.statusCode}. ${_serverDetail(res.body)}';
        }
        // Облако уже знает про удаление — локальную строку можно убрать.
        for (final id in tombstones) {
          db.db.execute('DELETE FROM ${t.local} WHERE id = ?', [id]);
        }
        if (_hasColumn(t.local, 'updated_at')) {
          db.db.execute('UPDATE ${t.local} SET updated_at = ?', [now]);
        }
      }
      // Отзыв 21: успешная отправка снимает эти таблицы с очереди.
      _removePending(tables);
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
        // Отзывы 24 (записи 10, 14): «+» в cursor (2026-12-18T10:00:00+00:00)
        // в query отправлялся как «+» — сервер трактует его как пробел и
        // отвечает 400 «invalid input syntax for type timestamp». Кодируем.
        final cursorParam = cursor == null
            ? ''
            : '&updated_at=gte.${Uri.encodeQueryComponent(cursor)}';
        final res = await client.get(
          Uri.parse('${auth.url}/rest/v1/${t.remote}'
              '?owner_id=eq.$owner&select=$cols'
              '$cursorParam'
              '&order=updated_at.asc&limit=1000'),
          headers: headers,
        ).timeout(const Duration(seconds: 20));
        if (res.statusCode == 404) return _missingTable(t.remote);
        if (res.statusCode != 200) {
          return 'Не удалось загрузить ${t.remote}: ${res.statusCode}. ${_serverDetail(res.body)}';
        }
        final rows = jsonDecode(utf8.decode(res.bodyBytes));
        if (rows is! List) continue;
        var newest = cursor;
        for (final row in rows) {
          if (row is! Map) continue;
          final cloud = Map<String, Object?>.from(row);
          // Чувствительные поля расшифровываем; если ключа нет — строку не
          // трогаем вовсе, иначе затрём локальные данные пустыми значениями.
          var sealedOk = true;
          for (final c in t.sealedColumns) {
            final v = cloud[c];
            if (v is! String || v.isEmpty || !SecretBox.isSealed(v)) continue;
            final opened = SecretBox.tryOpen(v);
            if (opened == null) {
              sealedOk = false;
              break;
            }
            cloud[c] = opened;
          }
          if (!sealedOk) continue;
          final cloudAt = '${cloud['updated_at'] ?? ''}';
          if (newest == null || cloudAt.compareTo(newest) > 0) newest = cloudAt;
          final id = '${cloud['id']}';
          final key = '${cloud[t.matchColumn]}';
          final local = db.db.select(
              'SELECT * FROM ${t.local} WHERE ${t.matchColumn} = ?', [key]);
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
          if (t.mergeFields && localRow != null) {
            _mergeRow(t, cloud, localRow, cloudAt);
            continue;
          }
          if (localNewer) continue; // неотправленная правка главнее
          final values = [
            for (final c in t.columns)
              _scalar(cloud[c]),
          ];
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

  /// Отзывы 24 (10, 14): «ошибка 400» без подробностей не давала понять, что
  /// именно не так. Возвращаем короткий текст ответа PostgREST (code/message/
  /// details/hint) — он попадёт в сообщение синхронизации.
  static String _serverDetail(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final parts = [
          for (final k in ['code', 'message', 'details', 'hint'])
            if (j[k] != null && '${j[k]}'.isNotEmpty) '${j[k]}',
        ];
        if (parts.isNotEmpty) return parts.join(' · ');
      }
    } catch (_) {}
    final s = body.trim();
    return s.length > 300 ? s.substring(0, 300) : s;
  }

  /// Слияние самочувствия по полям (ревью Синего): по каждому полю побеждает
  /// более поздняя правка из `field_versions`, а не вся строка целиком —
  /// иначе телефон и планшет за один день затирают шкалы друг друга.
  void _mergeRow(SyncTable t, Map<String, Object?> cloud,
      Map<String, Object?> localRow, String cloudAt) {
    final cloudV = _versions(cloud['field_versions']);
    final localV = _versions(localRow['field_versions']);
    final merged = <String, Object?>{};
    final mergedV = <String, String>{...cloudV};
    for (final f in t.columns) {
      if (f == 'id' || f == 'day' || f == 'field_versions') continue;
      final lv = localV[f] ?? '';
      final cv = cloudV[f] ?? '';
      final useLocal = lv.isNotEmpty && (cv.isEmpty || lv.compareTo(cv) > 0);
      merged[f] = useLocal ? localRow[f] : cloud[f];
      if (useLocal) mergedV[f] = lv;
    }
    final localAt = '${localRow['updated_at'] ?? ''}';
    final newer = cloudAt.isNotEmpty && cloudAt.compareTo(localAt) > 0 ? cloudAt : localAt;
    final sets = [
      for (final e in merged.entries) '${e.key} = ?',
      'field_versions = ?',
      'updated_at = ?',
    ].join(', ');
    db.db.execute(
      'UPDATE ${t.local} SET $sets WHERE ${t.matchColumn} = ?',
      [...merged.values, jsonEncode(mergedV), newer, '${cloud[t.matchColumn]}'],
    );
  }

  /// Значение из JSON в то, что принимает SQLite: объекты и массивы (например
  /// `field_versions jsonb`) храним строкой JSON.
  static Object? _scalar(Object? v) {
    if (v is Map || v is List) return jsonEncode(v);
    return v;
  }

  static Map<String, String> _versions(Object? raw) {
    if (raw == null) return {};
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is Map) {
        return {for (final e in decoded.entries) '${e.key}': '${e.value}'};
      }
    } catch (_) {}
    return {};
  }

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
