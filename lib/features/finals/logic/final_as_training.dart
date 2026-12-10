import '../../../models/exercise.dart';
import '../../../models/shot.dart';
import '../../../models/training_session.dart';
import '../../../state/app_data_store.dart';
import 'final_comparison.dart';

/// Финал как **расчётная** тренировка для сложности ботов.
///
/// Боты в финале считаются по истории тренировок на мишени финала: мишень
/// задаёт дистанцию и калибр, название упражнения — изготовку («лёжа»,
/// «с колена», «стоя»). Если человек только что отстрелял финал лучше своих
/// тренировок, но это его настоящий уровень, ему нужно сказать приложению:
/// «считай вот это» — иначе боты следующих финалов останутся по старой,
/// заниженной истории.
///
/// Действие чисто локальное: из выстрелов финала создаётся обычная
/// завершённая тренировка на том же упражнении (то есть с той же изготовкой,
/// дистанцией и калибром), и она попадает и в статистику, и в расчёт ботов.
class FinalAsTraining {
  FinalAsTraining._();

  /// Признак в `extra` созданной тренировки — по нему видно, откуда она, и
  /// повторное нажатие не создаёт дубль.
  static const String sourceKey = 'source';
  static const String finalIdKey = 'final_id';
  static const String sourceFinal = 'final';

  static String sessionIdFor(String finalId) => 'final-calc-$finalId';

  /// Этот финал уже стал расчётной тренировкой?
  static bool alreadyCounted(AppDataStore store, String finalId) {
    final id = sessionIdFor(finalId);
    return store.sessions.any((s) => s.id == id) ||
        store.sessions.any((s) => '${s.extra?[finalIdKey] ?? ''}' == finalId);
  }

  /// Упражнение, к которому привяжется тренировка: то же, что стреляли в
  /// финале — на этой мишени. Оно и задаёт изготовку (название), дистанцию и
  /// калибр (мишень/справочник).
  static Exercise? exerciseOf(AppDataStore store, String face) =>
      store.activeExercises.where((e) => e.targetFaceCode == face).firstOrNull;

  /// Можно ли вообще сделать финал расчётным; `null` — можно.
  static String? blocker(AppDataStore store, String finalId, Map<String, dynamic> record) {
    if (alreadyCounted(store, finalId)) return 'Этот финал уже в расчёте ботов';
    if (FinalComparison.myShots(record).isEmpty) return 'В финале нет ваших выстрелов';
    if (exerciseOf(store, '${record['face']}') == null) {
      return 'На этой мишени нет упражнения — добавьте упражнение, иначе непонятны изготовка, дистанция и калибр';
    }
    return null;
  }

  /// Сохранить финал как расчётную тренировку. Возвращает текст ошибки или
  /// `null` при успехе.
  static String? makeCountable(
    AppDataStore store, {
    required String finalId,
    required Map<String, dynamic> record,
  }) {
    final blockerText = blocker(store, finalId, record);
    if (blockerText != null) return blockerText;
    final face = '${record['face']}';
    final ex = exerciseOf(store, face)!;
    final standings = (record['standings'] as List? ?? const []).cast<Map<String, dynamic>>();
    final me = standings.where((e) => e['user'] == true).firstOrNull;
    final finished = DateTime.tryParse('${record['finishedAt']}')?.toLocal() ?? DateTime.now();
    final shots = <Shot>[];
    for (final s in (record['shots'] as List? ?? const []).cast<Map<String, dynamic>>()) {
      if (s['who'] != me?['id'] || s['so'] == true) continue; // пристрелка не в зачёт
      final x = (s['x'] as num?)?.toDouble() ?? 0;
      final y = (s['y'] as num?)?.toDouble() ?? 0;
      shots.add(Shot(
        id: '${sessionIdFor(finalId)}-${shots.length + 1}',
        shotNumber: shots.length + 1,
        seriesNo: 1,
        xMm: x,
        yMm: y,
        score: (s['s'] as num?)?.toDouble() ?? 0,
        time: finished,
        counts: true,
      ));
    }
    if (shots.isEmpty) return 'В финале нет ваших выстрелов';
    store.upsertSession(TrainingSession(
      id: sessionIdFor(finalId),
      exerciseId: ex.id,
      targetFaceCode: face,
      status: SessionStatus.finished,
      startedAt: finished,
      finishedAt: finished,
      shots: shots,
      extra: {
        sourceKey: sourceFinal,
        finalIdKey: finalId,
        // Изготовка, дистанция и калибр не дублируются полем: они уже
        // однозначно заданы упражнением (название) и мишенью (справочник).
        'exercise': ex.name,
        'face': face,
      },
    ));
    return null;
  }
}
