import 'dart:convert';

import '../../services/supabase_auth_service.dart';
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
  MiniAppsCloud(this.auth);

  bool get available => auth.hasBase && auth.isSignedIn;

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
      final res = await auth.rest(
          'GET', 'miniapps?select=id,title,icon,version,code_hash,updated_at&order=updated_at.desc');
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
    final res = await auth.rest(
        'GET', 'miniapps?id=eq.${_id(id)}&select=*&limit=1');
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
      throw Exception('Строка мини-приложения не найдена или нет прав на удаление');
    }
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

  Future<dynamic> update(String table, Map<String, dynamic> patch, String query) async {
    final q = query.trim().replaceFirst(RegExp(r'^\?'), '');
    if (q.isEmpty) throw Exception('update: не задан фильтр (query)');
    return auth.rest(
      'PATCH',
      '$table?$q',
      body: patch,
      prefer: 'return=representation',
    );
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
      if (j is Map) for (final e in j.entries) '${e.key}': e.value
    };
  }
}
