import 'dart:convert';

import '../../logic/friendly_error.dart';
import 'mini_app_package.dart';
import 'mini_apps_cloud.dart';
import 'mini_apps_installed_store.dart';

/// Мост между HTML мини-приложения и приложением.
///
/// JS вызывает `window.Nexus.*` (шим внедряется WebView), шим дергает
/// обработчик `NexusBridge` с парой (method, payload), а этот класс
/// выполняет операцию и возвращает JSON-совместимый результат. Ошибки
/// возвращаются как `{'__bridgeError': '...'}` — шим превращает их в
/// отклонённый Promise.
class MiniAppBridgeHost {
  final MiniAppsInstalledStore store;
  final MiniAppsCloud cloud;
  final String appId;
  final Map<String, String> theme;
  final void Function(String message) onToast;
  final void Function() onClose;

  MiniAppBridgeHost({
    required this.store,
    required this.cloud,
    required this.appId,
    required this.theme,
    required this.onToast,
    required this.onClose,
  });

  static final _nameRe = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

  Future<Object?> handle(String method, dynamic payload) async {
    final args = <String, dynamic>{
      if (payload is Map)
        for (final e in payload.entries) '${e.key}': e.value
    };
    try {
      switch (method) {
        case 'getApp':
          final app = _require();
          return {'id': app.id, 'title': app.title, 'version': app.version};
        case 'loadState':
          final app = _require();
          return {
            'data': app.data,
            'rev': app.rev,
            'pending': app.pendingSync,
          };
        case 'pullState':
          return await _pullState();
        case 'saveState':
          return await _saveState(args);
        case 'select':
          return await _select(args);
        case 'insert':
          return await _insert(args);
        case 'update':
          return await _update(args);
        case 'rpc':
          return await _rpc(args);
        case 'theme':
          return {'theme': theme};
        case 'toast':
          final msg = '${args['message'] ?? ''}'.trim();
          if (msg.isNotEmpty) onToast(msg);
          return {'ok': true};
        case 'close':
          onClose();
          return {'ok': true};
        default:
          return {'__bridgeError': 'Неизвестный метод моста: $method'};
      }
    } catch (e) {
      return {'__bridgeError': friendlyError(e).replaceAll(RegExp(r'\s+'), ' ').trim()};
    }
  }

  MiniAppPackage _require() {
    final app = store.byId(appId);
    if (app == null) throw Exception('Мини-приложение не установлено');
    return app;
  }

  Future<Map<String, dynamic>> _pullState() async {
    final local = _require();
    if (!cloud.available) {
      return {
        'data': local.data,
        'rev': local.rev,
        'pending': local.pendingSync,
        'offline': true,
      };
    }
    try {
      final remote = await cloud.pullData(appId);
      if (remote == null) {
        return {'data': local.data, 'rev': local.rev, 'pending': local.pendingSync};
      }
      // Есть несохранённое в облако локальное изменение — сначала пробуем
      // дожать его поверх актуального rev сервера.
      if (local.pendingSync) {
        final r = await cloud.saveData(appId, local.data, remote.rev);
        if (r.ok) {
          store.saveData(appId, local.data, r.rev);
          return {'data': local.data, 'rev': r.rev, 'pending': false};
        }
        final d = r.data ?? const <String, dynamic>{};
        store.saveData(appId, d, r.rev);
        return {'data': d, 'rev': r.rev, 'conflict': true};
      }
      if (remote.rev != local.rev) {
        store.saveData(appId, remote.data, remote.rev);
        return {'data': remote.data, 'rev': remote.rev};
      }
      return {'data': local.data, 'rev': local.rev};
    } catch (_) {
      return {
        'data': local.data,
        'rev': local.rev,
        'pending': local.pendingSync,
        'offline': true,
      };
    }
  }

  Future<Map<String, dynamic>> _saveState(Map<String, dynamic> args) async {
    final local = _require();
    final rawData = args['data'];
    if (rawData is! Map) {
      return {'__bridgeError': 'saveState: data должен быть объектом'};
    }
    // Прогоняем через JSON, чтобы в SQLite/Postgres ушли только
    // JSON-совместимые значения (и не остались ссылки на объекты WebView).
    final data = Map<String, dynamic>.from(
        jsonDecode(jsonEncode(rawData)) as Map);
    final revArg = args['rev'];
    final rev = revArg is int ? revArg : (int.tryParse('$revArg') ?? local.rev);
    final nextRev = rev + 1;

    if (!cloud.available) {
      store.saveData(appId, data, nextRev, pending: true);
      return {'ok': true, 'rev': nextRev, 'pending': true, 'offline': true};
    }
    try {
      final r = await cloud.saveData(appId, data, rev);
      if (r.ok) {
        store.saveData(appId, data, r.rev);
        return {'ok': true, 'rev': r.rev, 'pending': false};
      }
      final d = r.data ?? const <String, dynamic>{};
      store.saveData(appId, d, r.rev);
      return {'ok': false, 'conflict': true, 'rev': r.rev, 'data': d};
    } catch (_) {
      store.saveData(appId, data, nextRev, pending: true);
      return {'ok': true, 'rev': nextRev, 'pending': true, 'offline': true};
    }
  }

  void _checkTable(String table, {required bool write}) {
    if (!_nameRe.hasMatch(table)) {
      throw Exception('Недопустимое имя таблицы: $table');
    }
    final p = _require().permissions;
    final allowed = write ? p.canWrite(table) : p.canRead(table);
    if (!allowed) {
      throw Exception(write
          ? 'Нет разрешения на запись в таблицу $table (permissions.write)'
          : 'Нет разрешения на чтение таблицы $table (permissions.tables)');
    }
  }

