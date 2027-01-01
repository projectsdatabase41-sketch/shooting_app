import 'dart:typed_data';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../services/diagnostic_mode.dart';
import '../logic/series_layout.dart';
import '../models/exercise.dart';
import '../models/shot.dart';
import '../models/target_face.dart';
import '../models/training_session.dart';
import '../state/personalization_view_model.dart';
import '../state/app_data_store.dart';
import '../report/training_report_pdf.dart';
import '../logic/save_file.dart';
import '../services/user_profile.dart';
import '../painters/target_painter.dart';
import '../painters/multi_mode_chart_painter.dart';
import '../painters/analytics_painters.dart';
import '../logic/shot_analytics.dart';
import '../models/comment.dart';
import '../services/comments_repository.dart';

/// Отчёт по тренировке: краткий и подробный вид (отзыв 03.12).
/// Пока текстовый отчёт и копирование в буфер; PDF — следующим шагом.
class HistoryReportScreen extends StatefulWidget {
  final TrainingSession session;
  final Exercise exercise;
  final TargetFace face;

  const HistoryReportScreen({
    super.key,
    required this.session,
    required this.exercise,
    required this.face,
  });

  @override
  State<HistoryReportScreen> createState() => _HistoryReportScreenState();
}

class _HistoryReportScreenState extends State<HistoryReportScreen> {
  bool _detailed = false;
  int _graphMode = 0; // 0=стабильность, 1=отклонения, 2=корреляция

