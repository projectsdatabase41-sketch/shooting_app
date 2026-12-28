import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/miniapps/mini_app_manifest.dart';
import 'package:shooting_app/features/miniapps/mini_app_package.dart';
import 'package:shooting_app/features/miniapps/mini_apps_cloud.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/supabase_auth_service.dart';

class _PagedAuth extends SupabaseAuthService {
  _PagedAuth() : super(LocalDbService());
  final paths = <String>[];
  final total = 2500;

  @override
  Future<dynamic> rest(String method, String path,
      {Object? body, String? prefer}) async {
    paths.add(path);
    final q = Uri.splitQueryString(
        path.split('?').length > 1 ? path.split('?')[1] : '');
    final limit = int.parse(q['limit'] ?? '1000');
    final offset = int.parse(q['offset'] ?? '0');
    final end = (offset + limit).clamp(0, total);
    return [
      for (var i = offset; i < end; i++) {'id': i, 'value': 'v$i'},
    ];
  }
}

void main() {
  test('export paginates beyond a single PostgREST page', () async {
    final auth = _PagedAuth();
    final cloud = MiniAppsCloud(auth);
    const manifest = MiniAppManifest(
      ownedTables: ['ma_shop_cart'],
      description: 'export test',
    );
    final pkg = MiniAppPackage(
      id: 'app-export',
      title: 'Export',
      icon: '',
      version: 1,
      code: '<html></html>',
      codeHash: 'x',
      permissions: const MiniAppPermissions(),
      manifest: manifest,
      data: const {'rev': 3},
      rev: 3,
      updatedAt: '',
    );
    final out = await cloud.exportAppData(pkg);
    final rows = (out['tables'] as Map)['ma_shop_cart'] as List;
    expect(rows.length, 2500);
    expect(rows.first['id'], 0);
    expect(rows.last['id'], 2499);
    expect(auth.paths.length, 3);
    expect(auth.paths[0], contains('limit=1000&offset=0'));
    expect(auth.paths[2], contains('offset=2000'));
    expect((out['data'] as Map)['rev'], 3);
  });
}
