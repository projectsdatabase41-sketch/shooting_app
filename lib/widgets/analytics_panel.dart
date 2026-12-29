import 'dart:math' as math;

import 'stats_blocks.dart';
import 'package:provider/provider.dart';
import '../state/app_data_store.dart';
import 'package:flutter/material.dart';
import '../logic/shot_analytics.dart';
import '../models/shot.dart';
import '../models/target_face.dart';
import '../painters/analytics_painters.dart';
import '../painters/multi_mode_chart_painter.dart';
import '../painters/score_graph_painter.dart';
import '../theme/app_theme.dart';
import 'empty_state.dart';
import 'section_header.dart';
import 'stat_tile.dart';
import '../i18n/i18n.dart';

/// Единый блок разбора стрельбы по ЛЮБОМУ набору выстрелов.
///
/// Ключевая идея (по замечанию пользователя «мало данных, лучше вывести
/// по нескольким графикам… за все тренировки, за упражнения, за
/// конкретную тренировку, за конкретную серию»): срез задаётся снаружи,
/// а панель везде одна и та же. Экран статистики подставляет сюда
/// выстрелы выбранного среза, экран мишени — выстрелы текущей
/// тренировки или одной её серии. Никакой отдельной «статистики
/// тренировки» и «статистики серии» в коде нет — есть один блок и
/// разные списки выстрелов.
///
/// `dynamics` — график динамики, который у каждого среза свой по смыслу:
/// на срезе «все тренировки» это сумма за тренировку, внутри одной
/// тренировки — результат каждого выстрела. Панель не пытается угадать
/// его сама, а получает готовым.
class AnalyticsPanel extends StatefulWidget {
  final List<Shot> shots;
  final TargetFace face;

  /// Заголовок и точки графика динамики. `null` — не показывать блок
  /// динамики (например, когда в срезе одна серия из 10 выстрелов и
  /// динамика дублировала бы разбор по выстрелам).
  ///
  /// Список: по нажатию на график панель переключает режим — сумма,
  /// средний выстрел, лучшая и худшая серия. Один элемент — переключать
  /// нечего, подсказка о нажатии не показывается.
  final List<AnalyticsDynamics>? dynamics;

  /// Показывать ли блок «по сериям». На срезе одной серии он не нужен.
  final bool showSeries;

  /// Непустой текст = в срез попали выстрелы по РАЗНЫМ мишеням.
  ///
  /// Тогда геометрические показатели (СТП, кучность, разброс по часам)
  /// не выводятся вовсе: координаты в мм на мишени 10 м и на мишени
  /// 50 м несопоставимы, и «средняя точка попадания» по ним — просто
  /// неверное число. Габариты и очки при этом сопоставимы (десятка есть
  /// у всех мишеней), поэтому они остаются.
  final String? mixedFacesNote;

  /// Срез ограничен ОДНОЙ тренировкой (или одной её серией).
  ///
  /// Знает об этом только экран статистики: у панели нет id тренировки,
  /// выстрел её не хранит. Поэтому признак передаётся снаружи — так на
  /// срезе «Тренировка» из обзора убирается карточка «По месяцам»
  /// (отзыв владельца 22.11, пункт 2: «по месяцам график не нужно — тут
  /// же мы по этой тренировке смотрим»).
  ///
  /// Параметр необязательный: экраны, которые его ещё не передают,
  /// продолжают работать, а панель дополнительно распознаёт такой срез
  /// по динамике.
  final bool sessionScoped;

  const AnalyticsPanel({
    super.key,
    required this.shots,
    required this.face,
    this.dynamics,
    this.showSeries = true,
    this.mixedFacesNote,
    this.sessionScoped = false,
  });

  @override
  State<AnalyticsPanel> createState() => _AnalyticsPanelState();
}

class _AnalyticsPanelState extends State<AnalyticsPanel> {
  /// Текущий режим графика динамики. Живёт в состоянии панели, а не в
  /// родителе: это чисто способ посмотреть на те же данные, менять
  /// срез он не должен.
  int _mode = 0;

