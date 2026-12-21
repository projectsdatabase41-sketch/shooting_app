import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/features/miniapps/mini_app_bridge.dart';
import 'package:shooting_app/features/miniapps/mini_app_device.dart';
import 'package:shooting_app/features/miniapps/mini_app_package.dart';
import 'package:shooting_app/features/miniapps/mini_apps_cloud.dart';
import 'package:shooting_app/features/miniapps/mini_apps_installed_store.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/supabase_auth_service.dart';

class _FakeCloud extends MiniAppsCloud {
  _FakeCloud(SupabaseAuthService auth) : super(auth);

  MiniAppSaveResult? nextSave;
  dynamic nextRpc = 42;
  final uploads = <String>[];
  final deleted = <String>[];

  @override
  Future<Map<String, dynamic>> uploadTempFile({
    required String appId,
    required String name,
    required Uint8List bytes,
    required String contentType,
  }) async {
    uploads.add('$appId|$name|$contentType|${bytes.length}');
    return {
      'bucket': 'miniapp-tmp',
      'path': 'user/$appId/${uploads.length}_$name',
      'size': bytes.length,
    };
  }

  @override
  Future<void> deleteTempFiles(List<String> paths) async {
    deleted.addAll(paths);
  }

  @override
  bool get available => true;

  @override
  Future<dynamic> select(String table, String query) async =>
      [{'table': table, 'query': query}];

  @override
  Future<dynamic> rpc(String name, Map<String, dynamic> params) async => nextRpc;

  @override
  Future<dynamic> insert(String table, dynamic row) async => [row];

  @override
  Future<dynamic> update(String table, Map<String, dynamic> patch, String query) async =>
      [patch];

  @override
  Future<MiniAppSaveResult> saveData(
          String id, Map<String, dynamic> data, int rev) async =>
      nextSave ?? MiniAppSaveResult(ok: true, rev: rev + 1);

  @override
  Future<({Map<String, dynamic> data, int rev})?> pullData(String id) async => null;
}

class _FakeDevice extends MiniAppDeviceServices {
  final calls = <String>[];
  bool disposed = false;

  @override
  void startSensors({bool accel = false, bool gyro = false}) {
    calls.add('sensors:$accel:$gyro');
  }

  @override
  Map<String, dynamic> motion() => {
        'accel': {'x': 1.0, 'y': 2.0, 'z': 3.0},
        'gyro': {'x': 0.1, 'y': 0.2, 'z': 0.3},
        't': 123,
      };

  @override
  Future<Map<String, dynamic>> pickImage({
    required bool camera,
    required int maxSize,
    required int quality,
  }) async {
    calls.add('pickImage:$camera:$maxSize:$quality');
    return {
      'name': 'p.jpg',
      'mime': 'image/jpeg',
      'size': 3,
      'dataUrl': 'data:image/jpeg;base64,AQID',
    };
  }

  @override
  Future<Map<String, dynamic>> pickFile({List<String>? extensions}) async {
    calls.add('pickFile:${extensions?.join(',')}');
    return {
      'name': 'a.txt',
      'mime': 'text/plain',
      'size': 1,
      'dataUrl': 'data:text/plain;base64,QQ==',
    };
  }

  @override
  Future<Map<String, dynamic>> startRecording({int maxSeconds = 30}) async {
    calls.add('startRecording:$maxSeconds');
    return {'ok': true, 'maxSeconds': maxSeconds};
  }

  @override
  Future<Map<String, dynamic>> stopRecording() async {
    calls.add('stopRecording');
    return {
      'name': 'r.m4a',
      'mime': 'audio/mp4',
      'size': 3,
      'seconds': 1,
      'dataUrl': 'data:audio/mp4;base64,AQID',
    };
  }

