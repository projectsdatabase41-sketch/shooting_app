import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/models/health_plan.dart';
import 'package:shooting_app/services/health_plan_repository.dart';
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
  test('удаление плана мягкое: из списка уходит, tombstone остаётся', () async {
    final db = await _db();
    final repo = HealthPlanRepository(db);
    repo.savePlan(HealthPlan(
      id: 'p1',
      kind: 'lose',
      start: DateTime.utc(2026, 12, 1),
      target: '70 кг',
      done: false,
      createdAt: DateTime.utc(2026, 12, 1),
    ));
    expect(repo.plans().length, 1);
    repo.deletePlan('p1');
    expect(repo.plans(), isEmpty, reason: 'в интерфейсе плана больше нет');
    final row = db.db.select('SELECT deleted_at FROM health_plans').single;
    expect(row['deleted_at'], isNotNull, reason: 'tombstone для синхронизации');
  });

  test('план уходит в облако с owner_id, без updated_at', () async {
    final db = await _db();
    HealthPlanRepository(db).savePlan(HealthPlan(
      id: 'p1',
      kind: 'gain',
      start: DateTime.utc(2026, 12, 1),
      target: '+3 кг',
      done: false,
      createdAt: DateTime.utc(2026, 12, 1),
    ));
    final bodies = <List>[];
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((req) async {
              bodies.add(jsonDecode(req.body) as List);
              return http.Response('', 201);
            }));
    expect(await sync.push(tables: [PersonalHealthSync.plans]), isNull);
    final sent = bodies.single.single as Map;
    expect(sent['owner_id'], 'u-1');
    expect(sent.containsKey('updated_at'), isFalse);
  });

  test('результат теста приезжает из облака локально', () async {
    final db = await _db();
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => http.Response(
            jsonEncode([
              {
                'id': 't1', 'kind': 'plank', 'value': 120, 'unit': 'c',
                'occurred_at': '2026-12-10T07:00:00Z', 'note': 'планка',
                'updated_at': '2026-12-10T07:00:05Z', 'deleted_at': null,
              }
            ]),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'})));
    expect(await sync.pull(tables: [PersonalHealthSync.tests]), isNull);
    final row = db.db.select('SELECT kind, value FROM test_results').single;
    expect(row['kind'], 'plank');
    expect((row['value'] as num).toDouble(), 120);
  });

  test('томбстоун плана уходит в облако и убирает строку локально', () async {
    final db = await _db();
    final repo = HealthPlanRepository(db);
    repo.savePlan(HealthPlan(
      id: 'p2',
      kind: 'maintain',
      start: DateTime.utc(2026, 12, 2),
      target: '',
      done: false,
      createdAt: DateTime.utc(2026, 12, 2),
    ));
    repo.deletePlan('p2');
    final bodies = <List>[];
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((req) async {
              bodies.add(jsonDecode(req.body) as List);
              return http.Response('', 201);
            }));
    expect(await sync.push(tables: [PersonalHealthSync.plans]), isNull);
    expect((bodies.single.single as Map)['deleted_at'], isNotNull);
    expect(db.db.select('SELECT id FROM health_plans'), isEmpty);
  });
}