  /// Режим единого графика с переключением тапом (отзыв 29.12):
  /// 0 — стабильность результата, 1 — отклонения, 2 — корреляция.
  int _chartMode = 0;

  List<Shot> get shots => widget.shots;
  TargetFace get face => widget.face;
  bool get showSeries => widget.showSeries;
  String? get mixedFacesNote => widget.mixedFacesNote;

  // Геттеры showMonths/_sessionScopedSlice удалены вместе с блоком «Обзор»
  // (отзыв владельца 23.11 №3) — нужны они были только ему.

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = AppTheme.accentFor(cs);

    if (shots.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: EmptyState(
          icon: Icons.query_stats,
          text: tr('В этом срезе пока нет выстрелов'),
        ),
      );
    }

    final a = ShotAnalytics(shots, face);
    final modes = widget.dynamics ?? const <AnalyticsDynamics>[];
    // Данные единого графика — зачётные выстрелы среза (как в отчёте).
    final counted = shots.where((s) => s.counts).toList();
    final chartShots = counted.isEmpty ? shots : counted;
    // СТП серий (мм от центра мишени) для режима «стабильность»: средняя
    // точка каждой серии. При смешанных мишенях мм несопоставимы — не даём.
    final seriesMm = <double>[];
    final seriesCenter = <double>[];
    if (mixedFacesNote == null) {
      final bySeries = <int, List<Shot>>{};
      for (final s in chartShots) {
        bySeries.putIfAbsent(s.seriesNo, () => []).add(s);
      }
      var run = 0;
      for (final list in bySeries.values) {
        run += list.length;
        seriesCenter.add(run - list.length / 2.0 + 0.5);
        var sx = 0.0, sy = 0.0;
        for (final sh in list) {
          sx += sh.xMm;
          sy += sh.yMm;
        }
        final mx = sx / list.length;
        final my = sy / list.length;
        seriesMm.add(math.sqrt(mx * mx + my * my));
      }
    }
    // Режим мог «уехать» за границы, если срез сменился на такой, где
    // вариантов меньше (в одной серии нечего сравнивать по сериям).
    final mode = modes.isEmpty ? 0 : _mode % modes.length;

    final blocks = <(String, Widget)>[
      // Блок «Обзор» (bento: итог, серии, габариты, месяцы) удалён
      // (отзыв владельца 23.11 №3: «убрать из статистики … полностью,
      // они тут лишние»).
      if (modes.isNotEmpty)
        ('dynamics', _block(
          title: modes[mode].title,
          subtitle: modes.length > 1
              ? tr('{p} · нажмите, чтобы сменить', {'p': modes[mode].subtitle})
              : modes[mode].subtitle,
          child: GestureDetector(
            onTap: modes.length > 1 ? () => setState(() => _mode = mode + 1) : null,
            child: _chartCard(
              height: modes[mode].verticalXLabels ? 220 : 190,
              child: CustomPaint(
                painter: ScoreGraphPainter(
                  shots: modes[mode].points,
                  lineColor: accent,
                  axisColor: cs.onSurfaceVariant,
                  maxY: modes[mode].maxY,
                  minY: modes[mode].effectiveMinY,
                  yTickStep: (modes[mode].maxY - modes[mode].effectiveMinY) / 5,
                  xLabels: modes[mode].xLabels,
                  verticalXLabels: modes[mode].verticalXLabels,
                  labelLast: modes[mode].labelLast,
                  fadeAge: modes[mode].fadeAge,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        )),
      if (shots.length > 1) ('tempo', TempoBlock(shots: shots)),
      ('dist', _block(
        // У разбивки по десятым подписи нет намеренно: заголовок
        // «Распределение внутри десятки» и сами подписи 10.9…10.0
        // говорят всё сами.
        title: a.allInTen ? tr('Распределение внутри десятки') : tr('Распределение по габаритам'),
        subtitle: '',
        child: _chartCard(
          height: _ringChartHeight(a),
          child: CustomPaint(
            painter: RingDistributionPainter(
              rows: _distributionRows(a),
              barColor: cs.primary,
              axisColor: cs.onSurfaceVariant,
              labelWidth: a.allInTen ? 32 : 22,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      )),
      if (mixedFacesNote != null)
        ('group', _noteCard(context, mixedFacesNote!))
      else
        ('group', _block(
          title: tr('СТП и кучность'),
          subtitle: _groupSubtitle(a),
          child: _chartCard(
            height: 240,
            child: Row(
              children: [
                Expanded(
                  child: CustomPaint(
                    painter: GroupScatterPainter(
                      shots: shots,
                      face: face,
                      meanPointMm: a.meanPoint,
                      meanRadiusMm: a.meanRadiusMm,
                      spreadCenterMm: a.spreadCircleCenterMm,
                      spreadRadiusMm: a.extremeSpreadMm == null ? null : a.extremeSpreadMm! / 2,
                      cep50Mm: a.cepRadiusMm(0.5),
                      cep90Mm: a.cepRadiusMm(0.9),
                      // Номера — только когда выстрелов немного: на
                      // тысяче цифры превращаются в серую кашу.
                      showNumbers: shots.length <= 30,
                      shotColor: cs.primary,
                      meanColor: accent,
                      ringColor: cs.onSurfaceVariant,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(width: 140, child: _groupLegend(context, a, accent)),
              ],
            ),
          ),
        )),
      // Отзыв 29.12: один график с переключением тапом — стабильность
      // результата / отклонения выстрелов / корреляция (как в отчёте по
      // тренировке). Прежние карточки «Стабильность выстрелов» и
      // «Результат по сериям» объединены в этот блок.
      if (showSeries && chartShots.length >= 2)
        ('charts', _block(
          title: _chartModeTitle(),
          subtitle: tr('Нажмите, чтобы переключить: {a} → {b} → {c}', {
            'a': tr('стабильность'),
            'b': tr('отклонения'),
            'c': tr('корреляция'),
          }),
          child: GestureDetector(
            onTap: () => setState(() => _chartMode = (_chartMode + 1) % 3),
            child: _chartCard(
              height: 220,
              child: CustomPaint(
                painter: MultiModeChartPainter(
                  mode: _chartMode,
                  counting: chartShots,
                  seriesMm: seriesMm,
                  seriesCenter: seriesCenter,
                  scoreColor: cs.primary,
                  stpColor: cs.tertiary,
                  axisColor: cs.onSurfaceVariant,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        )),
    ];
    blocks.insert(0, ('tiles', _tiles(context, a, accent)));
    final ordered = _ordered(blocks);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Горизонтальная ориентация — карточки в два столбца вместо
        // одной длинной ленты (решение пользователя): на развёрнутом
        // экране лента графиков уходила далеко за пределы видимого.
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = MediaQuery.orientationOf(context) == Orientation.landscape && constraints.maxWidth > 600;
            if (!wide) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final b in ordered) Padding(padding: const EdgeInsets.only(bottom: 24), child: b.$2)],
              );
            }
            const gap = 16.0;
            final colWidth = (constraints.maxWidth - gap) / 2;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [for (final b in ordered) SizedBox(width: colWidth, child: b.$2)],
            );
          },
        ),
      ],
    );
  }

  // ---- Порядок и включённость блоков: настраиваются кнопкой в шапке (stats_blocks.dart) ----
  @override
  void initState() {
    super.initState();
    StatsBlocks.revision.addListener(_onBlocksChanged);
  }

  @override
  void dispose() {
    StatsBlocks.revision.removeListener(_onBlocksChanged);
    super.dispose();
  }

  void _onBlocksChanged() {
    if (mounted) setState(() {});
  }

  List<(String, Widget)> _ordered(List<(String, Widget)> blocks) {
    final db = context.read<AppDataStore>().db;
    final pref = StatsBlocks.order(db);
    final out = [for (final b in blocks) if (StatsBlocks.visible(db, b.$1)) b];
    out.sort((x, y) => pref.indexOf(x.$1).compareTo(pref.indexOf(y.$1)));
    return out;
  }

  /// Заголовок + подпись + карточка одним блоком — единица раскладки:
  /// в альбомной ориентации такие блоки идут по два в ряд (см. build()).
  Widget _block({required String title, required String subtitle, required Widget child}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title: title, subtitle: subtitle),
        const SizedBox(height: 12),
        child,
      ],
    );
  }

  Widget _tiles(BuildContext context, ShotAnalytics a, Color accent) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // Отзыв владельца 22.11, пункт 5: плитки «Выстрелов» больше нет — она
    // повторяла размер среза, который и так виден по графикам. Три
    // оставшиеся плитки идут 2 + 1: три в ряд на телефоне не помещаются
    // (значение «27.3 / 273» уже переносилось).
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: StatTile(
                icon: Icons.functions,
                label: tr('Сумма'),
                value: '${a.total.toStringAsFixed(1)} / ${a.totalWhole}',
                hint: tr('с десятыми / целыми'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: StatTile(
                icon: Icons.speed_outlined,
                label: tr('Средний'),
                value: a.average.toStringAsFixed(2),
                hint: tr('мин {p} · макс {p2}', {'p': a.worst.toStringAsFixed(1), 'p2': a.best.toStringAsFixed(1)}),
                accent: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              // Счётчик десяток заменён на отклонение СТП по осям: у
              // стрелка, который кладёт всё в десятку, счётчик всегда
              // равен числу выстрелов и не говорит ни о чём. А X и Y —
              // это прямо поправка, которую надо ввести прицелом.
              child: StatTile(
                icon: Icons.control_camera_outlined,
                label: tr('Отклонение СТП'),
                value: mixedFacesNote != null ? '—' : _meanXyText(a),
                // Отзыв 30: стрелка направления — цветом кнопок и по часам
                // (шаг 1 час), а не emoji-стрелкой в тексте.
                valueWidget: mixedFacesNote != null
                    ? null
                    : Row(mainAxisSize: MainAxisSize.min, children: [
                        Transform.rotate(
                          angle: math.atan2(a.meanPoint.dx, -a.meanPoint.dy),
                          child: Icon(Icons.north, size: 20, color: cs.primary),
                        ),
                        const SizedBox(width: 4),
                        Text(_meanXyText(a),
                            style: theme.textTheme.headlineMedium?.copyWith(color: accent)),
                        const SizedBox(width: 6),
                        Text(tr('{n} ч', {'n': '${_clockHour(a.meanPoint)}'}),
                            style: theme.textTheme.titleSmall
                                ?.copyWith(color: cs.onSurfaceVariant)),
                      ]),
                // Под цифрами — «X / Y», а не словами: порядок величин
                // важнее их пересказа, а сторону показывает стрелка
                // рядом с числами.
                hint: mixedFacesNote != null ? tr('мишени разные') : 'X / Y',
                accent: true,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Отклонение СТП по осям со знаком: «X +0.4  Y −1.2».
  ///
  /// Минус — типографский, а не дефис: в столбце цифр дефис читается
  /// как перенос.
  static String _meanXyText(ShotAnalytics a) {
    String v(double x) {
      final s = x.abs().toStringAsFixed(1);
      if (x > 0.05) return '+$s';
      if (x < -0.05) return '−$s';
      return '0.0';
    }

    // Отзыв 30: без emoji-стрелки — направление рисует виджет-стрелка в
    // плитке «Отклонение СТП» (цвет кнопок, часы с шагом 1 час).
    return '${v(a.meanPoint.dx)} / ${v(a.meanPoint.dy)}';
  }

  /// Заголовок текущего режима единого графика (отзыв 29.12).
  String _chartModeTitle() => switch (_chartMode) {
        0 => tr('График стабильности результата'),
        1 => tr('График отклонений выстрелов'),
        2 => tr('График корреляции'),
        _ => '',
      };

  /// Строки гистограммы: обычно по габаритам, а если все выстрелы легли
  /// в десятку — по десятым внутри неё.
  List<({String label, int count})> _distributionRows(ShotAnalytics a) {
    if (a.allInTen) {
      final counts = a.tenDecimalCounts;
      return [
        for (var d = 9; d >= 0; d--)
          (label: (10 + d / 10).toStringAsFixed(1), count: counts[d] ?? 0),
      ];
    }
    final min = _minRing(a);
    return [
      for (var r = 10; r >= min; r--) (label: '$r', count: a.ringCounts[r] ?? 0),
    ];
  }

  Widget _groupLegend(BuildContext context, ShotAnalytics a, Color accent) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final spread = a.extremeSpreadMm;

    Widget row(String label, String value, {Color? color}) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            Text(value, style: theme.textTheme.titleSmall?.copyWith(color: color ?? cs.onSurface)),
          ],
        ),
      );
    }

    final cep50 = a.cepRadiusMm(0.5);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Отзыв 30: стрелка цвета кнопок и часы вместо emoji-стрелки.
        _offsetRow(context, a, accent),
        // «Средний разброс» был размытым термином: под разбросом
        // понимают и это, и поперечник. Радиус СТП (Mean Radius) —
        // общепринятое название именно этой величины.
        row(tr('Радиус СТП'), tr('{p} мм', {'p': a.meanRadiusMm.toStringAsFixed(1)})),
        if (cep50 != null) row(tr('Половина в'), tr('{p} мм', {'p': cep50.toStringAsFixed(1)})),
        row(
          tr('Поперечник'),
          spread == null
              ? tr('— (>{extremeSpreadLimit} выстр.)', {'extremeSpreadLimit': ShotAnalytics.extremeSpreadLimit})
              : tr('{p} мм', {'p': spread.toStringAsFixed(1)}),
        ),
      ],
    );
  }

  /// Час направления смещения СТП (1..12, 12 — вверх), шаг — 1 час.
  int _clockHour(Offset mm) {
    final deg = math.atan2(mm.dx, mm.dy) * 180 / math.pi;
    final h = ((deg < 0 ? deg + 360 : deg) / 30).round() % 12;
    return h == 0 ? 12 : h;
  }

  Widget _offsetRow(BuildContext context, ShotAnalytics a, Color accent) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final mm = a.meanOffsetMm;
    final txt = tr('{p} мм', {'p': mm.toStringAsFixed(1)});
    final zero = mm < 0.05;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(tr('Смещение СТП'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.rotate(
                angle: math.atan2(a.meanPoint.dx, -a.meanPoint.dy),
                child: Icon(Icons.north, size: 16, color: cs.primary),
              ),
              const SizedBox(width: 4),
              Text(zero ? txt : tr('{t} · {n} ч', {'t': txt, 'n': '${_clockHour(a.meanPoint)}'}),
                  style: theme.textTheme.titleSmall?.copyWith(color: accent)),
            ],
          ),
        ],
      ),
    );
  }

  String _groupSubtitle(ShotAnalytics a) {
    final spread = a.extremeSpreadMm;
    final base = spread == null
        ? tr('Кольца: радиус СТП и половина попаданий')
        : tr('Пунктир — поперечник {p} мм', {'p': spread.toStringAsFixed(1)});
    if (a.meanOffsetMm < 0.05) return base;
    return tr('{base} · снос {h} ч', {'base': base, 'h': _clockHour(a.meanPoint)});
  }

  /// Нижняя граница гистограммы: показываем до самого низкого габарита,
  /// в который реально попадали, но не меньше пяти строк — иначе на
  /// хорошей серии график из двух полос выглядит обрубком.
  int _minRing(ShotAnalytics a) {
    var min = 10;
    for (final e in a.ringCounts.entries) {
      if (e.value > 0 && e.key < min) min = e.key;
    }
    return math.min(min, 6);
  }

  double _ringChartHeight(ShotAnalytics a) {
    final rows = a.allInTen ? 10 : 10 - _minRing(a) + 1;
    return rows * 22.0 + 8;
  }

  Widget _noteCard(BuildContext context, String text) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Card(
      color: cs.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, size: 16, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
          ],
        ),
      ),
    );
  }

  Widget _chartCard({required double height, required Widget child}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 14, 10),
        child: SizedBox(height: height, child: child),
      ),
    );
  }
}

