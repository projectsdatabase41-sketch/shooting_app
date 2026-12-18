import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/personal_health_sync.dart';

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
  test('курсор синхронизации с «+00:00» корректно кодируется в query (400 fix)', () async {
    // Отзывы 24 (10, 14): PostgREST отдаёт updated_at как
    // «2026-12-18T10:00:00.123456+00:00». Раньше «+» попадал в query как есть,
    // сервер читал его как пробел и отвечал 400 на второй pull.
    final db = await _db();
    final urls = <Uri>[];
    var call = 0;
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((req) async {
              urls.add(req.url);
              call++;
              if (call == 1) {
                return http.Response(
                    jsonEncode([
                      {
                        'id': 't1',
                        'kind': 'plank',
                        'value': 120,
                        'unit': 'c',
                        'occurred_at': '2026-12-10T07:00:00Z',
                        'note': 'планка',
                        'updated_at': '2026-12-18T10:00:00.123456+00:00',
                        'deleted_at': null,
                      }
                    ]),
                    200,
                    headers: {'content-type': 'application/json; charset=utf-8'});
              }
              return http.Response(jsonEncode([]), 200,
                  headers: {'content-type': 'application/json; charset=utf-8'});
            }));
    expect(await sync.pull(tables: [PersonalHealthSync.tests]), isNull);
    expect(await sync.pull(tables: [PersonalHealthSync.tests]), isNull);
    expect(urls.length, 2);
    expect(urls[1].queryParameters['updated_at'],
        'gte.2026-12-18T10:00:00.123456+00:00');
    // Сырой query не должен содержать неэкранированный «+» (иначе сервер
    // снова прочитает его как пробел).
    expect(urls[1].toString(), isNot(contains('+00:00')));
    expect(urls[1].toString(), contains('%2B00%3A00'));
  });
}
