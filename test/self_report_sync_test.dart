import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/models/self_report.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/personal_health_sync.dart';
import 'package:shooting_app/services/self_report_repository.dart';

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
  test('сохранение дня помнит время правки только изменённых полей', () async {
    final db = await _db();
    final repo = SelfReportRepository(db);
    repo.save(SelfReport(
      id: 'r1',
      date: DateTime(2026, 12, 10),
      mood: 4, energy: 5, sleep: 3, stress: 3, pain: 3, appetite: 3, focus: 3,
      updatedAt: DateTime.utc(2026, 12, 10, 8),
    ));
    final first = repo.list().single;
    final versions1 = SelfReportRepository.fieldVersionsOf(
        db.db.select('SELECT field_versions FROM self_reports').single['field_versions']);
    expect(versions1.length, 8, reason: 'первая запись — все поля новые');

    // Вторая правка меняет только настроение.
    repo.save(SelfReport(
      id: first.id,
      date: DateTime(2026, 12, 10),
      mood: 2, energy: 5, sleep: 3, stress: 3, pain: 3, appetite: 3, focus: 3,
      updatedAt: DateTime.utc(2026, 12, 10, 20),
    ));
    final versions2 = SelfReportRepository.fieldVersionsOf(
        db.db.select('SELECT field_versions FROM self_reports').single['field_versions']);
    expect(versions2['mood'], '2026-12-10T20:00:00.000Z');
    expect(versions2['energy'], versions1['energy'],
        reason: 'поле не менялось — его время не сдвигается');
  });

  test('слияние по полям: побеждает более поздняя правка каждого поля', () async {
    final db = await _db();
    // Локально: энергия поправлена в 20:00, настроение — в 08:00.
    db.db.execute(
      "INSERT INTO self_reports (id, day, mood, energy, sleep, stress, pain, appetite, focus, note, updated_at, field_versions) "
      "VALUES ('local1', '2026-12-10', 3, 5, 3, 3, 3, 3, 3, '', '2026-12-10T20:00:00Z', ?)",
      [jsonEncode({'energy': '2026-12-10T20:00:00Z', 'mood': '2026-12-10T08:00:00Z'})],
    );
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => http.Response(
            jsonEncode([
              {
                'id': 'cloud1',
                'day': '2026-12-10',
                'mood': 4, // правлено в 21:00 — новее локального
                'energy': 2, // правлено в 19:00 — старее локального
                'sleep': 3, 'stress': 3, 'pain': 3, 'appetite': 3, 'focus': 3,
                'note': '',
                'field_versions': {
                  'mood': '2026-12-10T21:00:00Z',
                  'energy': '2026-12-10T19:00:00Z',
                },
                'updated_at': '2026-12-10T21:00:00Z',
                'deleted_at': null,
              }
            ]),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'})));

    expect(await sync.pull(tables: [PersonalHealthSync.selfReports]), isNull);
    final row = db.db.select('SELECT * FROM self_reports').single;
    expect(row['mood'], 4, reason: 'облачная правка настроения новее');
    expect(row['energy'], 5, reason: 'локальная правка энергии новее');
    expect(row['id'], 'local1', reason: 'строку не заменяем — она та же по дню');
    // Время правки: победил более поздний из двух (21:00).
    expect('${row['updated_at']}', '2026-12-10T21:00:00Z');
  });

  test('новая запись дня из облака создаётся локально', () async {
    final db = await _db();
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => http.Response(
            jsonEncode([
              {
                'id': 'cloud-new', 'day': '2026-12-09', 'mood': 4, 'energy': 4,
                'sleep': 4, 'stress': 2, 'pain': 1, 'appetite': 5, 'focus': 3,
                'note': 'хорошо',
                'field_versions': {},
                'updated_at': '2026-12-09T20:00:00Z', 'deleted_at': null,
              }
            ]),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'})));
    expect(await sync.pull(tables: [PersonalHealthSync.selfReports]), isNull);
    final row = db.db.select('SELECT day, mood, note FROM self_reports').single;
    expect(row['day'], '2026-12-09');
    expect(row['mood'], 4);
    expect(row['note'], 'хорошо');
  });
}
