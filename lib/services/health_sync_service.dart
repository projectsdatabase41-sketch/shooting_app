import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/health_record.dart';
import '../services/chat_auth_service.dart';
import '../services/chat_settings.dart';
import '../services/health_repository.dart';
import '../services/local_db_service.dart';

/// Синхронизация медкарты с **личной** базой пользователя (BYOS).
///
/// Запросы идут с устройства прямо в его Supabase по его токену; нашего
/// сервера-прокси в цепочке нет. Включается явным действием пользователя,
/// SQL для таблицы — docs/sql/2026-12-09-health-records.sql.
class HealthSyncService {
  final LocalDbService db;
  HealthSyncService(this.db);

  ChatAuthService get _auth => ChatAuthService(db);

  Future<Map<String, String>?> _headers() async {
    final auth = _auth;
    if (!auth.isSignedIn) return null;
    final token = await auth.ensureFreshToken();
    if (token == null) return null;
    return {
      'apikey': ChatSettings.anonKey,
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      'Prefer': 'resolution=merge-duplicates',
    };
  }

  /// Отправить все локальные записи в личную базу. Возвращает текст ошибки
  /// или null при успехе.
  Future<String?> push() async {
    final headers = await _headers();
    if (headers == null) return 'Нужен вход в личную базу (аккаунт Supabase).';
    final repo = HealthRepository(db);
    final rows = [
      for (final r in repo.list())
        {...r.toMap(), 'owner_id': _auth.userId}
    ];
    if (rows.isEmpty) return null;
    try {
      final res = await http
          .post(
            Uri.parse('${ChatSettings.url}/rest/v1/health_records'
                '?on_conflict=id'),
            headers: headers,
            body: jsonEncode(rows),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 300) {
        return 'Не удалось отправить (${res.statusCode}).';
      }
      return null;
    } catch (e) {
      return 'Нет связи с личной базой: $e';
    }
  }

  /// Забрать записи из личной базы и сохранить локально.
  Future<String?> pull() async {
    final headers = await _headers();
    if (headers == null) return 'Нужен вход в личную базу (аккаунт Supabase).';
    try {
      final res = await http.get(
        Uri.parse('${ChatSettings.url}/rest/v1/health_records'
            '?owner_id=eq.${_auth.userId}&select=*'),
        headers: headers,
      ).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        return 'Не удалось загрузить (${res.statusCode}).';
      }
      final rows = jsonDecode(utf8.decode(res.bodyBytes));
      if (rows is! List) return null;
      final repo = HealthRepository(db);
      for (final row in rows) {
        if (row is! Map) continue;
        repo.save(HealthRecord.fromMap(Map<String, Object?>.from(row)));
      }
      return null;
    } catch (e) {
      return 'Нет связи с личной базой: $e';
    }
  }
}
