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
  test('отправка: идёт в свою базу, идемпотентный upsert, owner_id свой', () async {
    final db = await _db();
    db.db.execute(
      "INSERT INTO nutrition_meals (id, occurred_at, description, grams, kcal, "
      "protein_g, fat_g, carbs_g, confidence, source) "
      "VALUES ('m1', '2026-12-10T06:00:00Z', 'Овсянка', 250, 300, 10, 6, 45, 0.9, 'manual')",
    );
    final seen = <http.Request>[];
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((req) async {
              seen.add(req);
              return http.Response('', 201);
            }));
    expect(await sync.push(tables: [PersonalHealthSync.meals]), isNull);
    final req = seen.single;
    expect(req.url.host, 'own.supabase.co');
    expect(req.url.path, '/rest/v1/nutrition_meals');
    expect(req.url.queryParameters['on_conflict'], 'id');
    final body = jsonDecode(req.body) as List;
    expect((body.single as Map)['owner_id'], 'u-1');
    expect((body.single as Map).containsKey('updated_at'), isFalse,
        reason: 'время правки ставит сервер');
    // Локально время правки проставлено — по нему pull решает, чья версия новее.
    expect(db.db.select("SELECT updated_at FROM nutrition_meals").first['updated_at'],
        isNotNull);
  });

  test('загрузка: новая строка появляется локально, курсор сохраняется', () async {
    final db = await _db();
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((req) async {
              return http.Response(
                  jsonEncode([
                    {
                      'id': 'm-cloud',
                      'occurred_at': '2026-12-10T07:00:00Z',
                      'description': 'Суп',
                      'grams': 300,
                      'kcal': 220,
                      'protein_g': 8,
                      'fat_g': 9,
                      'carbs_g': 20,
                      'confidence': 1.0,
                      'source': 'manual',
                      'updated_at': '2026-12-10T07:00:05Z',
                      'deleted_at': null,
                    }
                  ]),
                  200,
                  headers: {'content-type': 'application/json; charset=utf-8'});
            }));
    expect(await sync.pull(tables: [PersonalHealthSync.meals]), isNull);
    final rows = db.db.select('SELECT id, description FROM nutrition_meals');
    expect(rows.single['id'], 'm-cloud');
    expect(rows.single['description'], 'Суп');
    final cursor = db.db.select(
        "SELECT hex FROM color_prefs WHERE key = 'sync_cursor_nutrition_meals'");
    expect('${cursor.single['hex']}', '2026-12-10T07:00:05Z');
  });

  test('tombstone: помеченная в облаке строка убирается локально', () async {
    final db = await _db();
    db.db.execute(
      "INSERT INTO nutrition_meals (id, occurred_at, description, grams, kcal, "
      "protein_g, fat_g, carbs_g, confidence, source) "
      "VALUES ('m1', '2026-12-10T06:00:00Z', 'Овсянка', 250, 300, 10, 6, 45, 0.9, 'manual')",
    );
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => http.Response(
            jsonEncode([
              {'id': 'm1', 'updated_at': '2026-12-10T08:00:00Z', 'deleted_at': '2026-12-10T08:00:00Z'}
            ]),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'})));
    expect(await sync.pull(tables: [PersonalHealthSync.meals]), isNull);
    expect(db.db.select('SELECT id FROM nutrition_meals'), isEmpty);
  });

  test('tombstone уходит в облако и убирает строку локально', () async {
    final db = await _db();
    db.db.execute(
      "INSERT INTO fitness_workouts (id, occurred_at, title, sets, reps, weight_kg, note, activity) "
      "VALUES ('w1', '2026-12-10T06:00:00Z', 'Отжимания', 2, 20, 0, '', 'strength')",
    );
    // Пометка удаления, как это делает репозиторий.
    final now = DateTime.now().toUtc().toIso8601String();
    db.db.execute('UPDATE fitness_workouts SET deleted_at = ? WHERE id = ?', [now, 'w1']);
    final bodies = <List>[];
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((req) async {
              bodies.add(jsonDecode(req.body) as List);
              return http.Response('', 201);
            }));
    expect(await sync.push(tables: [PersonalHealthSync.workouts]), isNull);
    final sent = (bodies.single.single as Map);
    expect(sent['id'], 'w1');
    expect(sent['deleted_at'], now);
    // Облако знает про удаление — локальная строка убрана.
    expect(db.db.select('SELECT id FROM fitness_workouts'), isEmpty);
  });

  test('нет таблицы — подсказка выполнить SQL, а не падение', () async {
    final db = await _db();
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => http.Response('{}', 404)));
    final pushError = await sync.push(tables: [PersonalHealthSync.workouts]);
    expect(pushError, isNull, reason: 'пустая таблица — отправлять нечего');
    final pullError = await sync.pull(tables: [PersonalHealthSync.workouts]);
    expect(pullError, contains('2026-12-10-health-sync.sql'));
  });

  test('отзыв 21: нет сети при сортировке ИИ — таблицы остаются в очереди и уходят позже', () async {
    final db = await _db();
    db.db.execute(
      "INSERT INTO fitness_workouts (id, occurred_at, title, sets, reps, weight_kg, note, activity) "
      "VALUES ('w-ai', '2026-12-17T09:00:00Z', 'Планка', 3, 40, 0, '', 'strength')",
    );
    final offline = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => throw http.ClientException('нет сети')));
    final err = await offline.pushNowOrQueue(tables: [PersonalHealthSync.workouts]);
    expect(err, isNotNull);
    expect(offline.hasPending, isTrue);
    expect(offline.pendingTables().map((t) => t.remote), contains('fitness_workouts'));

    // Сеть вернулась — очередь уходит и очищается.
    final online = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => http.Response('', 201)));
    expect(await online.flushPending(), isNull);
    expect(online.hasPending, isFalse);
  });

  test('отзыв 21: успешная немедленная отправка ничего не оставляет в очереди', () async {
    final db = await _db();
    db.db.execute(
      "INSERT INTO nutrition_meals (id, occurred_at, description, grams, kcal, "
      "protein_g, fat_g, carbs_g, confidence, source) "
      "VALUES ('m-ai', '2026-12-17T09:00:00Z', 'Салат', 200, 150, 5, 10, 8, 0.9, 'inbox')",
    );
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => http.Response('', 201)));
    expect(await sync.pushNowOrQueue(tables: [PersonalHealthSync.meals]), isNull);
    expect(sync.hasPending, isFalse);
  });
}