  @override
  Widget build(BuildContext context) {
    final colors = context.watch<PersonalizationViewModel>().scheme;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final layout = layoutExercise(widget.exercise, widget.session.shots);
    // Отзыв 35: номера зачётных выстрелов подряд 1…N (без пристрелки).
    final ord = countingOrdinals(layout);
    final counting = layout.countingShots.toList();
    final total = counting.fold<double>(0.0, (a, s) => a + s.score);
    final avg = counting.isEmpty ? 0.0 : total / counting.length;
    final best = counting.isEmpty
        ? 0.0
        : counting.map((s) => s.score).reduce(math.max);
    final worst = counting.isEmpty
        ? 0.0
        : counting.map((s) => s.score).reduce(math.min);
    // Поперечник группы: максимальное расстояние между пробоинами.
    var group = 0.0;
    for (var i = 0; i < counting.length; i++) {
      for (var j = i + 1; j < counting.length; j++) {
        final dx = counting[i].xMm - counting[j].xMm;
        final dy = counting[i].yMm - counting[j].yMm;
        group = math.max(group, math.sqrt(dx * dx + dy * dy));
      }
    }
    // «Центральных» — выстрелы в десятке (10.x), целым числом (как в PDF).
    final centers =
        counting.where((s) => s.score >= 10.0).length;
    final notes = CommentsRepository(context.read<AppDataStore>().db)
        .forSessionAll(widget.session.id);
    // Отзыв 36 (A): текст заметки к выстрелу — в колонку «Отметка» таблицы,
    // а в блоке «Отметки к выстрелам» — номер/направление/значение выстрела.
    final notesByShotText = <String, List<String>>{};
    for (final n in notes) {
      if (n.level == CommentLevel.shot && n.shotId != null) {
        notesByShotText.putIfAbsent(n.shotId!, () => []).add(n.text);
      }
    }
    final shotById = <String, dynamic>{
      for (final s in widget.session.shots) s.id: s
    };
    // График стабильности («Результат по сериям»): очки выстрелов по порядку
    // и СТП каждой серии как расстояние от центра мишени, мм (как в PDF).
    final stpMm = <double>[];
    final stpCenter = <double>[];
    var shotsRun = 0;
    for (final s in layout.series) {
      if (s.isEmpty) continue;
      shotsRun += s.length;
      // Точка серии по оси X — середина её выстрелов.
      stpCenter.add(shotsRun - s.length / 2.0 + 0.5);
      var sx = 0.0, sy = 0.0;
      for (final sh in s) {
        sx += sh.xMm;
        sy += sh.yMm;
      }
      final mx = sx / s.length, my = sy / s.length;
      stpMm.add(math.sqrt(mx * mx + my * my));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Отчёт по тренировке')),
        actions: [
          IconButton(
            tooltip: tr('Скачать PDF'),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: () async {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(tr('Готовлю PDF…'))));
              await _downloadPdf(layout);
            },
          ),
          PopupMenuButton<String>(
            tooltip: tr('Экспорт отчёта'),
            icon: const Icon(Icons.ios_share_outlined),
            onSelected: (v) {
              if (v == 'text') _copy(layout);
              if (v == 'csv') _copyCsv(layout);
              if (v == 'json') _copyJson(layout);
              if (v == 'pdf') _sharePdf(layout);
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'pdf', child: Text(tr('Отправить PDF'))),
              PopupMenuItem(value: 'text', child: Text(tr('Текст в буфер'))),
              PopupMenuItem(value: 'csv', child: Text(tr('CSV в буфер'))),
              PopupMenuItem(value: 'json', child: Text(tr('JSON в буфер'))),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(tr('Краткий'))),
              ButtonSegment(value: true, label: Text(tr('Подробный'))),
            ],
            selected: {_detailed},
            onSelectionChanged: (v) => setState(() => _detailed = v.first),
          ),
          const SizedBox(height: 12),
          // Заголовок отчёта: как титул, а не как абзац текста.
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.exercise.label,
                  style: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                tr('{date} · {face} · серий {n}', {
                  'date': _dateLabel(widget.session.startedAt),
                  'face': widget.face.name,
                  'n': layout.series.length,
                }),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 14),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(total.toStringAsFixed(1),
                    style: theme.textTheme.displaySmall
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    tr('очков · {n} выстр.', {'n': counting.length}),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ]),
            ]),
          ),
          const SizedBox(height: 12),
          // Плитки расчётов.
          Wrap(spacing: 8, runSpacing: 8, children: [
            _statTile(theme, tr('Средний'), avg.toStringAsFixed(1)),
            _statTile(theme, tr('Лучший'), best.toStringAsFixed(1)),
            _statTile(theme, tr('Худший'), worst.toStringAsFixed(1)),
            _statTile(theme, tr('Поперечник'), '${group.toStringAsFixed(1)} мм'),
            _statTile(theme, tr('Центральных'), '$centers'),
          ]),
          const SizedBox(height: 12),
          // Мишень и разбор по сериям: на широком экране — рядом, как просил
          // владелец (отзыв 12: «справа от мишени строки по сериям»), на
          // телефоне — друг под другом.
          LayoutBuilder(builder: (context, box) {
            final wide = box.maxWidth >= 700;
            final target = AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cs.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: CustomPaint(
                  painter: TargetPainter(
                    face: widget.face,
                    colors: colors,
                    visibleShots: layout.countingShots.toList(),
                    selectedShot: null,
                    currentSeriesNo: 1,
                    // Отзыв 29.12 п. 8, 11: крестики центра мишени и СТП
                    // кучи поверх пробоин, кольцо последнего выстрела.
                    showCenterCross: true,
                    showStpCross: true,
                    highlightLastShot: false, // отзыв 29.12: кольцо вокруг последнего выстрела убрать
                    // Отзыв 29.12: сквозные номера зачётных выстрелов —
                    // последний выстрел подписан своим глобальным номером.
                    countingOrdinals: ord,
                    // Отзыв 30 №15: зум по ВСЕМ выстрелам, а не только зачётным —
          // иначе пристрелочные/дальние выходили за кадр и была видна лишь
          // часть (например P11). Показываем все выстрелы, общую кучу.
          zoom: _fitZoom(layout.countingShots.toList()),
                  ),
                ),
              ),
            );
            final series = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr('Результат по сериям'),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: SizedBox(
                    height: 180,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _ReportSeriesBars(
                        series: layout.series,
                        barColor: cs.primary,
                        axisColor: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(tr('График выстрелов'),
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  // Отзыв 36: таблица серий заменена одним графиком с двумя
                  // линиями — очки каждого выстрела (слева) и СТП серий,
                  // мм от центра (справа). Тап переключает 3 режима.
                  child: Column(children: [
                    Text(_graphModeTitle(), style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    GestureDetector(
                      onTap: () => setState(() => _graphMode = (_graphMode + 1) % 3),
                      child: SizedBox(
                        height: 220,
                  width: double.infinity,
                        child: CustomPaint(
                          painter: MultiModeChartPainter(
                            mode: _graphMode,
                            counting: counting,
                            seriesMm: stpMm,
                            seriesCenter: stpCenter,
                            scoreColor: cs.primary,
                            stpColor: cs.tertiary,
                            axisColor: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('Нажмите, чтобы переключить: {a} → {b} → {c}', {
                        'a': tr('стабильность'),
                        'b': tr('отклонения'),
                        'c': tr('корреляция'),
                      }),
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                      textAlign: TextAlign.center,
                    ),
                  ]),
                ),
              ],
            );
            if (!wide) return Column(children: [target, const SizedBox(height: 16), series]);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 5, child: target),
              const SizedBox(width: 16),
              Expanded(flex: 4, child: series),
            ]);
          }),
          // Отзыв 16 (п. 2): СТП — не одна точка на серию, а линия смещения
          // по каждому выстрелу: как двигался центр группы внутри серии.
          Text(tr('СТП по выстрелам'),
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            height: 260,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: ClipRect(
                child: CustomPaint(
                  painter: _StpByShotsPainter(
                    series: [
                      for (final shots in layout.series)
                        [
                          for (final sh in shots)
                            (x: sh.xMm, y: sh.yMm),
                        ]
                    ],
                    color: cs.primary,
                    axis: cs.onSurfaceVariant,
                    // Отзыв 22 (п.6): центр графика — центр мишени, масштаб
                    // фиксирован размером мишени (мм), а не «под данные».
                    radiusMm: widget.face.faceRadiusMm,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          // Отзыв 36 (B, п.6): блок переименован («Профиль стрелка»), радар
          // крупнее, подписи лучей — снаружи по кругу, значения — списком
          // под радаром, текст внутри звезды не рисуется.
          Text(tr('Профиль стрелка'),
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          _buildStarCard(theme, cs, counting, widget.face),
          // Отзыв 36 (A, п.7): в подробном режиме блок «Отметки к выстрелам»
          // не показываем — отметки уже в колонке «Отметка» таблиц серий.
          if (notes.isNotEmpty && !_detailed) ...[
            Text(tr('Отметки к выстрелам'),
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: cs.outlineVariant),
              ),
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final n in notes.take(12))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _noteRow(
                        theme,
                        n,
                        n.shotId == null ? null : shotById[n.shotId],
                        ord,
                        cs,
                      ),
                    ),
                  if (notes.length > 12)
                    Text(tr('Ещё {n} отметок — в истории', {'n': notes.length - 12}),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
          ],
          if (_detailed) ...[
            const SizedBox(height: 18),
            Text(tr('Все выстрелы'),
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            for (var i = 0; i < layout.series.length; i++) ...[
              // ТЗ Синего (3.2): слева мини-мишень, справа мини-график СТП —
              // видно, куда сместилась именно эта серия.
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(
                  child: SizedBox(
                    height: 140,
                    child: Center(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Container(
                      decoration: BoxDecoration(
                        color: cs.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: cs.outlineVariant),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: CustomPaint(
                        painter: TargetPainter(
                          face: widget.face,
                          colors: colors,
                          visibleShots: layout.series[i],
                          selectedShot: null,
                          currentSeriesNo: i + 1,
                          // Отзыв 29.12 п. 8, 11: как на общей мишени выше.
                          showCenterCross: true,
                          showStpCross: true,
                          highlightLastShot: false, // отзыв 29.12: кольцо вокруг последнего выстрела убрать
                          // Отзыв 29.12: номера сквозные (серия 2 — 11…20),
                          // последний выстрел серии — не «10».
                          countingOrdinals: ord,
                          zoom: _fitZoom(layout.series[i]),
                        ),
                      ),
                    ),
                  ),
                ),
                  ),
                ),
                // Мини-график СТП этой серии: точка = среднее, круг = разброс.
                Container(
                  width: 110,
                  height: 110,
                  margin: const EdgeInsets.only(left: 8),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  child: CustomPaint(
                    painter: _SeriesShotsPainter(
                      shots: layout.series[i],
                      color: cs.primary,
                      axis: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              _seriesHeader(theme, i + 1, layout.series[i]),
              const SizedBox(height: 4),
              // ТЗ Синего (3.1): список выстрелов — таблицей с колонками и
              // разделителями, чтобы при печати в PDF ничего не слипалось.
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 4),
                child: Row(children: [
                  SizedBox(
                      width: 30,
                      child: Text(tr('№'),
                          style: theme.textTheme.labelSmall
                              ?.copyWith(fontWeight: FontWeight.w700))),
                  SizedBox(
                      width: 52,
                      child: Text(tr('Оценка'),
                          style: theme.textTheme.labelSmall
                              ?.copyWith(fontWeight: FontWeight.w700))),
                  SizedBox(
                      width: 30,
                      child: const SizedBox.shrink(), // отзыв 31.12: слово «Напр.» убрано — не влезало
                  ),
                  // Отзыв 22 (п.9): X и Y — рядом (фиксированные узкие
                  // колонки), а не растянуты по половине ширины далеко друг
                  // от друга.
                  SizedBox(
                      width: 52,
                      child: Text(tr('X, мм'),
                          style: theme.textTheme.labelSmall
                              ?.copyWith(fontWeight: FontWeight.w700))),
                  SizedBox(
                      width: 52,
                      child: Text(tr('Y, мм'),
                          style: theme.textTheme.labelSmall
                              ?.copyWith(fontWeight: FontWeight.w700))),
                  // Отзыв 36 (A, п.1): колонка «Отметка» — текст заметки.
                  Expanded(
                      child: Text(tr('Отметка'),
                          style: theme.textTheme.labelSmall
                              ?.copyWith(fontWeight: FontWeight.w700))),
                ]),
              ),
              Divider(height: 1, color: cs.outlineVariant),
              for (final shot in layout.series[i])
                Container(
                  decoration: BoxDecoration(
                    border: Border(
                        bottom: BorderSide(
                            color: cs.outlineVariant.withValues(alpha: 0.5))),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  // Отзыв 36 (A, п.1): ячейка «Отметка» с переносом строки,
                  // остальные ячейки строки центрированы по вертикали.
                  child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                    SizedBox(
                      width: 30,
                      child: Text('${ord[shot.id] ?? shot.shotNumber}',
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: cs.onSurfaceVariant)),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(shot.score.toStringAsFixed(1),
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: cs.primary,
                          )),
                    ),
                    SizedBox(
                      width: 30,
                      child: Transform.rotate(
                        angle: math.atan2(shot.xMm, shot.yMm),
                        child: Icon(Icons.arrow_upward_rounded,
                            size: 16, color: cs.onSurfaceVariant),
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text('${shot.xMm.toStringAsFixed(1)}',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant)),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text('${shot.yMm.toStringAsFixed(1)}',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant)),
                    ),
                    // Отзыв 22 (п.9): избранный выстрел помечен звёздочкой.
                    if (shot.isFavorite)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Icon(Icons.star_rounded,
                            size: 16, color: cs.tertiary),
                      ),
                    Expanded(
                      child: Text(
                        (notesByShotText[shot.id] ?? const []).join('\n'),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                  ]),
                ),
              const SizedBox(height: 10),
            ],
            // Отзыв 22 (п.9): удалённые выстрелы тоже видны в отчёте — с
            // отметкой «удалён» и зачёркнутой оценкой (если они есть).
            if (widget.session.trash.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(tr('Удалённые выстрелы ({n})', {'n': widget.session.trash.length}),
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              for (final shot in widget.session.trash)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    SizedBox(
                        width: 30,
                        child: Text('${shot.shotNumber}',
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant))),
                    SizedBox(
                        width: 52,
                        child: Text(shot.score.toStringAsFixed(1),
                            style: theme.textTheme.bodySmall?.copyWith(
                                decoration: TextDecoration.lineThrough,
                                color: cs.onSurfaceVariant))),
                    const SizedBox(
                        width: 30,
                        child: Icon(Icons.delete_outline, size: 16)),
                    SizedBox(
                        width: 52,
                        child: Text('${shot.xMm.toStringAsFixed(1)}',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant))),
                    SizedBox(
                        width: 52,
                        child: Text('${shot.yMm.toStringAsFixed(1)}',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant))),
                    Expanded(
                        child: Text(tr('удалён'),
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: cs.error))),
                  ]),
                ),
            ],
          ],
        ],
      ),
    );
  }

  /// Почти максимальный зум под кучу: мелкие отклонения должны быть видны.
  double _fitZoom(List<dynamic> shots) {
    var far = 0.5;
    for (final sh in shots) {
      final r = math.sqrt(sh.xMm * sh.xMm + sh.yMm * sh.yMm);
      if (r > far) far = r;
    }
    // Кадр: дальний отрыв + полторы пробоины запаса (отзыв 05.12).
    final frame = far + 4.5 * 1.5;
    return (widget.face.faceRadiusMm / frame).clamp(1.0, 8.0).toDouble();
  }

  Widget _statTile(ThemeData theme, String label, String value) {
    final cs = theme.colorScheme;
    return Container(
      width: 100,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: theme.textTheme.labelSmall
                ?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 2),
        Text(value,
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
      ]),
    );
  }

  String _graphModeTitle() {
    switch (_graphMode) {
      case 0:
        return tr('График стабильности результата');
      case 1:
        return tr('График отклонений выстрелов');
      case 2:
        return tr('График корреляции');
      default:
        return '';
    }
  }

  /// Карточка «Звезда»: радар из 6 лучей + подписи со значениями.
  Widget _buildStarCard(ThemeData theme, ColorScheme cs,
      List<dynamic> counting, TargetFace face) {
    if (counting.length < 3) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Text(tr('Мало данных'),
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: cs.onSurfaceVariant)),
      );
    }

    // Вычисляем 6 показателей, нормированных 0..1.
    final n = counting.length;
    final scores = [for (final s in counting) s.score as double];

    // 1. Средний выстрел (avg / 10.9).
    final avg = scores.reduce((a, b) => a + b) / n;
    final vAvg = (avg / 10.9).clamp(0.0, 1.0);

    // 2. Стабильность результата (1 − σ(очков)/размах, clamp).
    final mean = avg;
    var variance = 0.0;
    for (final s in scores) {
      variance += (s - mean) * (s - mean);
    }
    variance /= n;
    final sigma = math.sqrt(variance);
    final range = scores.reduce(math.max) - scores.reduce(math.min);
    final vResultStability = range < 1e-9
        ? 1.0
        : (1.0 - sigma / range).clamp(0.0, 1.0);

    // 3. Стабильность выстрела (1 − среднее расстояние от СТП / радиус мишени).
    var sumDist = 0.0;
    var stpX = 0.0, stpY = 0.0;
    for (final s in counting) {
      stpX += s.xMm;
      stpY += s.yMm;
    }
    stpX /= n;
    stpY /= n;
    for (final s in counting) {
      final dx = s.xMm - stpX;
      final dy = s.yMm - stpY;
      sumDist += math.sqrt(dx * dx + dy * dy);
    }
    final avgDistFromStp = sumDist / n;
    final vShotStability = face.faceRadiusMm < 1e-9
        ? 0.0
        : (1.0 - avgDistFromStp / face.faceRadiusMm).clamp(0.0, 1.0);

    // 4. Смещение к лучшему/худшему (1 − |i_best − i_worst| / n).
    var iBest = 0, iWorst = 0;
    for (var i = 1; i < n; i++) {
      if (scores[i] > scores[iBest]) iBest = i;
      if (scores[i] < scores[iWorst]) iWorst = i;
    }
    final vBestWorst = (1.0 - (iBest - iWorst).abs() / n).clamp(0.0, 1.0);

    // 5. Смещение СТП от вектора «прошлый выстрел → центр мишени».
    // Средний угол между вектором СТП-смещения и направлением на центр.
    var angleSum = 0.0;
    var angleCount = 0;
    for (var i = 1; i < n; i++) {
      final prev = counting[i - 1];
      final curr = counting[i];
      // Вектор движения: prev → curr.
      final moveX = curr.xMm - prev.xMm;
      final moveY = curr.yMm - prev.yMm;
      // Вектор на центр: curr → (0,0).
      final toCenterX = -curr.xMm;
      final toCenterY = -curr.yMm;
      final moveLen = math.sqrt(moveX * moveX + moveY * moveY);
      final centerLen = math.sqrt(
          toCenterX * toCenterX + toCenterY * toCenterY);
      if (moveLen < 1e-9 || centerLen < 1e-9) continue;
      final cosAngle =
          (moveX * toCenterX + moveY * toCenterY) / (moveLen * centerLen);
      final angle = math.acos(cosAngle.clamp(-1.0, 1.0));
      angleSum += angle;
      angleCount++;
    }
    final vStpOffset = angleCount == 0
        ? 0.5
        : (1.0 - (angleSum / angleCount) / math.pi).clamp(0.0, 1.0);

    // 6. Стабильность времени выстрела (1 − σ(интервалов)/средний интервал).
    final intervals = <double>[];
    for (var i = 1; i < n; i++) {
      final dt = counting[i].time.difference(counting[i - 1].time);
      intervals.add(dt.inMilliseconds / 1000.0);
    }
    double vTimeStability;
    if (intervals.length < 2) {
      vTimeStability = 0.5;
    } else {
      final avgInterval =
          intervals.reduce((a, b) => a + b) / intervals.length;
      if (avgInterval < 1e-9) {
        vTimeStability = 1.0;
      } else {
        var ivar = 0.0;
        for (final iv in intervals) {
          ivar += (iv - avgInterval) * (iv - avgInterval);
        }
        ivar /= intervals.length;
        final isigma = math.sqrt(ivar);
        vTimeStability = (1.0 - isigma / avgInterval).clamp(0.0, 1.0);
      }
    }

    final values = [
      (label: tr('Средний выстрел'), value: vAvg, display: avg.toStringAsFixed(1)),
      (label: tr('Стабильность результата'), value: vResultStability,
          display: (vResultStability * 100).round().toString()),
      (label: tr('Стабильность выстрела'), value: vShotStability,
          display: (vShotStability * 100).round().toString()),
      (label: tr('Смещение к лучшему/худшему'), value: vBestWorst,
          display: (vBestWorst * 100).round().toString()),
      (label: tr('Смещение СТП от центра'), value: vStpOffset,
          display: (vStpOffset * 100).round().toString()),
      (label: tr('Стабильность времени'), value: vTimeStability,
          display: (vTimeStability * 100).round().toString()),
    ];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(children: [
        SizedBox(
          height: 340,
          child: CustomPaint(
            painter: _StarRadarPainter(
              values: values.map((e) => e.value).toList(),
              labels: values.map((e) => e.label).toList(),
              color: cs.primary,
              axisColor: cs.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 12, runSpacing: 4, children: [
          for (final v in values)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text('${v.label}: ',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant)),
              Text(v.display,
                  style: theme.textTheme.labelSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
            ]),
        ]),
      ]),
    );
  }

  static String _dateLabel(DateTime? d) {
    if (d == null) return '—';
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  }

  Widget _seriesHeader(ThemeData theme, int no, List<dynamic> shots) {
    final sum = shots.fold<double>(0.0, (a, s) => a + (s.score as num).toDouble());
    final avg = shots.isEmpty ? 0.0 : sum / shots.length;
    // СТП серии: средние координаты.
    var x = 0.0, y = 0.0;
    for (final s in shots) {
      x += (s.xMm as num).toDouble();
      y += (s.yMm as num).toDouble();
    }
    if (shots.isNotEmpty) {
      x /= shots.length;
      y /= shots.length;
    }
    final dist = math.sqrt(x * x + y * y);
    final text = Text.rich(
      TextSpan(children: [
        TextSpan(text: tr('Серия {n}', {'n': no})),
        TextSpan(
            text: ' · ',
            style: TextStyle(
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.primary)),
        TextSpan(
            text: tr(' · среднее {avg} · СТП {d} мм', {
              'avg': avg.toStringAsFixed(1),
              'd': dist.toStringAsFixed(1),
            })),
      ]),
      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
    );
    if (dist < 0.15) return text;
    return Row(children: [
      Expanded(child: text),
      Transform.rotate(
        angle: math.atan2(x, y),
        child: Icon(Icons.arrow_upward_rounded,
            size: 20, color: theme.colorScheme.primary),
      ),
      const SizedBox(width: 4),
    ]);
  }

  /// Строка заметки (отзыв 36, п.7): для заметки к выстрелу — номер
  /// (зачётный порядковый), стрелка направления и значение выстрела;
  /// для остальных уровней — иконка уровня.
  Widget _noteRow(ThemeData theme, Comment n, dynamic shot,
      Map<String, int> ord, ColorScheme cs) {
    if (n.level == CommentLevel.shot && shot != null) {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 30,
          child: Text('${ord[shot.id] ?? shot.shotNumber}',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant)),
        ),
        Transform.rotate(
          angle: math.atan2(shot.xMm, shot.yMm),
          child: Icon(Icons.arrow_upward_rounded,
              size: 16, color: cs.onSurfaceVariant),
        ),
        const SizedBox(width: 6),
        Text(shot.score.toStringAsFixed(1),
            style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700, color: cs.primary)),
        const SizedBox(width: 8),
        Expanded(child: Text(n.text, style: theme.textTheme.bodySmall)),
      ]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(
        n.level == CommentLevel.series
            ? Icons.format_list_numbered
            : Icons.sticky_note_2_outlined,
        size: 16,
        color: cs.primary,
      ),
      const SizedBox(width: 8),
      Expanded(child: Text(n.text, style: theme.textTheme.bodySmall)),
    ]);
  }

  Future<Uint8List> _pdfBytes(SeriesLayout layout) async {
    final db = context.read<AppDataStore>().db;
    final who = [
      UserProfile.lastNameOf(db).trim(),
      UserProfile.firstNameOf(db).trim(),
    ].where((e) => e.isNotEmpty).join(' ').trim();
    return buildTrainingReportPdf(
      exercise: widget.exercise,
      shots: widget.session.shots,
      layout: layout,
      dateLabel: _dateLabel(widget.session.startedAt),
      athlete: who,
      detailed: _detailed,
      notes: CommentsRepository(context.read<AppDataStore>().db)
          .forSessionAll(widget.session.id),
    );
  }

  /// Отзыв 35: кнопка в шапке — скачать PDF (системное «Сохранить как»).
  Future<void> _downloadPdf(SeriesLayout layout) async {
    try {
      final bytes = await _pdfBytes(layout);
      final ok = await saveBytes(bytes, 'nexus-report.pdf');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(ok ? tr('PDF сохранён') : tr('PDF не сохранён'))));
    } catch (e, st) {
      debugPrint('PDF save failed: $e\n$st');
      await DiagnosticMode.record('pdf report', error: '$e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('PDF не сохранился: {e}', {'e': '$e'})),
          duration: const Duration(seconds: 6)));
    }
  }

  /// Отправка PDF — из правого меню «Экспорт отчёта» (рядом с JSON и др.).
  Future<void> _sharePdf(SeriesLayout layout) async {
    try {
      final bytes = await _pdfBytes(layout);
      try {
        await Printing.sharePdf(bytes: bytes, filename: 'nexus-report.pdf');
      } catch (e, st) {
        debugPrint('PDF sharePdf failed: $e\n$st');
        await DiagnosticMode.record('pdf report', error: '$e');
        rethrow;
      }
    } catch (e, st) {
      debugPrint('PDF share failed: $e\n$st');
      await DiagnosticMode.record('pdf report', error: '$e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('PDF не отправился: {e}', {'e': '$e'})),
          duration: const Duration(seconds: 6)));
    }
  }

  Future<void> _copyCsv(layout) async {
    final buf = StringBuffer('series;shot;score;x;y\n');
    for (var i = 0; i < layout.series.length; i++) {
      for (final sh in layout.series[i]) {
        buf.writeln('${i + 1};${sh.shotNumber};'
            '${sh.score.toStringAsFixed(1)};'
            '${sh.xMm.toStringAsFixed(1)};${sh.yMm.toStringAsFixed(1)}');
      }
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('CSV скопирован'))));
  }

  Future<void> _copyJson(layout) async {
    final data = {
      'exercise': widget.exercise.shownName,
      'session': widget.session.id,
      'series': [
        for (var i = 0; i < layout.series.length; i++)
          {
            'no': i + 1,
            'shots': [
              for (final sh in layout.series[i])
                {
                  'n': sh.shotNumber,
                  'score': sh.score,
                  'x': sh.xMm,
                  'y': sh.yMm,
                }
            ],
          }
      ],
    };
    await Clipboard.setData(ClipboardData(text: jsonEncode(data)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('JSON скопирован'))));
  }

  Future<void> _copy(layout) async {
    final buf = StringBuffer()
      ..writeln(widget.exercise.label)
      ..writeln(tr('Отчёт по тренировке'));
    final counting = layout.countingShots.toList();
    final total = counting.fold<double>(0.0, (a, s) => a + s.score);
    buf.writeln(tr('Итог: {p}', {'p': total.toStringAsFixed(1)}));
    for (var i = 0; i < layout.series.length; i++) {
      final shots = layout.series[i];
      final sum = shots.fold<double>(0.0, (a, s) => a + s.score);
      buf.writeln(tr('Серия {n}: {p}', {
        'n': i + 1,
        'p': sum.toStringAsFixed(1),
      }));
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('Отчёт скопирован'))));
  }
}

