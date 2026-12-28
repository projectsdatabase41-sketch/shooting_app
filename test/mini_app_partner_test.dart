import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/features/miniapps/mini_app_partner.dart';
import 'package:shooting_app/features/miniapps/mini_app_bridge.dart';
import 'package:shooting_app/features/miniapps/mini_app_package.dart';
import 'package:shooting_app/features/miniapps/mini_apps_cloud.dart';
import 'package:shooting_app/features/miniapps/mini_apps_installed_store.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/supabase_auth_service.dart';

const _link = MiniAppPartnerLink(
  providerAppId: 'shop-provider',
  title: '3D Print Shop',
  url: 'https://shop-personal.supabase.co',
  anonKey: 'shop-anon-key-12345678901234567890',
  token: 'partner-token-0123456789abcdef0123456789abcdef',
  scopes: ['catalog', 'quote'],
  label: 'Buyer cart',
);

class _FakePersonal extends SupabaseAuthService {
  _FakePersonal() : super(LocalDbService());
  final calls = <Map<String, dynamic>>[];
  @override
  String get url => 'https://shop-personal.supabase.co';
  @override
  String get anonKey => 'shop-anon-key-12345678901234567890';
  @override
  Future<dynamic> rest(String method, String path,
      {Object? body, String? prefer}) async {
    calls.add({'method': method, 'path': path, 'body': body});
    if (path == 'rpc/miniapp_partner_issue_grant') {
      return 'partner-token-0123456789abcdef0123456789abcdef';
    }
    return const [];
  }
}

void main() {
  test('partner link code round-trips and rejects unsafe codes', () {
    final code = _link.encodeCode();
    expect(code, startsWith(MiniAppPartnerLink.prefix));
    final decoded = MiniAppPartnerLink.decodeCode(code)!;
    expect(decoded.providerAppId, 'shop-provider');
    expect(decoded.url, _link.url);
    expect(decoded.scopes, ['catalog', 'quote']);
    expect(decoded.token, _link.token);

    expect(MiniAppPartnerLink.decodeCode('garbage'), isNull);
    const httpLink = MiniAppPartnerLink(
      providerAppId: 'shop-provider',
      title: 'bad',
      url: 'http://shop-personal.supabase.co',
      anonKey: 'shop-anon-key-12345678901234567890',
      token: 'partner-token-0123456789abcdef0123456789abcdef',
    );
    expect(httpLink.isValid, isFalse);
    // A code with an over-broad scope name is rejected before storage/use.
    final badScopes = MiniAppPartnerLink.decodeCode(
      MiniAppPartnerLink(
        providerAppId: 'shop-provider',
        title: 'bad',
        url: 'https://shop-personal.supabase.co',
        anonKey: 'shop-anon-key-12345678901234567890',
        token: 'partner-token-0123456789abcdef0123456789abcdef',
        scopes: ['DROP TABLE'],
      ).encodeCode(),
    );
    expect(badScopes, isNull);
  });

  test('vault stores, imports and removes partner links', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final vault = MiniAppPartnerVault(db);
    expect(vault.importCode('bad'), isNull);
    final saved = vault.importCode(_link.encodeCode());
    expect(saved!.providerAppId, 'shop-provider');
    expect(vault.byId('shop-provider')!.scopes, ['catalog', 'quote']);
    vault.remove('shop-provider');
    expect(vault.list(), isEmpty);
  });

  test('partner client posts p_token and params to provider RPC', () async {
    late http.Request seen;
    final client = MiniAppPartnerClient(
      clientFactory: () => MockClient((req) async {
        seen = req;
        return http.Response(
            jsonEncode({
              'rows': [
                {'id': 'p1'}
              ]
            }),
            200);
      }),
    );
    final result = await client.call(
      link: _link,
      method: 'ma_shop_catalog',
      params: {'limit': 10},
    );
    expect(result['rows'], isA<List>());
    expect(seen.url.toString(),
        'https://shop-personal.supabase.co/rest/v1/rpc/ma_shop_catalog');
    expect(seen.headers['apikey'], _link.anonKey);
    expect(jsonDecode(seen.body), {
      'p_token': _link.token,
      'limit': 10,
    });
  });

  test('partner client refuses unsafe method names', () async {
    final client = MiniAppPartnerClient(
      clientFactory: () => throw StateError('must not send'),
    );
    expect(
      () => client.call(link: _link, method: 'foo; drop table x'),
      throwsA(isA<Exception>()),
    );
  });

  test('provider admin issues and revokes grants', () async {
    final personal = _FakePersonal();
    final admin = MiniAppPartnerAdmin(personal);
    final token = await admin.issueGrant(
      partnerAppId: 'buyer-cart',
      label: 'Buyer',
      scopes: ['catalog'],
    );
    expect(token, _link.token);
    expect(personal.calls.single['path'], 'rpc/miniapp_partner_issue_grant');
    expect(personal.calls.single['body'], {
      'p_partner_app_id': 'buyer-cart',
      'p_label': 'Buyer',
      'p_scopes': ['catalog'],
    });
    await admin.revoke('buyer-cart');
    expect(personal.calls.last['path'], 'rpc/miniapp_partner_revoke');
    final built = admin.linkFor(
      providerAppId: 'shop-provider',
      title: 'Shop',
      token: token,
      scopes: ['catalog'],
    );
    expect(built.isValid, isTrue);
    expect(built.url, personal.url);
  });

  test(
      'bridge allows only permitted partner connections and keeps token hidden',
      () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = MiniAppsInstalledStore(db);
    MiniAppPackage pkg(bool allowed) => MiniAppPackage(
          id: allowed ? 'buyer-allowed' : 'buyer-denied',
          title: 'Buyer',
          icon: '',
          version: 1,
          code: '<html></html>',
          codeHash: 'x',
          permissions: MiniAppPermissions(
            partners: allowed ? const ['shop-provider'] : const [],
          ),
          data: const {},
          rev: 1,
          updatedAt: '',
        );
    store.install(pkg(true));
    store.install(pkg(false));
    MiniAppPartnerVault(db).save(_link);
    late http.Request seen;
    final cloud = MiniAppsCloud(SupabaseAuthService(db));
    final client = () => MockClient((req) async {
          seen = req;
          return http.Response('{"catalog":[]}', 200);
        });
    final allowed = MiniAppBridgeHost(
      store: store,
      cloud: cloud,
      appId: 'buyer-allowed',
      theme: const {},
      onToast: (_) {},
      onClose: () {},
      clientFactory: client,
    );
    final ok = await allowed.handle('partner', {
      'connection': 'shop-provider',
      'method': 'ma_shop_catalog',
      'params': {'p_token': 'attacker', 'limit': 5},
    }) as Map;
    expect(ok['result'], {'catalog': []});
    expect(jsonDecode(seen.body)['p_token'], _link.token);
    expect(jsonDecode(seen.body)['limit'], 5);

    final denied = MiniAppBridgeHost(
      store: store,
      cloud: cloud,
      appId: 'buyer-denied',
      theme: const {},
      onToast: (_) {},
      onClose: () {},
      clientFactory: client,
    );
    final no = await denied.handle('partner', {
      'connection': 'shop-provider',
      'method': 'ma_shop_catalog',
    }) as Map;
    expect(no['__bridgeError'], contains('permissions.partners'));
  });
}
