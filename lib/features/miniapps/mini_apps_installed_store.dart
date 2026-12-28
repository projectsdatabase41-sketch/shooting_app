import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../services/local_db_service.dart';
import 'mini_app_package.dart';

/// Локально установленные мини-приложения (таблица `miniapps_installed`,
/// создаётся в `LocalDbService` — на уже существующих базах тоже).
///
/// Здесь лежит скачанная из Supabase строка `miniapps`: `code` (для работы
/// без сети), метаданные и последняя известная ячейка `data` с её `rev`.
/// Обновление из настроек перезаписывает только `code`/метаданные/
/// `permissions`, но НЕ `data`/`rev` — данные, уже лежащие на устройстве
/// (в том числе несохранённые в облако), не теряются.
class MiniAppsInstalledStore extends ChangeNotifier {
  final LocalDbService db;
  MiniAppsInstalledStore(this.db);

  static const _t = 'miniapps_installed';

  List<MiniAppPackage> list() {
    final rows = db.db.select('SELECT * FROM $_t ORDER BY installed_at DESC');
    return [for (final r in rows) MiniAppPackage.fromRow(_rowMap(r))];
  }

  MiniAppPackage? byId(String id) {
    final rows = db.db.select('SELECT * FROM $_t WHERE id = ? LIMIT 1', [id]);
    if (rows.isEmpty) return null;
    return MiniAppPackage.fromRow(_rowMap(rows.first));
  }

  Map<String, dynamic> _rowMap(dynamic r) => {
        'id': r['id'],
        'title': r['title'],
        'icon': r['icon'],
        'description': r['description'],
        'version': r['version'],
        'updated_at': r['updated_at'],
        'code_hash': r['code_hash'],
        'code': r['code'],
        'permissions': r['permissions'],
        'manifest': r['manifest'],
        'data': r['data'],
        'rev': r['rev'],
        'pending': r['pending'],
      };

  /// Первая установка или обновление кода. При обновлении данные и `rev`
  /// остаются локальными: `ON CONFLICT` их не трогает.
  void install(MiniAppPackage pkg) {
    db.db.execute(
      'INSERT INTO $_t (id, title, icon, description, version, updated_at, code_hash, code, '
      'permissions, manifest, data, rev, pending, installed_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, datetime(\'now\')) '
      'ON CONFLICT(id) DO UPDATE SET '
      'title = excluded.title, icon = excluded.icon, description = excluded.description, '
      'version = excluded.version, '
      'updated_at = excluded.updated_at, code_hash = excluded.code_hash, '
      'code = excluded.code, permissions = excluded.permissions, manifest = excluded.manifest',
      [
        pkg.id,
        pkg.title,
        pkg.icon,
        pkg.description,
        pkg.version,
        pkg.updatedAt,
        pkg.codeHash,
        pkg.code,
        pkg.permissions.encode(),
        jsonEncode(pkg.manifest.toJson()),
        jsonEncode(pkg.data),
        pkg.rev,
      ],
    );
    notifyListeners();
  }

  /// Сохранить ячейку `data` локально. [pending] = true, если в базу ещё не
  /// доехало (нет сети / ошибка).
  void saveData(String id, Map<String, dynamic> data, int rev,
      {bool pending = false}) {
    db.db.execute(
      'UPDATE $_t SET data = ?, rev = ?, pending = ? WHERE id = ?',
      [jsonEncode(data), rev, pending ? 1 : 0, id],
    );
    notifyListeners();
  }

  void delete(String id) {
    db.db.execute('DELETE FROM $_t WHERE id = ?', [id]);
    notifyListeners();
  }
}
