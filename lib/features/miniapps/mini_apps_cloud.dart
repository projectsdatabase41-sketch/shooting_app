import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../services/supabase_auth_service.dart';
import 'mini_app_lifecycle.dart';
import 'mini_app_package.dart';

/// Результат `Nexus.saveState`: либо сохранили (в базу или пока только
/// локально — [pending]), либо конфликт версий ([conflict] + свежие
/// [data]/[rev] с сервера).
class MiniAppSaveResult {
  final bool ok;
  final int rev;
  final bool pending;
  final bool conflict;
  final Map<String, dynamic>? data;

  const MiniAppSaveResult({
    required this.ok,
    required this.rev,
    this.pending = false,
    this.conflict = false,
    this.data,
  });
}

/// Доступ к таблице `miniapps` личной базы Supabase (REST/PostgREST).
/// Все запросы идут от имени вошедшего пользователя — работают RLS и права.
class MiniAppsCloud {
  final SupabaseAuthService auth;

  /// Клиент для Storage (загрузка временных файлов мини-приложения).
  /// Подменяется в тестах.
  http.Client Function() clientFactory;

  MiniAppsCloud(this.auth, {http.Client Function()? clientFactory})
      : clientFactory = clientFactory ?? http.Client.new;

  bool get available => auth.hasBase && auth.isSignedIn;

  /// Приватный бакет для разовых файлов мини-приложений (см. sql/miniapps.sql:
  /// бакет и политики создаются там). Файлы лежат в папке
  /// `<user_id>/<miniapp_id>/…` и удаляются при закрытии мини-приложения.
  static const tempBucket = 'miniapp-tmp';

  static String _id(String id) => Uri.encodeQueryComponent(id);

  /// Последний [fetchCatalog] упёрся в отсутствие таблицы `miniapps` в личной
  /// базе (SQL `sql/miniapps.sql` ещё не применён) — отзыв 28 №6: вместо
  /// ошибки «Сервер ответил 404: PGRST205 Could not find the table public.miniapps»
  /// показываем понятную подсказку, а каталог считаем пустым.
  bool _tableMissing = false;
  bool get tableMissing => _tableMissing;

  /// Признак «нет таблицы miniapps» в ошибке PostgREST.
  ///
  /// Только именно отсутствие ТАБЛИЦЫ: PGRST205 / «Could not find the
  /// table». Фразу «in the schema cache» НЕ проверяем целиком — она есть и у
  /// PGRST204 (нет колонки) и у PGRST200 (нет связи): такую ошибку нельзя
  /// выдавать за «таблицы нет» (иначе при старой схеме без code_hash/
  /// updated_at список молча становился пустым).
  static bool isMissingTable(Object e) {
    final s = '$e';
    return s.contains('PGRST205') ||
        s.contains('Could not find the table') ||
        s.contains('42P01');
  }

  /// Короткий список для настроек: только имя/иконка/версия/хеш кода, без
  /// тяжёлой колонки `code`.
  Future<List<MiniAppSummary>> fetchCatalog() async {
    _tableMissing = false;
    try {
      final res = await auth.rest('GET',
          'miniapps?select=id,title,icon,version,code_hash,permissions,updated_at&order=updated_at.desc');
      return [
        for (final r in (res as List? ?? const []))
          if (r is Map) MiniAppSummary.fromRow(Map<String, dynamic>.from(r)),
      ];
    } catch (e) {
      if (isMissingTable(e)) {
        _tableMissing = true;
        return const [];
      }
      rethrow;
    }
  }

  /// Полная строка мини-приложения (с кодом) — по нажатию «Загрузить/Обновить».
  Future<MiniAppPackage> fetchPackage(String id) async {
    final res =
        await auth.rest('GET', 'miniapps?id=eq.${_id(id)}&select=*&limit=1');
    final rows = (res as List? ?? const []);
    if (rows.isEmpty) throw Exception('Строка мини-приложения не найдена');
    final row = Map<String, dynamic>.from(rows.first as Map);
    final pkg = MiniAppPackage.fromRow(row);
    if (pkg.code.trim().isEmpty) {
      throw Exception('В строке мини-приложения пустой код');
    }
    return pkg;
  }

