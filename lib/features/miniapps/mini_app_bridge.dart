import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../logic/friendly_error.dart';
import 'mini_app_device.dart';
import 'mini_app_package.dart';
import 'mini_app_partner.dart';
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

  /// Устройство (датчики, файлы, микрофон); подменяется в тестах.
  final MiniAppDeviceServices device;

  /// HTTP-клиент для `Nexus.fetch`; подменяется в тестах.
  http.Client Function() clientFactory;

  /// Пути во временном бакете Storage, загруженные этим мини-приложением в
  /// текущей сессии. Удаляются при закрытии (см. [dispose]).
  final List<String> _tempUploads = [];
  bool _disposed = false;

  MiniAppBridgeHost({
    required this.store,
    required this.cloud,
    required this.appId,
    required this.theme,
    required this.onToast,
    required this.onClose,
    MiniAppDeviceServices? device,
    http.Client Function()? clientFactory,
  })  : device = device ?? MiniAppDeviceServices(),
        clientFactory = clientFactory ?? http.Client.new;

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
        case 'partner':
          return await _partner(args);
        case 'fetch':
          return await _fetch(args);
        case 'openUrl':
          return await _openUrl(args);
        case 'pickImage':
          return await _pickImage(args);
        case 'pickFile':
          return await _pickFile(args);
        case 'uploadFile':
          return await _uploadFile(args);
        case 'startRecording':
          return await _startRecording(args);
        case 'stopRecording':
          return await _stopRecording();
        case 'transcribe':
          return await _transcribe(args);
        case 'motion':
          return _motion();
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
      return {
        '__bridgeError': friendlyError(e).replaceAll(RegExp(r'\s+'), ' ').trim()
      };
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
        return {
          'data': local.data,
          'rev': local.rev,
          'pending': local.pendingSync
        };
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
    final data =
        Map<String, dynamic>.from(jsonDecode(jsonEncode(rawData)) as Map);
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

  /// Scoped call to a provider RPC through a locally imported
  /// `nexus-partner:` link.  The token never reaches the mini-app HTML; the
  /// app only names a local connection id (permissions.partners) and a method.
  Future<Map<String, dynamic>> _partner(Map<String, dynamic> args) async {
    final p = _require().permissions;
    final connection = '${args['connection'] ?? ''}'.trim();
    if (connection.isEmpty) throw Exception('partner: не указано подключение');
    if (!p.canPartner(connection)) {
      throw Exception(
          'Нет разрешения на подключение $connection (permissions.partners)');
    }
    final method = '${args['method'] ?? ''}'.trim();
    final paramsRaw = args['params'];
    final params = <String, dynamic>{
      if (paramsRaw is Map)
        for (final e in paramsRaw.entries) '${e.key}': e.value
    }..remove('p_token'); // the app must never override the capability token
    final link = MiniAppPartnerVault(store.db).byId(connection);
    if (link == null)
      throw Exception('Подключение партнёра не найдено: $connection');
    final result = await MiniAppPartnerClient(clientFactory: clientFactory)
        .call(link: link, method: method, params: params);
    return {'result': result};
  }

  // ------------------------------------------------------------ интернет

  static const _fetchMaxBytes = 3 * 1024 * 1024;
  static const _fetchMethods = {
    'GET',
    'POST',
    'PUT',
    'PATCH',
    'DELETE',
    'HEAD'
  };

  Uri _checkedUrl(Object? raw, MiniAppPermissions p, {required String what}) {
    final s = '${raw ?? ''}'.trim();
    final uri = Uri.tryParse(s);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw Exception('$what: нужен https-адрес');
    }
    if (uri.userInfo.isNotEmpty) {
      throw Exception('$what: адрес с логином/паролем не поддерживается');
    }
    if (!p.allowsHost(uri.host)) {
      throw Exception(
          '$what: нет разрешения на доступ к ${uri.host} (permissions.hosts)');
    }
    return uri;
  }

  Future<Map<String, dynamic>> _fetch(Map<String, dynamic> args) async {
    final p = _require().permissions;
    final uri = _checkedUrl(args['url'], p, what: 'fetch');
    final method = '${args['method'] ?? 'GET'}'.trim().toUpperCase();
    if (!_fetchMethods.contains(method)) {
      throw Exception('fetch: метод $method не поддерживается');
    }
    final headers = <String, String>{};
    if (args['headers'] is Map) {
      for (final e in (args['headers'] as Map).entries) {
        headers['${e.key}'] = '${e.value}';
      }
    }
    // Заголовки, которые нельзя задавать из JS (иначе ломается запрос
    // или подменяется авторизация хоста).
    headers.removeWhere((k, _) {
      final l = k.toLowerCase();
      return l == 'host' || l == 'content-length' || l == 'connection';
    });
    final rawBody = args['body'];
    final body = rawBody == null
        ? null
        : (rawBody is String ? rawBody : jsonEncode(rawBody));
    final timeoutSec = _intOf(args['timeoutSec'], 20).clamp(1, 30);
    final timeout = Duration(seconds: timeoutSec);
    final client = clientFactory();
    try {
      var currentUri = uri;
      var currentMethod = method;
      var currentBody = body;
      for (var redirect = 0; redirect <= 3; redirect++) {
        final req = http.Request(currentMethod, currentUri)
          ..headers.addAll(headers)
          ..followRedirects = false;
        if (currentBody != null) req.body = currentBody;
        final streamed = await client.send(req).timeout(timeout);
        final code = streamed.statusCode;
        if (code == 301 ||
            code == 302 ||
            code == 303 ||
            code == 307 ||
            code == 308) {
          final loc = streamed.headers['location'];
          await streamed.stream.drain<void>();
          if (loc == null) throw Exception('fetch: редирект без адреса');
          final next = currentUri.resolve(loc);
          if (next.scheme != 'https' || !p.allowsHost(next.host)) {
            throw Exception(
                'fetch: редирект на неразрешённый адрес ${next.host}');
          }
          if (code == 303 ||
              ((code == 301 || code == 302) && currentMethod == 'POST')) {
            currentMethod = 'GET';
            currentBody = null;
          }
          currentUri = next;
          continue;
        }
        final bytes = await streamed.stream.toBytes().timeout(timeout);
        if (bytes.length > _fetchMaxBytes) {
          throw Exception('fetch: ответ больше 3 МБ');
        }
        final outHeaders = <String, String>{
          for (final e in streamed.headers.entries) e.key: e.value
        };
        final out = <String, dynamic>{
          'status': code,
          'headers': outHeaders,
        };
        try {
          out['body'] = utf8.decode(bytes);
        } catch (_) {
          out['bodyBase64'] = base64Encode(bytes);
        }
        return out;
      }
      throw Exception('fetch: слишком много редиректов');
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> _openUrl(Map<String, dynamic> args) async {
    final p = _require().permissions;
    final uri = _checkedUrl(args['url'], p, what: 'openUrl');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) throw Exception('openUrl: не удалось открыть ссылку');
    return {'ok': true};
  }

  // -------------------------------------------------------------- файлы

  Future<Map<String, dynamic>> _pickImage(Map<String, dynamic> args) async {
    final p = _require().permissions;
    final camera = '${args['source'] ?? 'gallery'}'.trim() == 'camera';
    if (camera && !p.hasFile('camera')) {
      throw Exception('Нет разрешения на камеру (permissions.files: "camera")');
    }
    if (!camera && !p.hasFile('image')) {
      throw Exception(
          'Нет разрешения на выбор фото (permissions.files: "image")');
    }
    final maxSize = _intOf(args['maxSize'], 1600).clamp(256, 4096);
    final quality = _intOf(args['quality'], 80).clamp(30, 100);
    return await device.pickImage(
        camera: camera, maxSize: maxSize, quality: quality);
  }

  Future<Map<String, dynamic>> _pickFile(Map<String, dynamic> args) async {
    final p = _require().permissions;
    if (!p.hasFile('document')) {
      throw Exception(
          'Нет разрешения на выбор файла (permissions.files: "document")');
    }
    final raw = args['extensions'];
    final exts = <String>[
      if (raw is List)
        for (final e in raw)
          if ('$e'.trim().isNotEmpty) '$e'.trim()
    ];
    return await device.pickFile(extensions: exts);
  }

  /// Разбирает data-URL `data:<mime>;base64,<...>` в байты и MIME.
  static ({List<int> bytes, String mime}) _decodeDataUrl(String dataUrl) {
    final m = RegExp(r'^data:([^;,]*)(;base64)?,(.*)$', dotAll: true)
        .firstMatch(dataUrl.trim());
    if (m == null || m.group(2) == null) {
      throw Exception('dataUrl должен быть вида data:<mime>;base64,<данные>');
    }
    final mime = (m.group(1) ?? '').trim().isEmpty
        ? 'application/octet-stream'
        : m.group(1)!.trim();
    try {
      return (
        bytes: base64Decode(m.group(3)!.replaceAll(RegExp(r'\s+'), '')),
        mime: mime,
      );
    } catch (_) {
      throw Exception('dataUrl: некорректные base64-данные');
    }
  }

  Future<Map<String, dynamic>> _uploadFile(Map<String, dynamic> args) async {
    final p = _require().permissions;
    if (!p.storage) {
      throw Exception(
          'Нет разрешения на загрузку в хранилище (permissions.storage: true)');
    }
    if (!cloud.available) throw Exception('Нет входа в личную базу');
    final name = '${args['name'] ?? 'file'}';
    final dataUrl = '${args['dataUrl'] ?? ''}';
    final decoded = _decodeDataUrl(dataUrl);
    if (decoded.bytes.length > 5 * 1024 * 1024) {
      throw Exception('Файл больше 5 МБ');
    }
    final mimeArg = '${args['mime'] ?? ''}'.trim();
    final res = await cloud.uploadTempFile(
      appId: appId,
      name: name,
      bytes: Uint8List.fromList(decoded.bytes),
      contentType: mimeArg.isNotEmpty ? mimeArg : decoded.mime,
    );
    _tempUploads.add('${res['path']}');
    return res;
  }

  // ------------------------------------------------------------- микрофон

  Future<Map<String, dynamic>> _startRecording(
      Map<String, dynamic> args) async {
    if (!_require().permissions.mic) {
      throw Exception('Нет разрешения на микрофон (permissions.mic: true)');
    }
    final maxSeconds = _intOf(args['maxSeconds'], 30).clamp(3, 60);
    return await device.startRecording(maxSeconds: maxSeconds);
  }

  Future<Map<String, dynamic>> _stopRecording() async {
    if (!_require().permissions.mic) {
      throw Exception('Нет разрешения на микрофон (permissions.mic: true)');
    }
    return await device.stopRecording();
  }

  Future<Map<String, dynamic>> _transcribe(Map<String, dynamic> args) async {
    if (!_require().permissions.mic) {
      throw Exception('Нет разрешения на микрофон (permissions.mic: true)');
    }
    final seconds = _intOf(args['seconds'], 8).clamp(2, 30);
    return await device.transcribe(seconds: seconds);
  }

  // -------------------------------------------------------------- датчики

  Map<String, dynamic> _motion() {
    final p = _require().permissions;
    final accel = p.hasSensor('accel');
    final gyro = p.hasSensor('gyro');
    if (!accel && !gyro) {
      throw Exception(
          'Нет разрешения на датчики (permissions.sensors: "accel", "gyro")');
    }
    device.startSensors(accel: accel, gyro: gyro);
    final m = device.motion();
    return {
      'accel': accel ? m['accel'] : null,
      'gyro': gyro ? m['gyro'] : null,
      't': m['t'],
    };
  }

  static int _intOf(Object? v, int fallback) =>
      v is int ? v : (int.tryParse('$v') ?? fallback);

  /// Закрытие мини-приложения: остановить датчики/запись/распознавание и
  /// удалить из Storage временные файлы, загруженные в этой сессии.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      unawaited(device.dispose().catchError((_) {}));
    } catch (_) {}
    final uploads = List<String>.from(_tempUploads);
    _tempUploads.clear();
    if (uploads.isNotEmpty) {
      try {
        unawaited(cloud.deleteTempFiles(uploads).catchError((_) {}));
      } catch (_) {}
    }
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

