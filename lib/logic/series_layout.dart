import '../models/exercise.dart';
import '../models/shot.dart';
import '../models/series_spec.dart';

/// Раскладка выстрелов по сериям для отображения и статистики.
///
/// Источник истины — зачётные выстрелы и описание серий, а не сохранённый
/// `seriesNo`: пристрелка не занимает номер серии и не съедает лимит,
/// серия 1 начинается с первого зачётного выстрела (отзыв 02.12).
class SeriesLayout {
  /// Зачётные серии по порядку; в каждой — выстрелы этой серии.
  final List<List<Shot>> series;

  /// Пристрелочные выстрелы (counts = false), в нумерации не участвуют.
  final List<Shot> sighting;

  /// Выстрелы сверх суммы зачётных серий — «лишние», вне статистики.
  final List<Shot> extra;

  const SeriesLayout({
    required this.series,
    required this.sighting,
    required this.extra,
  });

  Iterable<Shot> get countingShots => series.expand((s) => s);
  int get expectedSeries => series.length;
  bool get allSeriesPresent =>
      series.isNotEmpty && series.every((s) => s.isNotEmpty);
}

SeriesLayout layoutSeries(
  List<SeriesSpec> specs,
  List<Shot> shots, {
  int seriesSize = 0,
  int totalShots = 0,
}) {
  final counting = shots.where((s) => s.counts).toList()
    ..sort((a, b) => a.shotNumber.compareTo(b.shotNumber));
  final sighting = shots.where((s) => !s.counts).toList()
    ..sort((a, b) => a.shotNumber.compareTo(b.shotNumber));
  final counted = specs.where((s) => s.counts).toList();

  final buckets = <List<Shot>>[];
  var i = 0;
  if (counted.isNotEmpty) {
    for (final spec in counted) {
      final take = (spec.shotCount ?? seriesSize);
      final bucket = <Shot>[];
      if (take <= 0) {
        // Без ограничения — забираем остаток, это последняя «открытая» серия.
        while (i < counting.length) {
          bucket.add(counting[i++]);
        }
      } else {
        while (bucket.length < take && i < counting.length) {
          bucket.add(counting[i++]);
        }
      }
      buckets.add(bucket);
    }
  } else if (seriesSize > 0) {
    final expected = totalShots > 0 ? (totalShots / seriesSize).ceil() : 0;
    for (var n = 0; n < expected; n++) {
      final bucket = <Shot>[];
      while (bucket.length < seriesSize && i < counting.length) {
        bucket.add(counting[i++]);
      }
      buckets.add(bucket);
    }
  } else {
    buckets.add(counting);
    i = counting.length;
  }

  final extra = i < counting.length ? counting.sublist(i) : <Shot>[];
  return SeriesLayout(series: buckets, sighting: sighting, extra: extra);
}

/// Удобный вариант от упражнения.
SeriesLayout layoutExercise(Exercise exercise, List<Shot> shots) => layoutSeries(
      exercise.series,
      shots,
      seriesSize: exercise.seriesSize,
      totalShots: exercise.totalShots,
    );

/// Зачётные серии тренировки по раскладке «описание серий + число выстрелов»:
/// только непустые, по порядку. Это единственный источник для подсчёта серий
/// в статистике и на экранах истории (отзыв 26: «подсчёт серий должен быть
/// везде из кол-ва выстрелов серий и самих серий»).
List<List<Shot>> countingSeriesOf(Exercise exercise, List<Shot> shots) => [
      for (final s in layoutExercise(exercise, shots).series)
        if (s.isNotEmpty) s,
    ];

/// Те же зачётные выстрелы, но с номером серии по раскладке (1..N).
///
/// Пристрелка и «лишние» выстрелы сверх задания сюда не попадают — они не
/// серии и в подсчёте серий участвовать не должны. Нужен там, где дальше
/// группируют по `shot.seriesNo` (панели аналитики, графики, списки серий):
/// сохранённый в базе номер мог устареть после правки/удаления выстрелов.
List<Shot> shotsWithCountingSeries(Exercise exercise, List<Shot> shots) {
  final layout = layoutExercise(exercise, shots);
  final out = <Shot>[];
  for (var i = 0; i < layout.series.length; i++) {
    for (final s in layout.series[i]) {
      out.add(s.copyWith(seriesNo: i + 1));
    }
  }
  return out..sort((a, b) => a.shotNumber.compareTo(b.shotNumber));
}

/// Отзыв 35: сквозные номера ЗАЧЁТНЫХ выстрелов подряд — 1–10 (серия 1),
/// 11–20 (серия 2) и т.д. Не зависят от пристрелки/лишних (shotNumber в
/// сессии сквозной по всем выстрелам, поэтому в отчётах «Серия 1» начиналась
/// с номера 14 и т.п.).
Map<String, int> countingOrdinals(SeriesLayout layout) {
  final out = <String, int>{};
  var n = 0;
  for (final s in layout.series) {
    for (final sh in s) {
      // Отзыв 30.12: нумеруем ТОЛЬКО зачётные выстрелы — пристрелка не
      // должна сдвигать номера (иначе последний выстрел показывался как 10
      // вместо 60).
      if (!sh.counts) continue;
      out[sh.id] = ++n;
    }
  }
  return out;
}