  /// Удалить мини-приложение из личной базы навсегда (отзыв 29: «не хватает
  /// удаления и с устройства и с базы»). Работает от имени вошедшего
  /// пользователя (RLS: только своя строка). Возвращаем удалённые строки
  /// (`return=representation`), чтобы отличить «удалено» от «не моя строка /
  /// нет прав» — PostgREST в этом случае отвечает 200 с пустым списком.
  Future<void> deleteApp(String id) async {
    final res = await auth.rest(
      'DELETE',
      'miniapps?id=eq.${_id(id)}',
      prefer: 'return=representation',
    );
    if (res is! List || res.isEmpty) {
      throw Exception(
          'Строка мини-приложения не найдена или нет прав на удаление');
    }
  }

  /// Register the manifest of an installed data-owning miniapp in the
  /// personal database (`miniapp_installations`).  Legacy apps without a
  /// manifest are not registered.  The registration is what later tells the
  /// cleanup executor exactly which ma_* objects belong to the app.
  Future<void> registerInstallation(MiniAppPackage pkg) async {
    if (pkg.manifest.isEmpty) return;
    final body = {
      ...MiniAppInstallation(
        id: '',
        appId: pkg.id,
        title: pkg.title,
        role: pkg.manifest.role,
        manifest: pkg.manifest,
        codeHash: pkg.codeHash,
        permissions: pkg.permissions,
        status: 'installed',
        providerAppId: pkg.manifest.providerAppId,
        updatedAt: '',
      ).toRow(),
      'owner_id': auth.userId,
    };
    await auth.rest(
      'POST',
      'miniapp_installations?on_conflict=owner_id,app_id',
      body: body,
      prefer: 'resolution=merge-duplicates,return=representation',
    );
  }

  Future<MiniAppInstallation?> fetchInstallation(String appId) async {
    final res = await auth.rest(
      'GET',
      'miniapp_installations?app_id=eq.${Uri.encodeQueryComponent(appId)}&select=*&limit=1',
    );
    if (res is! List || res.isEmpty) return null;
    return MiniAppInstallation.fromRow(
        Map<String, dynamic>.from(res.first as Map));
  }

