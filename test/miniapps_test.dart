import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/miniapps/mini_app_bridge.dart';
import 'package:shooting_app/features/miniapps/mini_app_package.dart';
import 'package:shooting_app/features/miniapps/mini_apps_cloud.dart';
import 'package:shooting_app/features/miniapps/mini_apps_installed_store.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/supabase_auth_service.dart';

class _FakeCloud extends MiniAppsCloud {
  _FakeCloud(SupabaseAuthService auth) : super(auth);

  MiniAppSaveResult? nextSave;
  dynamic nextRpc = 42;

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
}