  @override
  Future<Map<String, dynamic>> transcribe({int seconds = 8}) async {
    calls.add('transcribe:$seconds');
    return {'text': 'привет'};
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

MiniAppPackage _pkg({
  String id = 'app-1',
  String code = '<!DOCTYPE html><html><head></head><body>1</body></html>',
  String permissions = '{}',
  Map<String, dynamic> data = const {},
  int rev = 1,
}) {
  final row = <String, dynamic>{
    'id': id,
    'title': 'Счётчик',
    'icon': 'task',
    'version': 3,
    'code': code,
    'permissions': permissions,
    'data': data,
    'rev': rev,
    'updated_at': '2026-12-20T10:00:00+00:00',
  };
  return MiniAppPackage.fromRow(row);
}

Map<String, dynamic> _m(Object? v) => Map<String, dynamic>.from(v as Map);

void main() {
  test('строка miniapps разбирается: права, данные, хеш кода', () {
    final p = _pkg(
      permissions: '{"tables":["food"],"write":["log"],"rpc":["sum"]}',
      data: {'count': 5},
    );
    expect(p.title, 'Счётчик');
    expect(p.version, 3);
    expect(p.rev, 1);
    expect(p.data['count'], 5);
    expect(p.permissions.canRead('food'), isTrue);
    expect(p.permissions.canRead('log'), isTrue, reason: 'write тоже читается');
    expect(p.permissions.canWrite('food'), isFalse);
    expect(p.permissions.canWrite('log'), isTrue);
    expect(p.permissions.canRpc('sum'), isTrue);
    expect(p.permissions.canRpc('other'), isFalse);
    expect(p.codeHash, MiniAppPackage.hashOf(p.code));
    expect(p.codeHash.length, 32);
  });

  test('пустые/битые permissions и data не ломают разбор', () {
    final p = MiniAppPackage.fromRow({
      'id': 'x',
      'title': '',
      'code': '<b>hi</b>',
      'permissions': 'not json',
      'data': 'oops',
      'version': '2',
      'rev': '7',
    });
    expect(p.title, 'Мини-приложение');
    expect(p.permissions.tables, isEmpty);
    expect(p.data, isEmpty);
    expect(p.version, 2);
    expect(p.rev, 7);
  });

  test('установка и обновление кода не перезаписывают data и rev', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = MiniAppsInstalledStore(db);

    store.install(_pkg(data: {'count': 3}, rev: 4));
    expect(store.list().single.data['count'], 3);

    store.saveData('app-1', {'count': 9}, 5, pending: true);
    final local = store.byId('app-1')!;
    expect(local.data['count'], 9);
    expect(local.pendingSync, isTrue);

    // Вышла новая версия кода: обновляем — код новый, данные/rev прежние.
    final updated = _pkg(
      code: '<!DOCTYPE html><html><head></head><body>v2</body></html>',
      data: {'count': 0},
      rev: 1,
    );
    store.install(updated);
    final after = store.byId('app-1')!;
    expect(after.code, contains('v2'));
    expect(after.codeHash, updated.codeHash);
    expect(after.data['count'], 9, reason: 'локальные данные сохранены');
    expect(after.rev, 5, reason: 'rev локальной записи сохранён');
    expect(after.pendingSync, isTrue);

    store.delete('app-1');
    expect(store.list(), isEmpty);
  });

  test('документ получает CSP и CSS-переменные темы, текст не теряется', () {
    final raw = '<!DOCTYPE html><html><head><style>body{color:red}</style></head>'
        '<body><p>Привет</p></body></html>';
    final out = buildMiniAppDocument(raw, const {
      '--nexus-bg': '#101010',
      '--nexus-radius': '16px',
    });
    expect(out, contains('Content-Security-Policy'));
    expect(out, contains("connect-src 'none'"));
    expect(out, contains(':root{--nexus-bg:#101010;--nexus-radius:16px}'));
    expect(out, contains('<style>body{color:red}</style>'));
    expect(out, contains('<p>Привет</p>'));
    // CSP стоит в head раньше пользовательских стилей.
    expect(out.indexOf('Content-Security-Policy'),
        lessThan(out.indexOf('<style>body{color:red}</style>')));
    // Фрагмент без <head> тоже превращается в документ.
    final frag = buildMiniAppDocument('<b>x</b>', const {'--nexus-bg': '#000'});
    expect(frag, startsWith('<!DOCTYPE html><html><head>'));
  });

  test('схема для новых пользователей содержит miniapps_installed и miniapps', () {
    // Локальная схема, которую реально грузит приложение (asset), и полный
    // установщик личной базы для нового пользователя.
    final local = File('lib/db/local_schema.sql').readAsStringSync();
    expect(local, contains('CREATE TABLE IF NOT EXISTS miniapps_installed'));
    final install = File('lib/db/nexus_personal_db.sql').readAsStringSync();
    expect(install.toLowerCase(),
        contains('create table if not exists public.miniapps '));
  });

  test('мост: своя ячейка data, права на таблицы и RPC', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = MiniAppsInstalledStore(db);
    store.install(_pkg(
      permissions: '{"tables":["food"],"write":["log"],"rpc":["sum"]}',
      data: {'count': 1},
      rev: 2,
    ));
    final cloud = _FakeCloud(SupabaseAuthService(db));
    final toasts = <String>[];
    var closed = 0;
    final host = MiniAppBridgeHost(
      store: store,
      cloud: cloud,
      appId: 'app-1',
      theme: const {'bg': '#000000'},
      onToast: toasts.add,
      onClose: () => closed++,
    );

    final app = _m(await host.handle('getApp', {}));
    expect(app['title'], 'Счётчик');
    final state = _m(await host.handle('loadState', {}));
    expect(_m(state['data'])['count'], 1);
    expect(state['rev'], 2);

    // Чтение разрешённой таблицы и запрет остальных.
    final ok = _m(await host.handle('select', {'table': 'food', 'query': 'select=*'}));
    expect(ok['rows'], isNotEmpty);
    final denied = _m(await host.handle('select', {'table': 'miniapps', 'query': ''}));
    expect(denied['__bridgeError'], contains('Нет разрешения'));
    final badName = _m(await host.handle('select', {'table': 'food;drop', 'query': ''}));
    expect(badName['__bridgeError'], isNotNull);

    // Запись: food только чтение, log — можно.
    final deniedWrite = _m(await host.handle('insert', {'table': 'food', 'row': {'a': 1}}));
    expect(deniedWrite['__bridgeError'], contains('Нет разрешения'));
    final wrote = _m(await host.handle('insert', {'table': 'log', 'row': {'a': 1}}));
    expect(wrote['rows'], isNotEmpty);
    final noFilter = _m(await host.handle('update', {'table': 'log', 'patch': {'a': 2}, 'query': ''}));
    expect(noFilter['__bridgeError'], isNotNull);

    // RPC по белому списку.
    final rpc = _m(await host.handle('rpc', {'name': 'sum', 'params': {'a': 1}}));
    expect(rpc['result'], 42);
    final rpcDenied = _m(await host.handle('rpc', {'name': 'other', 'params': {}}));
    expect(rpcDenied['__bridgeError'], contains('Нет разрешения'));

    // saveState: успешная запись поднимает rev, локальные данные обновлены.
    final saved = _m(await host.handle('saveState', {
      'data': {'count': 2},
      'rev': 2,
    }));
    expect(saved['ok'], isTrue);
    expect(saved['rev'], 3);
    expect(store.byId('app-1')!.data['count'], 2);
    expect(store.byId('app-1')!.pendingSync, isFalse);

    // Конфликт: сервер вернул свои данные и rev — локально принимаем их.
    cloud.nextSave = const MiniAppSaveResult(
        ok: false, rev: 9, conflict: true, data: {'count': 100});
    final conflict = _m(await host.handle('saveState', {
      'data': {'count': 3},
      'rev': 3,
    }));
    expect(conflict['ok'], isFalse);
    expect(conflict['conflict'], isTrue);
    expect(conflict['rev'], 9);
    expect(store.byId('app-1')!.data['count'], 100);
    expect(store.byId('app-1')!.rev, 9);

    await host.handle('toast', {'message': 'Привет'});
    expect(toasts, ['Привет']);
    await host.handle('close', {});
    expect(closed, 1);
  });