const _csp = "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; "
    "style-src 'unsafe-inline'; img-src data: blob:; font-src data:; "
    "media-src data: blob:; connect-src 'none'; form-action 'none'; "
    "base-uri 'none'";

/// Готовит HTML к показу в WebView: добавляет Content-Security-Policy
/// (никаких внешних сетевых запросов — только мост) и CSS-переменные темы
/// приложения в `:root`.
String buildMiniAppDocument(String raw, Map<String, String> cssVars) {
  const cspMeta = '<meta http-equiv="Content-Security-Policy" content="$_csp">';
  final vars = cssVars.entries.map((e) => '${e.key}:${e.value}').join(';');
  final theme = '<style id="nexus-theme">:root{$vars}</style>';
  final inject = '$cspMeta$theme';

  final html = raw;
  final head = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(html);
  if (head != null) {
    return html.replaceRange(head.end, head.end, inject);
  }
  final htmlTag =
      RegExp(r'<html\b[^>]*>', caseSensitive: false).firstMatch(html);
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
    partner: function (connection, method, params) { return call('partner', { connection: connection, method: method, params: params || {} }); },
    fetch: function (url, options) {
      options = options || {};
      return call('fetch', {
        url: url,
        method: options.method || 'GET',
        headers: options.headers || {},
        body: options.body === undefined ? null : options.body,
        timeoutSec: options.timeoutSec || 20
      });
    },
    openUrl: function (url) { return call('openUrl', { url: url }); },
    pickImage: function (options) {
      options = options || {};
      return call('pickImage', {
        source: options.source || 'gallery',
        maxSize: options.maxSize || 1600,
        quality: options.quality || 80
      });
    },
    pickFile: function (options) {
      options = options || {};
      return call('pickFile', { extensions: options.extensions || null });
    },
    uploadFile: function (name, dataUrl, mime) {
      return call('uploadFile', { name: name, dataUrl: dataUrl, mime: mime || '' });
    },
    startRecording: function (options) {
      options = options || {};
      return call('startRecording', { maxSeconds: options.maxSeconds || 30 });
    },
    stopRecording: function () { return call('stopRecording', {}); },
    transcribe: function (options) {
      options = options || {};
      return call('transcribe', { seconds: options.seconds || 8 });
    },
    motion: function () { return call('motion', {}); },
    theme: function () { return call('theme', {}); },
    toast: function (message) { return call('toast', { message: String(message == null ? '' : message) }); },
    close: function () { return call('close', {}); }
  };
})();
''';