  Future<List<MiniAppInstallation>> fetchInstallations() async {
    final res = await auth.rest(
      'GET',
      'miniapp_installations?select=*&order=updated_at.desc',
    );
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) MiniAppInstallation.fromRow(Map<String, dynamic>.from(r)),
    ];
  }

  /// Ask the server to mark the installation as deleting and enqueue the
  /// manifest-owned ma_* tables/functions for the owner's web AI.  Returns the
  /// cleanup queue id or null when the RPC is not available (old DB).
  Future<String?> requestCleanup(String appId) async {
    final res = await auth.rest(
      'POST',
      'rpc/miniapp_request_delete',
      body: {'p_app_id': appId},
    );
    if (res is String && res.trim().isNotEmpty) return res.trim();
    return null;
  }

  Future<List<MiniAppCleanupRequest>> fetchCleanupQueue(
      {String? status}) async {
    final filter =
        status == null ? '' : '&status=eq.${Uri.encodeQueryComponent(status)}';
    final res = await auth.rest(
      'GET',
      'miniapp_cleanup_queue?select=*$filter&order=requested_at.desc',
    );
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map)
          MiniAppCleanupRequest.fromRow(Map<String, dynamic>.from(r)),
    ];
  }

  Future<void> markCleanupDone(String queueId, {String? error}) async {
    await auth.rest(
      'POST',
      'rpc/miniapp_cleanup_done',
      body: {'p_id': queueId, 'p_error': error},
    );
  }

  /// Export the miniapp's own JSON state and every table listed in its
  /// manifest as one JSON map.  Export is an owner-session read, so RLS
  /// applies.  A missing/unreadable owned table aborts the export instead of
  /// producing a silently incomplete archive.
  Future<Map<String, dynamic>> exportAppData(MiniAppPackage pkg) async {
    final tables = <String, dynamic>{};
    // Supabase/PostgREST может ограничивать один ответ (например, 1000 строк
    // в локальном стеке), поэтому экспорт идёт страницами, пока таблица не
    // закончится.  Это чтение владельца — RLS действует на каждой странице.
    const pageSize = 1000;
    for (final table in pkg.manifest.ownedTables) {
      final rows = <dynamic>[];
      var offset = 0;
      while (true) {
        final page = await auth.rest(
          'GET',
          '$table?select=*&limit=$pageSize&offset=$offset',
        );
        if (page is! List) {
          throw Exception('Экспорт $table: неожиданный ответ сервера');
        }
        rows.addAll(page);
        if (page.length < pageSize) break;
        offset += pageSize;
      }
      tables[table] = rows;
    }
    return {
      'format': 'nexus-miniapp-export/1',
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'app': {
        'id': pkg.id,
        'title': pkg.title,
        'version': pkg.version,
        'code_hash': pkg.codeHash,
        'manifest': pkg.manifest.toJson(),
        'permissions': pkg.permissions.toJson(),
      },
      'data': pkg.data,
      'tables': tables,
    };
  }

  /// Store/refresh the personal `miniapps` row for an app installed from the
  /// public library.  The row is needed so `Nexus.loadState/saveState` and
  /// `pullState` have a personal data cell; existing data/rev are never
  /// overwritten by a library update.
  Future<void> saveLibraryPackage(MiniAppPackage pkg) async {
    final id = _id(pkg.id);
    final existing = await auth.rest(
      'GET',
      'miniapps?id=eq.$id&select=id&limit=1',
    );
    if (existing is List && existing.isNotEmpty) {
      await auth.rest(
        'PATCH',
        'miniapps?id=eq.$id',
        body: {
          'title': pkg.title,
          'icon': pkg.icon,
          'description': pkg.description,
          'version': pkg.version,
          'code': pkg.code,
          'permissions': pkg.permissions.toJson(),
          'manifest': pkg.manifest.toJson(),
        },
        prefer: 'return=representation',
      );
      return;
    }
    await auth.rest(
      'POST',
      'miniapps',
      body: {
        'id': pkg.id,
        'owner_id': auth.userId,
        'title': pkg.title,
        'icon': pkg.icon,
        'description': pkg.description,
        'version': pkg.version,
        'code': pkg.code,
        'permissions': pkg.permissions.toJson(),
        'manifest': pkg.manifest.toJson(),
        'data': const <String, dynamic>{},
        'rev': 1,
      },
      prefer: 'return=representation',
    );
  }

  /// Свежая ячейка `data` + `rev` строки (null — нет входа/строки).
  Future<({Map<String, dynamic> data, int rev})?> pullData(String id) async {
    if (!available) return null;
    final res = await auth.rest(
        'GET', 'miniapps?id=eq.${_id(id)}&select=data,rev&limit=1');
    final rows = (res as List? ?? const []);
    if (rows.isEmpty) return null;
    final row = Map<String, dynamic>.from(rows.first as Map);
    return (data: _asMap(row['data']), rev: _int(row['rev']));
  }

  /// Оптимистичная запись: `PATCH ... rev=eq.<старый>`. Если строку уже
  /// изменили (0 строк в ответе) — возвращаем конфликт со свежими данными.
  Future<MiniAppSaveResult> saveData(
      String id, Map<String, dynamic> data, int rev) async {
    final res = await auth.rest(
      'PATCH',
      'miniapps?id=eq.${_id(id)}&rev=eq.$rev',
      body: {'data': data, 'rev': rev + 1},
      prefer: 'return=representation',
    );
    if (res is List && res.isNotEmpty) {
      return MiniAppSaveResult(ok: true, rev: rev + 1);
    }
    final fresh = await pullData(id);
    if (fresh == null) {
      return MiniAppSaveResult(
          ok: false, rev: rev, conflict: true, data: const {});
    }
    return MiniAppSaveResult(
        ok: false, rev: fresh.rev, conflict: true, data: fresh.data);
  }

  Future<dynamic> select(String table, String query) async {
    final q = query.trim().replaceFirst(RegExp(r'^\?'), '');
    return auth.rest('GET', q.isEmpty ? '$table?select=*' : '$table?$q');
  }

  Future<dynamic> rpc(String name, Map<String, dynamic> params) async =>
      auth.rest('POST', 'rpc/$name', body: params);

  Future<dynamic> insert(String table, dynamic row) async => auth.rest(
        'POST',
        table,
        body: row,
        prefer: 'return=representation',
      );

  Future<dynamic> update(
      String table, Map<String, dynamic> patch, String query) async {
    final q = query.trim().replaceFirst(RegExp(r'^\?'), '');
    if (q.isEmpty) throw Exception('update: не задан фильтр (query)');
    return auth.rest(
      'PATCH',
      '$table?$q',
      body: patch,
      prefer: 'return=representation',
    );
  }

  /// Загрузить файл в приватный временный бакет Storage (от имени
  /// вошедшего пользователя — работают политики storage.objects).
  /// Возвращает `{bucket, path}`; [path] — путь внутри бакета.
  Future<Map<String, dynamic>> uploadTempFile({
    required String appId,
    required String name,
    required Uint8List bytes,
    required String contentType,
  }) async {
    final token = await auth.ensureFreshToken();
    if (token == null) throw Exception('Нет входа в личную базу');
    final user = Uri.encodeComponent(auth.userId);
    final app = Uri.encodeComponent(appId);
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final file =
        '${DateTime.now().millisecondsSinceEpoch}_${safe.isEmpty ? 'file' : safe}';
    final path = '$user/$app/${Uri.encodeComponent(file)}';
    final uri = Uri.parse('${auth.url}/storage/v1/object/$tempBucket/$path');
    final client = clientFactory();
    try {
      final req = http.Request('POST', uri)
        ..headers.addAll({
          'apikey': auth.anonKey,
          'Authorization': 'Bearer $token',
          'Content-Type': contentType,
          'x-upsert': 'false',
        })
        ..bodyBytes = bytes;
      final res = await http.Response.fromStream(
          await client.send(req).timeout(const Duration(seconds: 30)));
      if (res.statusCode >= 400) {
        throw Exception(
            'Storage ответил ${res.statusCode}: ${utf8.decode(res.bodyBytes, allowMalformed: true)}');
      }
      return {'bucket': tempBucket, 'path': path, 'size': bytes.length};
    } finally {
      client.close();
    }
  }

  /// Удалить временные файлы мини-приложения из Storage (лучший-effort:
  /// ошибки не мешают закрытию приложения). Только пути, которые вернул
  /// [uploadTempFile] в этой сессии.
  Future<void> deleteTempFiles(List<String> paths) async {
    if (paths.isEmpty || !available) return;
    final token = await auth.ensureFreshToken();
    if (token == null) return;
    final client = clientFactory();
    try {
      for (final path in paths) {
        try {
          final uri =
              Uri.parse('${auth.url}/storage/v1/object/$tempBucket/$path');
          final req = http.Request('DELETE', uri)
            ..headers.addAll({
              'apikey': auth.anonKey,
              'Authorization': 'Bearer $token',
            });
          final res =
              await client.send(req).timeout(const Duration(seconds: 15));
          await res.stream.drain<void>();
        } catch (_) {}
      }
    } finally {
      client.close();
    }
  }

  static int _int(dynamic v, [int fallback = 1]) =>
      v is int ? v : (int.tryParse('$v') ?? fallback);

  static Map<String, dynamic> _asMap(dynamic raw) {
    dynamic j = raw;
    if (j is String && j.trim().isNotEmpty) {
      try {
        j = jsonDecode(j);
      } catch (_) {
        j = null;
      }
    }
    return <String, dynamic>{
      if (j is Map)
        for (final e in j.entries) '${e.key}': e.value
    };
  }
}