  Future<Map<String, dynamic>> _select(Map<String, dynamic> args) async {
    final table = '${args['table'] ?? ''}'.trim();
    _checkTable(table, write: false);
    final rows = await cloud.select(table, '${args['query'] ?? ''}');
    return {'rows': rows is List ? rows : const []};
  }

  Future<Map<String, dynamic>> _insert(Map<String, dynamic> args) async {
    final table = '${args['table'] ?? ''}'.trim();
    _checkTable(table, write: true);
    final row = args['row'];
    if (row is! Map && row is! List) {
      return {'__bridgeError': 'insert: row должен быть объектом или списком'};
    }
    final rows = await cloud.insert(table, row);
    return {'rows': rows is List ? rows : const []};
  }

  Future<Map<String, dynamic>> _update(Map<String, dynamic> args) async {
    final table = '${args['table'] ?? ''}'.trim();
    _checkTable(table, write: true);
    final patch = args['patch'];
    if (patch is! Map) {
      return {'__bridgeError': 'update: patch должен быть объектом'};
    }
    final query = '${args['query'] ?? ''}'.trim();
    if (query.isEmpty || query == '?') {
      return {'__bridgeError': 'update: не задан фильтр (query)'};
    }
    final rows =
        await cloud.update(table, Map<String, dynamic>.from(patch), query);
    return {'rows': rows is List ? rows : const []};
  }

  Future<Map<String, dynamic>> _rpc(Map<String, dynamic> args) async {
    final name = '${args['name'] ?? ''}'.trim();
    if (!_nameRe.hasMatch(name)) {
      throw Exception('Недопустимое имя функции: $name');
    }
    if (!_require().permissions.canRpc(name)) {
      throw Exception('Нет разрешения на вызов $name (permissions.rpc)');
    }
    final params = args['params'];
    final result = await cloud.rpc(
        name, params is Map ? Map<String, dynamic>.from(params) : {});
    return {'result': result};
  }
}

/// CSS-переменные темы приложения, которые получает HTML мини-приложения.
Map<String, String> miniAppCssVars({
  required String background,
  required String surface,
  required String surface2,
  required String text,
  required String muted,
  required String primary,
  required String onPrimary,
  required String border,
  required String error,
}) =>
    {
      '--nexus-bg': background,
      '--nexus-surface': surface,
      '--nexus-surface-2': surface2,
      '--nexus-text': text,
      '--nexus-muted': muted,
      '--nexus-primary': primary,
      '--nexus-on-primary': onPrimary,
      '--nexus-border': border,
      '--nexus-error': error,
      '--nexus-radius': '16px',
    };

const _csp =
    "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; "
    "style-src 'unsafe-inline'; img-src data: blob:; font-src data:; "
    "media-src data: blob:; connect-src 'none'; form-action 'none'; "
    "base-uri 'none'";

/// Готовит HTML к показу в WebView: добавляет Content-Security-Policy
/// (никаких внешних сетевых запросов — только мост) и CSS-переменные темы
/// приложения в `:root`.
String buildMiniAppDocument(String raw, Map<String, String> cssVars) {
  const cspMeta =
      '<meta http-equiv="Content-Security-Policy" content="$_csp">';
  final vars = cssVars.entries
      .map((e) => '${e.key}:${e.value}')
      .join(';');
  final theme = '<style id="nexus-theme">:root{$vars}</style>';
  final inject = '$cspMeta$theme';

  final html = raw;
  final head = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(html);
  if (head != null) {
    return html.replaceRange(head.end, head.end, inject);
  }
  final htmlTag = RegExp(r'<html\b[^>]*>', caseSensitive: false).firstMatch(html);
  if (htmlTag != null) {
    return html.replaceRange(htmlTag.end, htmlTag.end, '<head>$inject</head>');
  }
  return '<!DOCTYPE html><html><head>$inject</head><body>$html</body></html>';
}

/// JS-шим `window.Nexus`, внедряемый в WebView до кода мини-приложения.
const miniAppBridgeShim = r'''
(function () {
  if (window.Nexus && window.Nexus.__installed) return;
  function bridgeReady() {
    return new Promise(function (resolve) {
      function has() {
        return !!(window.flutter_inappwebview &&
                  window.flutter_inappwebview.callHandler);
      }
      if (has()) { resolve(); return; }
      var done = false;
      var timer = setInterval(function () { if (has()) finish(); }, 25);
      function finish() {
        if (done) return;
        done = true;
        clearInterval(timer);
        resolve();
      }
      window.addEventListener('flutter-inappwebview-ready', finish, { once: true });
      setTimeout(finish, 6000);
    });
  }
  function call(method, payload) {
    return bridgeReady().then(function () {
      return window.flutter_inappwebview.callHandler('NexusBridge', method, payload || {});
    }).then(function (res) {
      if (res && typeof res === 'object' && res.__bridgeError) {
        throw new Error(String(res.__bridgeError));
      }
      return res;
    });
  }
  window.Nexus = {
    __installed: true,
    invoke: call,
    getApp: function () { return call('getApp', {}); },
    loadState: function () { return call('loadState', {}); },
    pullState: function () { return call('pullState', {}); },
    saveState: function (data, rev) { return call('saveState', { data: data, rev: rev }); },
    select: function (table, query) { return call('select', { table: table, query: query || '' }); },
    insert: function (table, row) { return call('insert', { table: table, row: row }); },
    update: function (table, patch, query) { return call('update', { table: table, patch: patch, query: query || '' }); },
    rpc: function (name, params) { return call('rpc', { name: name, params: params || {} }); },
    theme: function () { return call('theme', {}); },
    toast: function (message) { return call('toast', { message: String(message == null ? '' : message) }); },
    close: function () { return call('close', {}); }
  };
})();
''';
