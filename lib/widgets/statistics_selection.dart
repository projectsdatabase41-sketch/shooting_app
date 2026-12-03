import '../models/shot.dart';
import '../models/target_face.dart';
import 'analytics_panel.dart';

/// Общий срез статистики для спортсмена и тренера: раньше класс `_Selection`
/// был продублирован в двух экранах и мог разойтись (аудит DeepSeek).
class StatisticsSelection {
  final List<Shot> shots;
  final TargetFace face;
  final List<AnalyticsDynamics>? dynamics;
  final bool showSeries;
  final String? mixedFacesNote;

  const StatisticsSelection({
    required this.shots,
    required this.face,
    this.dynamics,
    this.showSeries = true,
    this.mixedFacesNote,
  });
}