  test('новые права: hosts/files/sensors/mic/storage', () {
    final p = MiniAppPermissions.fromJson(
        '{"hosts":["api.example.com","*.example.org"],"files":["image","camera"],'
        '"sensors":["accel"],"mic":true,"storage":true}');
    expect(p.allowsHost('api.example.com'), isTrue);
    expect(p.allowsHost('API.Example.com'), isTrue);
    expect(p.allowsHost('a.example.org'), isTrue);
    expect(p.allowsHost('x.y.example.org'), isTrue);
    expect(p.allowsHost('example.org'), isFalse,
        reason: '*.example.org не включает сам example.org');
    expect(p.allowsHost('evilapi.example.com'), isFalse);
    expect(p.allowsHost('evil.test'), isFalse);
    expect(p.hasFile('image'), isTrue);
    expect(p.hasFile('camera'), isTrue);
    expect(p.hasFile('document'), isFalse);
    expect(p.hasSensor('accel'), isTrue);
    expect(p.hasSensor('gyro'), isFalse);
    expect(p.mic, isTrue);
    expect(p.storage, isTrue);
    // Старые permissions без новых полей — всё запрещено, но разбор цел.
    final old = MiniAppPermissions.fromJson('{"tables":["a"]}');
    expect(old.tables, ['a']);
    expect(old.hosts, isEmpty);
    expect(old.mic, isFalse);
    expect(old.storage, isFalse);
  });

