import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../services/chat_auth_service.dart';
import '../../../services/local_db_service.dart';
import '../../../services/supabase_auth_service.dart';

/// Решения владельца 18.12.2026: публикация публичного финала в общую
/// (публичную) базу мессенджера — RPC `finals_publish_result`:
///  - `finals_publications` (session_id — PK, тот же id финала; host_id и
///    host_name; record — протокол);
///  - `finals_public_shots` — каждый выстрел отдельной строкой;
///  - `finals_public_officials` — имена судей и помощников (только имя и
///    фамилия; сервер сам вычищает лишние символы).
/// Идемпотентна: повторный вызов тем же инициатором обновляет ту же строку,
/// чужой пользователь тот же финал опубликовать не сможет (RPC вернёт 42501).
/// После успеха в личной базе инициатора ставится `published = true`.
class FinalsPublicPublisher {
  final LocalDbService db;
  const FinalsPublicPublisher(this.db);

  Future<({bool ok, String? error})> publish({
    required String sessionId,
    required Map<String, dynamic> record,
    required List<Map<String, dynamic>> shots,
    List<Map<String, dynamic>> officials = const [],
    String hostName = '',
  }) async {
    if (sessionId.trim().isEmpty) return (ok: false, error: 'нет id финала');
    final auth = ChatAuthService(db);
    if (!auth.isSignedIn) {
      return (ok: false, error: 'Войдите в мессенджер');
    }
    final token = await auth.ensureFreshToken();
    if (token == null) return (ok: false, error: 'Нет входа в мессенджер');
    final client = http.Client();
    try {
      final res = await client
          .post(
            Uri.parse('${auth.url}/rest/v1/rpc/finals_publish_result'),
            headers: {
              'apikey': auth.anonKey,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'p_session_id': sessionId,
              'p_record': record,
              'p_shots': shots,
              'p_officials': officials,
              'p_host_name': hostName,
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (res.statusCode >= 300) {
        var msg = res.body;
        try {
          final j = jsonDecode(res.body);
          if (j is Map && j['message'] != null) msg = '${j['message']}';
        } catch (_) {}
        return (ok: false, error: msg);
      }
      // Отметить в личной базе инициатора, что финал опубликован.
      try {
        final pa = SupabaseAuthService(db);
        if (pa.hasBase && pa.isSignedIn) {
          await pa.rest(
              'PATCH',
              'finals_my_results?session_id=eq.${Uri.encodeQueryComponent(sessionId)}',
              body: {'published': true});
        }
      } catch (_) {}
      return (ok: true, error: null);
    } catch (e) {
      return (ok: false, error: '$e');
    } finally {
      client.close();
    }
  }
}
