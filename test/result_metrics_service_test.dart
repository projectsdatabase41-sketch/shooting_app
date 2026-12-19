import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/result_metrics_service.dart';
import 'package:shooting_app/services/supabase_auth_service.dart';

Future<(LocalDbService, SupabaseAuthService)> _setup() async {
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
  final auth = SupabaseAuthService(db);
  return (db, auth);
}

void main() {
  test('rpc_finals_aggregate: путь, параметры, разбор числа', () async {
    final (db, auth) = await _setup();
    http.Request? seen;
    auth.clientFactory = () => MockClient((req) async {
          seen = req;
          return http.Response('9.5', 200,
              headers: {'content-type': 'application/json'});
        });
    final svc = ResultMetricsService(auth);
    final v = await svc.finalsAggregate('avg',
        sessionId: 's-1',
        athleteId: 'a-1',
        from: DateTime(2026, 12, 1),
        to: DateTime(2026, 12, 2));
    expect(v, 9.5);
    expect(seen!.method, 'POST');
    expect(seen!.url.path, '/rest/v1/rpc/rpc_finals_aggregate');
    final b = jsonDecode(seen!.body) as Map;
    expect(b['p_metric'], 'avg');
    expect(b['p_session_id'], 's-1');
    expect(b['p_athlete_id'], 'a-1');
    expect(b['p_from'], '2026-12-01');
    expect(b['p_to'], '2026-12-02');
  });

  test('rpc_training_aggregate: p_exercise_id и count', () async {
    final (db, auth) = await _setup();
    http.Request? seen;
    auth.clientFactory = () => MockClient((req) async {
          seen = req;
          return http.Response('2600', 200,
              headers: {'content-type': 'application/json'});
        });
    final svc = ResultMetricsService(auth);
    final v = await svc.trainingAggregate('count', exerciseId: 'ex-9');
    expect(v, 2600);
    expect(seen!.url.path, '/rest/v1/rpc/rpc_training_aggregate');
    expect((jsonDecode(seen!.body) as Map)['p_exercise_id'], 'ex-9');
  });

  test('VIEW: v_finals_session_aggregates и v_finals_progress читаются списком',
      () async {
    final (db, auth) = await _setup();
    final urls = <Uri>[];
    auth.clientFactory = () => MockClient((req) async {
          urls.add(req.url);
          if (req.url.path.endsWith('v_finals_progress')) {
            return http.Response(
                jsonEncode([
                  {'session_id': 's-1', 'shot_index': 0, 'running_total': 10},
                  {'session_id': 's-1', 'shot_index': 1, 'running_total': 19},
                ]),
                200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response(
              jsonEncode([
                {'session_id': 's-1', 'shots_count': 3, 'avg_score': 9}
              ]),
              200,
              headers: {'content-type': 'application/json'});
        });
    final svc = ResultMetricsService(auth);
    final agg = await svc.finalsSessionAggregates(sessionId: 's-1');
    expect(agg.single['avg_score'], 9);
    final prog = await svc.finalsProgress('s-1');
    expect(prog.length, 2);
    expect(prog.last['running_total'], 19);
    expect(urls[0].path, '/rest/v1/v_finals_session_aggregates');
    expect(urls[0].queryParameters['session_id'], 'eq.s-1');
    expect(urls[1].query, contains('shot_index.asc'));
  });

  test('без входа сервис не делает запросов и возвращает null/пусто', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final auth = SupabaseAuthService(db);
    final svc = ResultMetricsService(auth);
    expect(await svc.finalsAggregate('avg'), isNull);
    expect(await svc.finalsProgress('s'), isEmpty);
  });
}
