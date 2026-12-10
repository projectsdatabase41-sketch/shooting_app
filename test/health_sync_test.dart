import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/services/health_repository.dart';
import 'package:shooting_app/services/health_sync_service.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/models/health_record.dart';

/// Личная база: печатаем адрес/ключ в project_settings так же, как это делает
/// экран «Данные и синхронизация» при подключении своего проекта.
Future<LocalDbService> _dbWithOwnBase() async {
  final db = LocalDbService();
  await db.open(overridePath: ':memory:');
  db.db.execute(
    "INSERT INTO project_settings (id, supabase_url, supabase_anon_key, "
    "connected_email, auth_user_id, auth_access_token, auth_refresh_token, auth_expires_at) "
    "VALUES (1, 'https://my-own-project.supabase.co', 'own-anon', 'me@example.com', "
    "'11111111-2222-3333-4444-555555555555', 'own-token', 'own-refresh', ?) "
    "ON CONFLICT(id) DO UPDATE SET supabase_url = excluded.supabase_url, "
    "supabase_anon_key = excluded.supabase_anon_key, "
    "auth_user_id = excluded.auth_user_id, "
    "auth_access_token = excluded.auth_access_token, "
    "auth_refresh_token = excluded.auth_refresh_token, "
    "auth_expires_at = excluded.auth_expires_at",
    [DateTime.now().add(const Duration(hours: 1)).toIso8601String()],
  );
  return db;
}

void main() {
  test('без подключённой своей базы медкарта никуда не уходит', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    HealthRepository(db).save(HealthRecord(
      id: 'r1',
      occurredAt: DateTime.now(),
      discipline: MedicalDiscipline.other,
      kind: MedicalKind.diagnosis,
      title: 'Проверка',
    ));
    var calls = 0;
    final sync = HealthSyncService(db,
        clientFactory: () => MockClient((_) async {
              calls++;
              return http.Response('[]', 200);
            }));
    final error = await sync.push();
    expect(calls, 0, reason: 'без базы запросов быть не должно');
    expect(error, contains('Настройки'));
  });

  test('отправка идёт в СВОЮ базу, а не в общий проект мессенджера', () async {
    final db = await _dbWithOwnBase();
    HealthRepository(db).save(HealthRecord(
      id: 'r1',
      occurredAt: DateTime.now(),
      discipline: MedicalDiscipline.other,
      kind: MedicalKind.diagnosis,
      title: 'Проверка',
    ));
    final seen = <http.Request>[];
    final sync = HealthSyncService(db,
        clientFactory: () => MockClient((req) async {
              seen.add(req);
              return http.Response('', 201);
            }));

    final error = await sync.push();
    expect(error, isNull);
    expect(seen, hasLength(1));
    final req = seen.single;
    expect(req.url.host, 'my-own-project.supabase.co');
    expect(req.url.host, isNot(contains('yirvomezybprdlntxyas')));
    expect(req.url.path, '/rest/v1/health_records');
    expect(req.headers['apikey'], 'own-anon');
    expect(req.headers['Authorization'], 'Bearer own-token');
    final rows = jsonDecode(req.body) as List;
    expect((rows.single as Map)['owner_id'], '11111111-2222-3333-4444-555555555555');
  });

  test('нет таблицы health_records — подсказка выполнить SQL в своём проекте',
      () async {
    final db = await _dbWithOwnBase();
    HealthRepository(db).save(HealthRecord(
      id: 'r1',
      occurredAt: DateTime.now(),
      discipline: MedicalDiscipline.other,
      kind: MedicalKind.complaint,
      title: 'Проверка',
    ));
    final sync = HealthSyncService(db,
        clientFactory: () =>
            MockClient((_) async => http.Response('{"code":"PGRST205"}', 404)));
    expect(await sync.push(), contains('health-records.sql'));
  });

  test('загрузка фильтрует по своему owner_id и кладёт строки локально',
      () async {
    final db = await _dbWithOwnBase();
    final seen = <Uri>[];
    final sync = HealthSyncService(db, clientFactory: () {
      return MockClient((req) async {
        seen.add(req.url);
        return http.Response(
            jsonEncode([
              {
                'id': 'cloud1',
                'occurred_at': '2026-12-10T05:00:00Z',
                'discipline': 'cardiology',
                'kind': 'vital',
                'title': 'Давление',
                'note': '',
                'source': 'owner',
                'sys': 120,
                'dia': 80,
                'pulse': 60,
              }
            ]),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      });
    });

    expect(await sync.pull(), isNull);
    expect(seen.single.host, 'my-own-project.supabase.co');
    expect(seen.single.queryParameters['owner_id'],
        'eq.11111111-2222-3333-4444-555555555555');
    final local = HealthRepository(db).list();
    expect(local.map((r) => r.id), contains('cloud1'));
    expect(local.singleWhere((r) => r.id == 'cloud1').systolic, 120);
  });
}
