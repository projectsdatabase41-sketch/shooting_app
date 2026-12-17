import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/supabase_auth_service.dart';

Future<LocalDbService> _db() async {
  final db = LocalDbService();
  await db.open(overridePath: ':memory:');
  db.db.execute(
    "INSERT INTO project_settings (id, supabase_url, supabase_anon_key, auth_user_id, "
    "auth_access_token, auth_refresh_token, auth_expires_at) VALUES "
    "(1, 'https://own.supabase.co', 'own-anon', 'u-1', 'tok', 'ref', ?) "
    "ON CONFLICT(id) DO UPDATE SET supabase_url = excluded.supabase_url, "
    "supabase_anon_key = excluded.supabase_anon_key, auth_user_id = excluded.auth_user_id, "
    "auth_access_token = excluded.auth_access_token, auth_refresh_token = excluded.auth_refresh_token, "
    "auth_expires_at = excluded.auth_expires_at",
    [DateTime.now().add(const Duration(hours: 1)).toIso8601String()],
  );
  return db;
}

void main() {
  test('отзыв 21: rest() умеет upsert health_inbox (Prefer resolution=merge-duplicates)', () async {
    final db = await _db();
    final auth = SupabaseAuthService(db);
    final seen = <http.Request>[];
    auth.clientFactory = () => MockClient((req) async {
          seen.add(req);
          return http.Response('', 204);
        });
    await auth.rest('POST', 'health_inbox?on_conflict=id',
        body: {'id': 'n1', 'raw_text': 'заметка'},
        prefer: 'resolution=merge-duplicates,return=minimal');
    final req = seen.single;
    expect(req.method, 'POST');
    expect(req.url.host, 'own.supabase.co');
    expect(req.url.path, '/rest/v1/health_inbox');
    expect(req.url.queryParameters['on_conflict'], 'id');
    expect(req.headers['Prefer'], 'resolution=merge-duplicates,return=minimal');
    expect((jsonDecode(req.body) as Map)['raw_text'], 'заметка');
  });

  test('отзыв 21: по умолчанию Prefer остаётся return=minimal', () async {
    final db = await _db();
    final auth = SupabaseAuthService(db);
    final seen = <http.Request>[];
    auth.clientFactory = () => MockClient((req) async {
          seen.add(req);
          return http.Response('', 204);
        });
    await auth.rest('POST', 'health_inbox', body: {'id': 'n1'});
    expect(seen.single.headers['Prefer'], 'return=minimal');
  });
}