/// Столбчатый график результатов по сериям + ряд кнопок-легенды.
///
/// На кнопках — КПД серии в % от лучшей (средний результат / максимальный
/// средний × 100). Тап подсвечивает выбранный столбец.
class _SeriesButtons extends StatelessWidget {
  final List<Shot> shots;

  /// Номер выбранной серии; `null` — на графике все серии.
  final int? openSeries;

  /// Переключение открытой серии — состоянием владеет панель, чтобы
  /// перерисовки блока не сбрасывали выбор при смене среза.
  final ValueChanged<int> onToggle;

  const _SeriesButtons({
    required this.shots,
    required this.openSeries,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = AppTheme.accentFor(cs);

    // Группировка та же, что в `ShotAnalytics.seriesStats`, но здесь нужны
    // сами выстрелы: серия выводится списком по номеру выстрела.
    final bySeries = <int, List<Shot>>{};
    for (final s in shots) {
      bySeries.putIfAbsent(s.seriesNo, () => []).add(s);
    }
    final nos = bySeries.keys.toList()..sort();
    if (nos.isEmpty) return const SizedBox.shrink();

    // КПД серии (отзыв 33): средний результат серии в % от лучшей серии.
    final avgOf = <int, double>{
      for (final n in nos)
        n: bySeries[n]!.fold<double>(0, (acc, s) => acc + s.score) / bySeries[n]!.length,
    };
    final stats = [
      for (final n in nos)
        SeriesStat(
          seriesNo: n,
          count: bySeries[n]!.length,
          total: bySeries[n]!.fold<double>(0, (sum, s) => sum + s.score),
        ),
    ];
    final minShot = shots.map((s) => s.score).reduce(math.min);
    final bestAvg = avgOf.values.fold<double>(0, (a, b) => math.max(a, b));
    int kpiOf(int n) => bestAvg <= 0 ? 0 : ((avgOf[n]! / bestAvg) * 100).round();
    final selected = openSeries != null && bySeries.containsKey(openSeries) ? openSeries! : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Один столбец на серию; низ шкалы — чуть ниже худшего выстрела.
            SizedBox(
              height: 180,
              child: CustomPaint(
                painter: SeriesBarsPainter(
                  series: stats,
                  minShot: minShot,
                  maxY: 10.9,
                  barColor: accent,
                  axisColor: cs.onSurfaceVariant,
                  selectedSeries: selected,
                ),
                child: const SizedBox.expand(),
              ),
            ),
            const SizedBox(height: 12),
            // Кнопки-легенда идут друг за другом с переносом: серий бывает
            // и шесть, и десять, а `Row` на телефоне даёт переполнение.
            // На кнопке — номер серии и её КПД в % от лучшей.
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final n in nos) _seriesButton(context, n, kpiOf(n)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Кнопка серии: номер и КПД в % от лучшей серии («1 · 92%»).
  /// Нажатая подсвечивается акцентом темы и на столбчатом графике.
  Widget _seriesButton(BuildContext context, int seriesNo, int kpi) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final active = openSeries == seriesNo;

    return OutlinedButton(
      onPressed: () => onToggle(seriesNo),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        foregroundColor: active ? cs.primary : cs.onSurface,
        backgroundColor: active ? cs.primary.withValues(alpha: 0.14) : null,
        side: BorderSide(
          color: active ? cs.primary : cs.outlineVariant.withValues(alpha: 0.6),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.radiusMedium)),
      ),
      child: Text(
        // Номер серии и КПД в % от лучшей серии — «1 · 92%» (отзыв 33).
        '$seriesNo · $kpi%',
        style: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Отдельный график темпа: разница во времени между соседними выстрелами.
/// Если все времена совпали (типично для импорта PDF), график не показываем.
class TempoBlock extends StatelessWidget {
  final List<Shot> shots;

  const TempoBlock({super.key, required this.shots});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = AppTheme.accentFor(cs);
    final ordered = [...shots]..sort((a, b) => a.time.compareTo(b.time));
    final deltas = [
      for (var i = 1; i < ordered.length; i++)
        ordered[i].time.difference(ordered[i - 1].time).inMilliseconds / 1000.0,
    ];
    final invalid = deltas.isEmpty ||
        deltas.every((d) => d.abs() < 0.001) ||
        deltas.any((d) => d < 0);
    final points = [
      for (var i = 0; i < deltas.length; i++)
        ordered[i + 1].copyWith(id: 'tempo_${ordered[i + 1].id}', score: deltas[i]),
    ];
    final maxDelta = deltas.isEmpty ? 1.0 : deltas.reduce(math.max);
    final maxY = niceMax(math.max(maxDelta, 1.0));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: tr('Темп выстрелов'),
          subtitle: tr('Разница во времени между выстрелами, с'),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 14, 10),
            child: SizedBox(
              height: 180,
              child: invalid
                  ? Center(
                      child: Text(
                        tr('Время выстрелов ошибочное'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    )
                  : CustomPaint(
                      painter: ScoreGraphPainter(
                        shots: points,
                        lineColor: accent,
                        axisColor: cs.onSurfaceVariant,
                        maxY: maxY,
                        minY: 0,
                        yTickStep: maxY / 5,
                        xLabels: [
                          for (var i = 1; i < ordered.length; i++)
                            '${ordered[i].shotNumber}',
                        ],
                      ),
                      child: const SizedBox.expand(),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Описание графика динамики для конкретного среза.
class AnalyticsDynamics {
  final String title;
  final String subtitle;

  /// Подписи по оси X — по одной на точку. `null` — порядковый номер.
  final List<String>? xLabels;

  /// Рисовать подписи X вертикально: даты в строку не помещаются.
  final bool verticalXLabels;

  /// Точки графика. `ScoreGraphPainter` принимает `List<Shot>`, поэтому
  /// для срезов «по тренировкам» сюда кладутся синтетические выстрелы,
  /// у которых `score` — сумма за тренировку (координаты painter'ом не
  /// используются).
  final List<Shot> points;

  final double maxY;

  /// Низ шкалы. `null` — посчитать по точкам (на балл ниже худшей).
  final double? minY;

  /// Подписать на графике последние N точек (отзыв 16): в срезе «по сериям»
  /// подписи всех серий сливаются. `null` — подписывать все.
  final int? labelLast;

  /// Тусклее к началу, ярче к концу (отзыв 16).
  final bool fadeAge;

  const AnalyticsDynamics({
    required this.title,
    required this.subtitle,
    required this.points,
    required this.maxY,
    this.minY,
    this.labelLast,
    this.fadeAge = false,
    this.xLabels,
    this.verticalXLabels = false,
  });

  /// Низ шкалы: заданный явно или вычисленный по точкам.
  ///
  /// Шаг берётся от масштаба ряда: у результатов выстрелов (до 10.9) —
  /// один балл, у сумм за тренировку (сотни) — десять, иначе подрезка
  /// была бы незаметной.
  double get effectiveMinY =>
      minY ?? axisMin(points.map((p) => p.score), step: maxY > 30 ? 10 : 1);
}
