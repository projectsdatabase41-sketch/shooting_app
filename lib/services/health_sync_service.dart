import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/health_record.dart';
import '../services/health_repository.dart';
import '../services/local_db_service.dart';
import '../services/secret_box.dart';
import '../services/supabase_auth_service.dart';

/// Синхронизация медкарты с **личной** базой пользователя (BYOS).
///
/// Запросы идут с устройства прямо в его Supabase (`project_settings.supabase_url`
/// — тот же проект, что в «Настройки → Данные и синхронизация») по его токену;
/// нашего сервера-прокси в цепочке нет, общая база мессенджера медицинских
/// строк не видит. Включается явным действием пользователя, SQL для таблицы —
/// docs/sql/2026-12-09-health-records.sql.
class HealthSyncService {
  HealthSyncService(this.db, {http.Client Function()? clientFactory})
      : clientFactory = clientFactory ?? http.Client.new;

  final LocalDbService db;

  /// Своя фабрика клиента — для тестов (проверка, куда именно уходит запрос).
  final http.Client Function() clientFactory;

  // ---- Отзыв 21: очередь отправки медкарты ----
  // Ручная правка медкарты уходит в личную базу сразу. Если сети/входа нет —
  // флаг в color_prefs переживает перезапуск, а flushPending() дошлёт позже.
  static const _pendingKey = 'health_records_pending';

  bool get hasPending {
    try {
      final rows = db.db
          .select('SELECT hex FROM color_prefs WHERE key = ?', [_pendingKey]);
      return rows.isNotEmpty && '${rows.first['hex']}' == '1';
    } catch (_) {
      return false;
    }
  }

  void _setPending(bool on) {
    try {
      if (on) {
        db.db.execute(
          'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
          'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
          [_pendingKey, '1'],
        );
      } else {
        db.db.execute('DELETE FROM color_prefs WHERE key = ?', [_pendingKey]);
      }
    } catch (_) {}
  }

  /// Отправить сейчас; при ошибке (нет сети, не вошли, нет таблицы) запись
  /// остаётся помеченной для повторной отправки.
  Future<String?> pushNowOrQueue() async {
    _setPending(true);
    final err = await push();
    if (err == null) _setPending(false);
    return err;
  }

  /// Дослать очередь при запуске приложения / возврате в него.
  Future<void> flushPending() async {
    if (!hasPending) return;
    final auth = _auth;
    if (!auth.hasBase || !auth.isSignedIn) return;
    final err = await push();
    if (err == null) _setPending(false);
  }

  SupabaseAuthService get _auth =>
      SupabaseAuthService(db)..clientFactory = clientFactory;

  /// Чувствительные поля медкарты: диагноз, заметка и назначение уходят в
  /// облако зашифрованными, локально остаются открытыми. Числовые показатели
  /// (давление, пульс) в облаке хранятся числами — их не шифруем, иначе
  /// ломаются колонки и индексы.
  static const sealed = ['icd10', 'note', 'dose', 'frequency'];

  /// Зашифровать чувствительные поля перед отправкой в облако.
  static Map<String, Object?> _seal(Map<String, Object?> row) {
    final out = Map<String, Object?>.from(row);
    for (final k in sealed) {
      final v = out[k];
      if (v is String && v.isNotEmpty) out[k] = SecretBox.seal(v);
    }
    return out;
  }

  /// Расшифровать пришедшее из облака; `null` — ключа нет, трогать нечего.
  static Map<String, Object?>? _open(Map<String, Object?> row) {
    final out = Map<String, Object?>.from(row);
    for (final k in sealed) {
      final v = out[k];
      if (v is! String || !SecretBox.isSealed(v)) continue;
      final opened = SecretBox.tryOpen(v);
      if (opened == null) return null;
      out[k] = opened;
    }
    return out;
  }

  Future<Map<String, String>?> _headers() async {
    final auth = _auth;
    if (!auth.hasBase) return null;
    final token = await auth.ensureFreshToken();
    if (token == null) return null;
    return {
      'apikey': auth.anonKey,
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      'Prefer': 'resolution=merge-duplicates',
    };
  }

  /// Отправить все локальные записи в личную базу. Возвращает текст ошибки
  /// или null при успехе.
  Future<String?> push() async {
    final auth = _auth;
    if (!auth.hasBase) {
      return 'Сначала подключите свою базу Supabase '
          '(Настройки → Данные и синхронизация). Медкарта хранится только '
          'на устройстве, пока базы нет.';
    }
    final headers = await _headers();
    if (headers == null) return 'Нужен вход в свою базу Supabase.';
    final owner = auth.userId;
    if (owner.isEmpty) return 'Нужен вход в свою базу Supabase.';
    final repo = HealthRepository(db);
    final rows = [
      for (final r in repo.list())
        {..._seal(r.toMap()), 'owner_id': owner}
    ];
    if (rows.isEmpty) {
      _setPending(false);
      return null;
    }
    final client = clientFactory();
    try {
      final res = await client
          .post(
            Uri.parse('${auth.url}/rest/v1/health_records'
                '?on_conflict=id'),
            headers: headers,
            body: jsonEncode(rows),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 404) {
        return 'В вашей базе нет таблицы health_records — выполните '
            'docs/sql/2026-12-09-health-records.sql в SQL Editor.';
      }
      if (res.statusCode >= 300) {
        return 'Не удалось отправить (${res.statusCode}).';
      }
      _setPending(false);
      return null;
    } catch (e) {
      return 'Нет связи с вашей базой: $e';
    } finally {
      client.close();
    }
  }

  /// Забрать записи из личной базы и сохранить локально.
  Future<String?> pull() async {
    final auth = _auth;
    if (!auth.hasBase) {
      return 'Сначала подключите свою базу Supabase '
          '(Настройки → Данные и синхронизация).';
    }
    final headers = await _headers();
    if (headers == null) return 'Нужен вход в свою базу Supabase.';
    final owner = auth.userId;
    if (owner.isEmpty) return 'Нужен вход в свою базу Supabase.';
    final client = clientFactory();
    try {
      final res = await client.get(
        Uri.parse('${auth.url}/rest/v1/health_records'
            '?owner_id=eq.$owner&select=*'),
        headers: headers,
      ).timeout(const Duration(seconds: 20));
      if (res.statusCode == 404) {
        return 'В вашей базе нет таблицы health_records — выполните '
            'docs/sql/2026-12-09-health-records.sql в SQL Editor.';
      }
      if (res.statusCode != 200) {
        return 'Не удалось загрузить (${res.statusCode}).';
      }
      final rows = jsonDecode(utf8.decode(res.bodyBytes));
      if (rows is! List) return null;
      final repo = HealthRepository(db);
      for (final row in rows) {
        if (row is! Map) continue;
        final opened = _open(Map<String, Object?>.from(row));
        if (opened == null) continue; // ключа нет — не затираем локальное
        repo.save(HealthRecord.fromMap(opened));
      }
      return null;
    } catch (e) {
      return 'Нет связи с вашей базой: $e';
    } finally {
      client.close();
    }
  }
}
