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
