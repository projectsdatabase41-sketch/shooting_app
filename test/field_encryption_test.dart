import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/models/health_record.dart';
import 'package:shooting_app/models/self_report.dart';
import 'package:shooting_app/services/health_repository.dart';
import 'package:shooting_app/services/health_sync_service.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/personal_health_sync.dart';
import 'package:shooting_app/services/secret_box.dart';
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
  setUp(() {
    // Ключ как на устройстве (в тестах — вместо Keystore).
    SecretBox.useKeyForTest(Uint8List.fromList(List<int>.generate(32, (i) => i + 1)));
  });
  tearDown(() => SecretBox.useKeyForTest(null));

  test('шифр и расшифровка: метка enc1, открытый текст не трогаем', () {
    final sealed = SecretBox.seal('диагноз J45');
    expect(sealed, startsWith('enc1:'));
    expect(sealed, isNot(contains('J45')));
    expect(SecretBox.tryOpen(sealed), 'диагноз J45');
    expect(SecretBox.tryOpen('просто текст'), 'просто текст');
    expect(SecretBox.tryOpen(''), '');
  });

  test('без ключа зашифрованное не расшифровывается — возвращаем null, а не пусто', () {
    final sealed = SecretBox.seal('секрет');
    SecretBox.useKeyForTest(null);
    expect(SecretBox.tryOpen(sealed), isNull);
  });

  test('медкарта: в облако уходят заметка и МКБ зашифрованными', () async {
    final db = await _db();
    HealthRepository(db).save(HealthRecord(
      id: 'h1',
      occurredAt: DateTime.utc(2026, 12, 10),
      discipline: MedicalDiscipline.other,
      kind: MedicalKind.diagnosis,
      title: 'Бронхит',
      note: 'кашель три недели',
      icd10: 'J20',
    ));
    List? body;
    final sync = HealthSyncService(db,
        clientFactory: () => MockClient((req) async {
              body = jsonDecode(req.body) as List;
              return http.Response('', 201);
            }));
    expect(await sync.push(), isNull);
    final sent = (body!.single as Map);
    expect(sent['owner_id'], 'u-1');
    expect('${sent['note']}', startsWith('enc1:'));
    expect('${sent['icd10']}', startsWith('enc1:'));
    expect('${sent['title']}', 'Бронхит', reason: 'обычные поля не шифруем');
  });

  test('самочувствие: заметка в облако зашифрованной, шкалы открыты', () async {
    final db = await _db();
    SelfReportRepository(db).save(SelfReport(
      id: 'r1',
      date: DateTime(2026, 12, 10),
      mood: 4,
      energy: 5,
      sleep: 3,
      stress: 2,
      pain: 1,
      appetite: 4,
      focus: 4,
      note: 'болит плечо',
      updatedAt: DateTime.utc(2026, 12, 10, 8),
    ));
    List? body;
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((req) async {
              body = jsonDecode(req.body) as List;
              return http.Response('', 201);
            }));
    expect(await sync.push(tables: [PersonalHealthSync.selfReports]), isNull);
    final sent = (body!.single as Map);
    expect('${sent['note']}', startsWith('enc1:'));
    expect(sent['mood'], 4, reason: 'шкалы остаются числами');
  });

  test('повторная отправка перезаписывает уже уехавшие строки шифром', () async {
    final db = await _db();
    SelfReportRepository(db).save(SelfReport(
      id: 'r1',
      date: DateTime(2026, 12, 10),
      mood: 4,
      energy: 5,
      sleep: 3,
      stress: 2,
      pain: 1,
      appetite: 4,
      focus: 4,
      note: 'болит плечо',
      updatedAt: DateTime.utc(2026, 12, 10, 8),
    ));
    final bodies = <List>[];
    final sync = PersonalHealthSync(db,
        clientFactory: () => MockClient((req) async {
              bodies.add(jsonDecode(req.body) as List);
              return http.Response('', 201);
            }));
    // Первая отправка, потом ещё одна: строка не «dirty», но push шлёт все
    // локальные строки — так уже лежащие в облаке открытые значения
    // перезаписываются зашифрованными.
    expect(await sync.push(tables: [PersonalHealthSync.selfReports]), isNull);
    expect(await sync.push(tables: [PersonalHealthSync.selfReports]), isNull);
    expect(bodies.length, 2);
    for (final body in bodies) {
      expect('${(body.single as Map)['note']}', startsWith('enc1:'));
    }
  });

  test('загрузка расшифровывает заметку, а без ключа строку не трогает', () async {
    final db = await _db();
    final sealed = SecretBox.seal('болит плечо');
    String cloudRow({required String at}) => jsonEncode([
          {
            'id': 'r1', 'day': '2026-12-10', 'mood': 4, 'energy': 5, 'sleep': 3,
            'stress': 2, 'pain': 1, 'appetite': 4, 'focus': 4,
            'note': sealed, 'field_versions': {},
            'updated_at': at, 'deleted_at': null,
          }
        ]);

    final sync1 = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => http.Response(
            cloudRow(at: '2026-12-10T08:00:00Z'), 200,
            headers: {'content-type': 'application/json; charset=utf-8'})));
    expect(await sync1.pull(tables: [PersonalHealthSync.selfReports]), isNull);
    final row = db.db.select('SELECT note FROM self_reports').single;
    expect(row['note'], 'болит плечо', reason: 'локально хранится открытым');

    // Ключа нет (другое устройство без ключа): строку не перезаписываем.
    SecretBox.useKeyForTest(null);
    db.db.execute('DELETE FROM color_prefs');
    final sync2 = PersonalHealthSync(db,
        clientFactory: () => MockClient((_) async => http.Response(
            cloudRow(at: '2026-12-10T09:00:00Z'), 200,
            headers: {'content-type': 'application/json; charset=utf-8'})));
    expect(await sync2.pull(tables: [PersonalHealthSync.selfReports]), isNull);
    expect(db.db.select('SELECT note FROM self_reports').single['note'],
        'болит плечо');
  });
}
