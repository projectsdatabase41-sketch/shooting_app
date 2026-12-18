import '../../../services/local_db_service.dart';
import '../../../services/supabase_auth_service.dart';

/// Решения владельца 18.12.2026: результаты финала остаются у каждого
/// участника навсегда — в его личной базе Supabase:
///  - `finals_my_results` — протокол финала (заголовок, standings, record);
///  - `finals_shots` — КАЖДЫЙ выстрел отдельной строкой (координаты на мишени,
///    очки, номер, время) для просмотра на мишени, статистики и графиков.
/// RPC `finals_save_result` делает это одной идемпотентной операцией под
/// владельцем (auth.uid()). Помощники/судьи без выстрелов строк не получают.
class FinalsPersistence {
  final LocalDbService db;
  const FinalsPersistence(this.db);

  /// Возвращает текст ошибки или null. Никогда не бросает — финал важнее.
  Future<String?> saveResult({
    required String sessionId,
    required Map<String, dynamic> record,
    required List<Map<String, dynamic>> shots,
    String? hostId,
    String hostUrl = '',
  }) async {
    try {
      final auth = SupabaseAuthService(db);
      if (!auth.hasBase || !auth.isSignedIn) return null;
      if (sessionId.isEmpty) return null;
      await auth.rest('POST', 'rpc/finals_save_result', body: {
        'p_session_id': sessionId,
        'p_record': record,
        'p_shots': shots,
        if (hostId != null && hostId.isNotEmpty) 'p_host_id': hostId,
        if (hostUrl.isNotEmpty) 'p_host_url': hostUrl,
      });
      return null;
    } catch (e) {
      return '$e';
    }
  }
}