  test('fetch: https, белый список хостов, редиректы и тело запроса', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = MiniAppsInstalledStore(db);
    store.install(_pkg(
      permissions: '{"hosts":["api.example.com"]}',
    ));
    final seen = <String>[];
    final client = MockClient((req) async {
      seen.add('${req.method} ${req.url} ${req.body}');
      if (req.url.path == '/redirect') {
        return http.Response('', 302,
            headers: {'location': 'https://evil.test/x'});
      }
      if (req.url.path == '/binary') {
        return http.Response.bytes([0xff, 0xfe, 0x00, 0x01], 200,
            headers: {'content-type': 'application/octet-stream'});
      }
      return http.Response('{"ok":true}', 200,
          headers: {'content-type': 'application/json'});
    });
    final host = MiniAppBridgeHost(
      store: store,
      cloud: _FakeCloud(SupabaseAuthService(db)),
      appId: 'app-1',
      theme: const {},
      onToast: (_) {},
      onClose: () {},
      device: _FakeDevice(),
      clientFactory: () => client,
    );

    final ok = _m(await host.handle('fetch', {
      'url': 'https://api.example.com/data?x=1',
      'method': 'POST',
      'headers': {'X-Test': '1'},
      'body': {'a': 1},
    }));
    expect(ok['status'], 200);
    expect(ok['body'], contains('"ok":true'));
    expect(seen.last, startsWith('POST https://api.example.com/data?x=1'));
    expect(seen.last, contains('{"a":1}'));

    // Домен не из белого списка — ошибка ещё до запроса.
    final denied = _m(await host.handle('fetch', {'url': 'https://evil.test/'}));
    expect(denied['__bridgeError'], contains('нет разрешения'));
    final httpDenied = _m(
        await host.handle('fetch', {'url': 'http://api.example.com/data'}));
    expect(httpDenied['__bridgeError'], contains('https'));
    final badMethod =
        _m(await host.handle('fetch', {'url': 'https://api.example.com/', 'method': 'TRACE'}));
    expect(badMethod['__bridgeError'], contains('не поддерживается'));

    // Редирект на чужой домен запрещён.
    final redir =
        _m(await host.handle('fetch', {'url': 'https://api.example.com/redirect'}));
    expect(redir['__bridgeError'], contains('редирект'));

    // Бинарный ответ приходит в bodyBase64.
    final bin =
        _m(await host.handle('fetch', {'url': 'https://api.example.com/binary'}));
    expect(bin['bodyBase64'], isNotNull);
    expect(bin['body'], isNull);

    host.dispose();
  });

  test('обновление предлагается и при смене одних только прав', () {
    final local = _pkg(permissions: '{"mic":true}');
    final row = <String, dynamic>{
      'id': 'app-1',
      'title': 'Счётчик',
      'icon': 'task',
      'version': 3,
      'code_hash': local.codeHash,
      'permissions': {'mic': true},
      'updated_at': '',
    };
    expect(
        miniAppNeedsUpdate(local, MiniAppSummary.fromRow(row)), isFalse);
    expect(MiniAppSummary.fromRow(row).permissions.mic, isTrue);
    // Код тот же, но в строку добавили sensors — установленная копия должна
    // получить «есть обновление», иначе мост откажет «Нет разрешения».
    row['permissions'] = {
      'mic': true,
      'sensors': ['accel', 'gyro'],
    };
    expect(
        miniAppNeedsUpdate(local, MiniAppSummary.fromRow(row)), isTrue);
    row['permissions'] = {'mic': true};
    row['code_hash'] = 'another-code-hash';
    expect(
        miniAppNeedsUpdate(local, MiniAppSummary.fromRow(row)), isTrue);
  });

  test('файлы, датчики, микрофон и Storage: права и вызовы устройства', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = MiniAppsInstalledStore(db);
    store.install(_pkg(
      permissions: '{"files":["image","camera","document"],'
          '"sensors":["accel"],"mic":true,"storage":true}',
    ));
    final cloud = _FakeCloud(SupabaseAuthService(db));
    final device = _FakeDevice();
    final host = MiniAppBridgeHost(
      store: store,
      cloud: cloud,
      appId: 'app-1',
      theme: const {},
      onToast: (_) {},
      onClose: () {},
      device: device,
    );

    final img = _m(await host.handle('pickImage', {
      'source': 'camera',
      'maxSize': 99999,
      'quality': 80,
    }));
    expect(img['mime'], 'image/jpeg');
    expect(device.calls.last, 'pickImage:true:4096:80');
    final file =
        _m(await host.handle('pickFile', {'extensions': ['txt', '.pdf']}));
    expect(file['name'], 'a.txt');
    expect(device.calls.last, 'pickFile:txt,.pdf');

    // Датчики: разрешён только accel — гироскоп не отдаётся.
    final motion = _m(await host.handle('motion', {}));
    expect(device.calls.last, 'sensors:true:false');
    expect(_m(motion['accel'])['x'], 1.0);
    expect(motion['gyro'], isNull);

    // Микрофон.
    final started =
        _m(await host.handle('startRecording', {'maxSeconds': 15}));
    expect(started['ok'], isTrue);
    expect(device.calls.last, 'startRecording:15');
    final stopped = _m(await host.handle('stopRecording', {}));
    expect(stopped['mime'], 'audio/mp4');
    final sttRes = _m(await host.handle('transcribe', {'seconds': 6}));
    expect(sttRes['text'], 'привет');

    // Загрузка в Storage: data URL → байты, путь запоминается до закрытия.
    final up = _m(await host.handle('uploadFile', {
      'name': 'note.txt',
      'dataUrl': 'data:text/plain;base64,QQ==',
    }));
    expect(up['bucket'], 'miniapp-tmp');
    expect(cloud.uploads.single, 'app-1|note.txt|text/plain|1');
    final uploadedPath = up['path'] as String;

    // Закрытие: устройство освобождается, временные файлы удаляются.
    host.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(device.disposed, isTrue);
    expect(cloud.deleted, [uploadedPath]);

    // Без прав — ошибки до вызова устройства.
    store.install(_pkg(id: 'app-2', permissions: '{}'));
    final device2 = _FakeDevice();
    final locked = MiniAppBridgeHost(
      store: store,
      cloud: cloud,
      appId: 'app-2',
      theme: const {},
      onToast: (_) {},
      onClose: () {},
      device: device2,
    );
    for (final call in <(String, Map<String, dynamic>)>[
      ('pickImage', {'source': 'gallery'}),
      ('pickImage', {'source': 'camera'}),
      ('pickFile', {}),
      ('motion', {}),
      ('startRecording', {}),
      ('transcribe', {}),
      ('uploadFile', {'name': 'x', 'dataUrl': 'data:text/plain;base64,QQ=='}),
    ]) {
      final r = _m(await locked.handle(call.$1, call.$2));
      expect(r['__bridgeError'], contains('Нет разрешения'),
          reason: '${call.$1} без прав должен быть запрещён');
    }
    expect(device2.calls, isEmpty);
    locked.dispose();
  });
}