/// Траектория СТП по сериям: точка = среднее x/y серии, линия — переход.
class _StpByShotsPainter extends CustomPainter {
  _StpByShotsPainter(
      {required this.series,
      required this.color,
      required this.axis,
      required this.radiusMm});

  final List<List<({double x, double y})>> series;
  final Color color;
  final Color axis;

  /// Радиус мишени в мм: масштаб графика фиксирован, центр — центр мишени.
  final double radiusMm;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final axisPaint = Paint()
      ..color = axis.withValues(alpha: 0.4)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, c.dy), Offset(size.width, c.dy), axisPaint);
    canvas.drawLine(Offset(c.dx, 0), Offset(c.dx, size.height), axisPaint);
    // Отзыв 35: точка = СТП всей серии (среднее её выстрелов), точки серий
    // соединены линией по порядку 1→N; масштаб — автозум по разбросу СТП,
    // чтобы при хорошей серии точки не сливались в одну кучу.
    final pts = <Offset>[];
    for (final shots in series) {
      if (shots.isEmpty) continue;
      double sx = 0, sy = 0;
      for (final s in shots) {
        sx += s.x;
        sy += s.y;
      }
      pts.add(Offset(sx / shots.length, sy / shots.length));
    }
    if (pts.isEmpty) return;
    var far = 0.5;
    for (final p in pts) {
      far = math.max(far, math.max(p.dx.abs(), p.dy.abs()));
    }
    // Отзыв 36: масштаб крупнее (0.95 вместо 0.8).
    final scale = (size.shortestSide / 2 - 18) * 0.95 / far;
    final screen = [for (final p in pts) c + Offset(p.dx * scale, -p.dy * scale)];
    final path = Path()..moveTo(screen.first.dx, screen.first.dy);
    for (var i = 1; i < screen.length; i++) {
      path.lineTo(screen[i].dx, screen[i].dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
    for (var i = 0; i < screen.length; i++) {
      final p = screen[i];
      canvas.drawCircle(p, 4.0, Paint()..color = color);
      final tp = TextPainter(
        text: TextSpan(
            text: '${i + 1}', style: TextStyle(color: axis, fontSize: 10)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, p + const Offset(6, -14));
    }
  }

  @override
  bool shouldRepaint(_StpByShotsPainter old) =>
      old.series != series || old.color != color || old.radiusMm != radiusMm;
}

/// Радар «Звезда»: 6 лучей по кругу, значения нормированы 0..1.
class _StarRadarPainter extends CustomPainter {
  _StarRadarPainter({
    required this.values,
    required this.labels,
    required this.color,
    required this.axisColor,
  });

  final List<double> values;
  final List<String> labels;
  final Color color;
  final Color axisColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length != 6) return;
    final c = Offset(size.width / 2, size.height / 2);
    // Отзыв 36 (B, п.6) + отзыв 01.01 п.2: радар ещё крупнее (высота 340);
    // запас по ширине — под подписи лучей строго снаружи (боковые лучи
    // уходят под углом ±30°, подписи — за вершиной с отступом).
    final radius = math.min(
      (size.width / 2 - 70) / 0.87,
      size.height / 2 - 34,
    );
    final gridPaint = Paint()
      ..color = axisColor.withValues(alpha: 0.2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final axisPaint = Paint()
      ..color = axisColor.withValues(alpha: 0.4)
      ..strokeWidth = 1;

    // Сетка: 3 концентрических шестиугольника.
    for (final t in [0.33, 0.66, 1.0]) {
      final path = Path();
      for (var i = 0; i <= 6; i++) {
        final angle = -math.pi / 2 + i * math.pi / 3;
        final r = radius * t;
        final p = Offset(c.dx + r * math.cos(angle),
            c.dy + r * math.sin(angle));
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, gridPaint);
    }

    // Оси лучей.
    for (var i = 0; i < 6; i++) {
      final angle = -math.pi / 2 + i * math.pi / 3;
      canvas.drawLine(
        c,
        Offset(c.dx + radius * math.cos(angle),
            c.dy + radius * math.sin(angle)),
        axisPaint,
      );
    }

    // Данные: многоугольник по значениям.
    final dataPath = Path();
    for (var i = 0; i < 6; i++) {
      final angle = -math.pi / 2 + i * math.pi / 3;
      final r = radius * values[i].clamp(0.0, 1.0);
      final p = Offset(c.dx + r * math.cos(angle),
          c.dy + r * math.sin(angle));
      if (i == 0) {
        dataPath.moveTo(p.dx, p.dy);
      } else {
        dataPath.lineTo(p.dx, p.dy);
      }
    }
    dataPath.close();
    canvas.drawPath(
      dataPath,
      Paint()
        ..color = color.withValues(alpha: 0.2)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      dataPath,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Точки на вершинах.
    for (var i = 0; i < 6; i++) {
      final angle = -math.pi / 2 + i * math.pi / 3;
      final r = radius * values[i].clamp(0.0, 1.0);
      canvas.drawCircle(
        Offset(c.dx + r * math.cos(angle), c.dy + r * math.sin(angle)),
        3,
        Paint()..color = color,
      );
    }

    // Подписи лучей — НАРУЖИ по кругу, у вершины каждого луча (отзыв 36,
    // п.6): внутри звезды текст не рисуется. Выравнивание — по направлению
    // луча: боковые подписи прижаты к вершине снаружи, верхняя — над ней,
    // нижняя — под ней. Полные названия и значения — списком под радаром.
    final shortLabels = [
      tr('Средний'),
      tr('Стаб. рез.'),
      tr('Стаб. выстр.'),
      tr('Лучш./худш.'),
      tr('Сдвиг СТП'),
      tr('Стаб. времени'),
    ];
    for (var i = 0; i < 6; i++) {
      final angle = -math.pi / 2 + i * math.pi / 3;
      final dir = Offset(math.cos(angle), math.sin(angle));
      final tip = c + dir * (radius + 14);
      final tp = TextPainter(
        text: TextSpan(
          text: shortLabels[i],
          style: TextStyle(color: axisColor, fontSize: 9),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = dir.dx > 0.7
          ? tip.dx + 4
          : dir.dx < -0.7
              ? tip.dx - tp.width - 4
              : tip.dx - tp.width / 2;
      final dy = dir.dy > 0.7
          ? tip.dy
          : dir.dy < -0.7
              ? tip.dy - tp.height
              : tip.dy - tp.height / 2;
      tp.paint(canvas, Offset(dx, dy));
    }
  }

  @override
  bool shouldRepaint(covariant _StarRadarPainter old) =>
      old.values != values ||
      old.labels != labels ||
      old.color != color ||
      old.axisColor != axisColor;
}


/// Мини-график серии (справа от мишени в подробной статистике отчёта):
/// вместо одной точки СТП — точка на КАЖДЫЙ выстрел серии; масштаб
/// растянут на фактический разброс (дальняя точка почти у края).
class _SeriesShotsPainter extends CustomPainter {
  final List<Shot> shots;
  final Color color;
  final Color axis;
  _SeriesShotsPainter({required this.shots, required this.color, required this.axis});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final axisPaint = Paint()
      ..color = axis.withValues(alpha: 0.4)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, c.dy), Offset(size.width, c.dy), axisPaint);
    canvas.drawLine(Offset(c.dx, 0), Offset(c.dx, size.height), axisPaint);
    if (shots.isEmpty) return;
    var far = 0.5;
    for (final s in shots) {
      far = math.max(far, math.max(s.xMm.abs(), s.yMm.abs()));
    }
    final scale = (size.shortestSide / 2 - 16) / far;
    final offs = [
      for (final s in shots) c + Offset(s.xMm * scale, -s.yMm * scale)
    ];
    // Линия последовательности выстрелов (откуда → куда идёт следующий).
    final path = Path()..moveTo(offs.first.dx, offs.first.dy);
    for (var i = 1; i < offs.length; i++) {
      path.lineTo(offs[i].dx, offs[i].dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1);
    for (var i = 0; i < offs.length; i++) {
      final off = offs[i];
      final last = i == offs.length - 1;
      canvas.drawCircle(off, 5.5, Paint()..color = const Color(0xFF120D18));
      canvas.drawCircle(off, 4.0, Paint()..color = last ? color : color.withValues(alpha: 0.8));
      // Номер выстрела в серии.
      final tp = TextPainter(
        text: TextSpan(
            text: '${i + 1}',
            style: TextStyle(
                color: last ? Colors.white : color,
                fontSize: 8,
                fontWeight: FontWeight.w700)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, off + Offset(5, -12));
    }
    final cross = Paint()
      ..color = axis
      ..strokeWidth = 1;
    canvas.drawLine(c - const Offset(4, 0), c + const Offset(4, 0), cross);
    canvas.drawLine(c - const Offset(0, 4), c + const Offset(0, 4), cross);
    // Линейка масштаба: 0.1 мм (если вышло совсем мелко — 0.5 мм).
    var rulerMm = 0.1;
    if (rulerMm * scale < 6) rulerMm = 0.5;
    final len = rulerMm * scale;
    final y = size.height - 6;
    final x0 = 6.0;
    final rp = Paint()
      ..color = axis
      ..strokeWidth = 1.2;
    canvas.drawLine(Offset(x0, y), Offset(x0 + len, y), rp);
    canvas.drawLine(Offset(x0, y - 3), Offset(x0, y + 3), rp);
    canvas.drawLine(Offset(x0 + len, y - 3), Offset(x0 + len, y + 3), rp);
    final sp = TextPainter(
      text: TextSpan(
          text: rulerMm == 0.1 ? '0.1 мм' : '0.5 мм',
          style: TextStyle(color: axis, fontSize: 7)),
      textDirection: TextDirection.ltr,
    )..layout();
    sp.paint(canvas, Offset(x0, y - 10));
  }

  @override
  bool shouldRepaint(covariant _SeriesShotsPainter old) =>
      old.shots != shots || old.color != color || old.axis != axis;
}


/// Столбчатый «Результат по сериям» для экранного отчёта (отзыв 29.12:
/// в отчёте он всё ещё был линейным/сплюснутым — делаем как в статистике).
class _ReportSeriesBars extends CustomPainter {
  final List<List<Shot>> series;
  final Color barColor;
  final Color axisColor;
  _ReportSeriesBars({required this.series, required this.barColor, required this.axisColor});

  @override
  void paint(Canvas canvas, Size size) {
    final groups = [for (final g in series) if (g.isNotEmpty) g];
    if (groups.isEmpty) return;
    final totals = [
      for (final g in groups) g.fold<double>(0, (a, s) => a + s.score)
    ];
    // Отзыв 01.01 п.1: шкала по СУММАМ серий (минимум − 1, максимум + 1),
    // а не по минимальному выстрелу — иначе все столбики «на максимуме».
    SeriesBarsPainter(
      series: [
        for (var i = 0; i < groups.length; i++)
          SeriesStat(
            seriesNo: i + 1,
            count: groups[i].length,
            total: totals[i],
          ),
      ],
      minY: totals.reduce(math.min) - 1,
      maxY: totals.reduce(math.max) + 1,
      barColor: barColor,
      axisColor: axisColor,
      useTotal: true,
    ).paint(canvas, size);
  }

  @override
  bool shouldRepaint(covariant _ReportSeriesBars old) =>
      old.series != series || old.barColor != barColor || old.axisColor != axisColor;
}
