import 'supabase_auth_service.dart';

/// SQL-математика результатов (план Синего 18–19.12.2026).
///
/// Тонкий слой над VIEW/RPC личной базы:
///  * `v_finals_session_aggregates`, `v_finals_athlete_aggregates`, `v_finals_progress`;
///  * `v_training_exercise_aggregates`, `v_training_series_aggregates`, `v_training_progress`;
///  * `rpc_finals_aggregate`, `rpc_training_aggregate`.
///
/// Важно: локальная SQLite — источник истины, приложение офлайн-первое. Этот
/// сервис — эталон/облачные отчёты; вызывать только когда есть вход в личную
/// базу и нужные данные синхронизированы. Все методы read-only.
class ResultMetricsService {
  ResultMetricsService(this.auth);

  final SupabaseAuthService auth;

  bool get available => auth.hasBase && auth.isSignedIn;

  static const metrics = ['sum', 'avg', 'max', 'min', 'count'];

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static num? _num(dynamic v) {
    if (v is num) return v;
    return num.tryParse('$v');
  }

  /// Агрегат по финалам: p_metric из [metrics]; фильтры — сессия, спортсмен, даты.
  /// Возвращает null, если базы/входа нет.
  Future<num?> finalsAggregate(
    String metric, {
    String? sessionId,
    String? athleteId,
    DateTime? from,
    DateTime? to,
  }) async {
    if (!available) return null;
    final res = await auth.rest('POST', 'rpc/rpc_finals_aggregate', body: {
      'p_metric': metric,
      if (sessionId != null) 'p_session_id': sessionId,
      if (athleteId != null) 'p_athlete_id': athleteId,
      if (from != null) 'p_from': _date(from),
      if (to != null) 'p_to': _date(to),
    });
    return _num(res);
  }

  /// Агрегат по тренировке: p_metric из [metrics]; фильтры — упражнение
  /// (exercise_id = id тренировки), даты.
  Future<num?> trainingAggregate(
    String metric, {
    String? exerciseId,
    DateTime? from,
    DateTime? to,
  }) async {
    if (!available) return null;
    final res = await auth.rest('POST', 'rpc/rpc_training_aggregate', body: {
      'p_metric': metric,
      if (exerciseId != null) 'p_exercise_id': exerciseId,
      if (from != null) 'p_from': _date(from),
      if (to != null) 'p_to': _date(to),
    });
    return _num(res);
  }

  /// Агрегаты по финалам (VIEW). sessionId — фильтр по одному финалу.
  Future<List<Map<String, dynamic>>> finalsSessionAggregates(
      {String? sessionId}) async {
    if (!available) return const [];
    final filt = sessionId == null
        ? ''
        : '&session_id=eq.${Uri.encodeQueryComponent(sessionId)}';
    final res = await auth.rest('GET',
        'v_finals_session_aggregates?select=*&order=session_id.asc$filt');
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  /// Линия прогресса финала (накопительные сумма/среднее по выстрелам).
  Future<List<Map<String, dynamic>>> finalsProgress(String sessionId) async {
    if (!available) return const [];
    final res = await auth.rest(
        'GET',
        'v_finals_progress?select=*&session_id=eq.${Uri.encodeQueryComponent(sessionId)}'
            '&order=athlete_id.asc,shot_index.asc');
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  /// Агрегаты по тренировке/серии (VIEW). exerciseId — id тренировки.
  Future<List<Map<String, dynamic>>> trainingAggregates(
      {String? exerciseId}) async {
    if (!available) return const [];
    final filt = exerciseId == null
        ? ''
        : '&exercise_id=eq.${Uri.encodeQueryComponent(exerciseId)}';
    final res = await auth.rest('GET',
        'v_training_exercise_aggregates?select=*&order=exercise_id.asc$filt');
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  /// Линия прогресса тренировки: накопительные сумма/среднее по выстрелам.
  Future<List<Map<String, dynamic>>> trainingProgress(String exerciseId) async {
    if (!available) return const [];
    final res = await auth.rest(
        'GET',
        'v_training_progress?select=*&exercise_id=eq.${Uri.encodeQueryComponent(exerciseId)}'
            '&order=shot_no.asc');
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) Map<String, dynamic>.from(r),
    ];
  }
}
