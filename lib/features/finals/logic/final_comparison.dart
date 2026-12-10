import '../../../models/exercise.dart';
import '../../../models/training_session.dart';
import 'plausibility.dart';

/// Сравнение результата финала с тренировками — с памятью о том, что именно
/// сравнивали.
///
/// Проверка правдоподобия сама по себе безликая: она говорит «выше тренировок»,
/// а человек не видит, какие тренировки взяты и сколько в них выстрелов. Здесь
/// тот же расчёт, но вместе со списком тренировок: он сохраняется в записи
/// финала (`comparedSessionIds`) и показывается в итогах.
class FinalComparison {
  const FinalComparison({
    required this.face,
    required this.sessionIds,
    required this.trainingShots,
    required this.finalShots,
    required this.verdict,
  });

  /// Мишень, по которой сравнивали (стрелковые дисциплины на разных мишенях
  /// между собой не сравниваются).
  final String face;

  /// Тренировки, чьи зачётные выстрелы попали в сравнение.
  final List<String> sessionIds;

  /// Сколько зачётных выстрелов тренировок участвовало.
  final int trainingShots;

  /// Выстрелы финала (без пристрелки).
  final List<double> finalShots;

  final Plausibility verdict;

  /// Меньше этого числа выстрелов — сравнение ничего не значит, судить нельзя.
  static const int minTrainingShots = 30;

  bool get enoughData => trainingShots >= minTrainingShots;
  bool get suspicious => verdict == Plausibility.suspicious;

  /// Собрать сравнение: тренировки **помеченных упражнений** на этой мишени
  /// против выстрелов финала.
  ///
  /// Не всякое упражнение показывает уровень: «стрельба на одной ноге» или
  /// работа без костюма дают заниженные результаты. Если их пустить в
  /// сравнение, честный финал выглядел бы «выше тренировок», а боты — стреляли
  /// бы по самодельному упражнению. Поэтому в расчёт идёт только то, что
  /// спортсмен сам пометил эмблемой у упражнения (`Exercise.calcForBots`).
  static FinalComparison of(
    Iterable<TrainingSession> sessions, {
    required Iterable<Exercise> exercises,
    required String face,
    required List<double> finalShots,
  }) {
    final marked = {
      for (final e in exercises)
        if (e.calcForBots) e.id
    };
    final picked = <TrainingSession>[];
    final training = <double>[];
    for (final s in sessions) {
      if (s.targetFaceCode != face) continue;
      if (!marked.contains(s.exerciseId)) continue;
      final shots = [for (final sh in s.countingShots) sh.score];
      if (shots.isEmpty) continue;
      picked.add(s);
      training.addAll(shots);
    }
    return FinalComparison(
      face: face,
      sessionIds: [for (final s in picked) s.id],
      trainingShots: training.length,
      finalShots: finalShots,
      verdict: checkPlausibility(training, finalShots),
    );
  }

  /// Сравнение по уже записанному финалу: свои выстрелы берутся из протокола.
  static FinalComparison ofRecord(
    Iterable<TrainingSession> sessions,
    Map<String, dynamic> record, {
    required Iterable<Exercise> exercises,
  }) =>
      of(sessions,
          exercises: exercises,
          face: '${record['face']}',
          finalShots: myShots(record));

  /// Свои зачётные выстрелы из записи финала.
  static List<double> myShots(Map<String, dynamic> record) {
    final standings = (record['standings'] as List? ?? const []).cast<Map<String, dynamic>>();
    final me = standings.where((e) => e['user'] == true).firstOrNull;
    if (me == null) return const [];
    return [
      for (final s in (record['shots'] as List? ?? const []).cast<Map<String, dynamic>>())
        if (s['who'] == me['id'] && s['so'] != true) (s['s'] as num).toDouble()
    ];
  }

  /// Вписать в запись финала, что сравнивали. Возвращает ту же запись, чтобы
  /// вызов читался одной строкой при сохранении.
  Map<String, dynamic> writeTo(Map<String, dynamic> record) {
    record['comparedSessionIds'] = sessionIds;
    record['plausibility'] = verdict.name;
    return record;
  }
}
