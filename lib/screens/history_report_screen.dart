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
import '../models/target_face.dart';
import '../models/training_session.dart';
import '../state/personalization_view_model.dart';
import '../state/app_data_store.dart';
import '../report/training_report_pdf.dart';
import '../logic/save_file.dart';
import '../services/user_profile.dart';
import '../painters/target_painter.dart';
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
                        child: CustomPaint(
                          painter: _MultiModeChartPainter(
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
          Center(
            child: SizedBox(
              width: 240,
              height: 200,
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
                    painter: _StpPainter(
                      series: [
                        (
                          series: i + 1,
                          x: layout.series[i].isEmpty
                              ? 0.0
                              : layout.series[i].fold<double>(
                                      0.0, (a, sh) => a + sh.xMm) /
                                  layout.series[i].length,
                          y: layout.series[i].isEmpty
                              ? 0.0
                              : layout.series[i].fold<double>(
                                      0.0, (a, sh) => a + sh.yMm) /
                                  layout.series[i].length,
                        )
                      ],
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
                      child: Text(tr('Напр.'),
                          style: theme.textTheme.labelSmall
                              ?.copyWith(fontWeight: FontWeight.w700))),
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
          height: 280,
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
class _StpPainter extends CustomPainter {
  final List<({int series, double x, double y})> series;
  final Color color;
  final Color axis;
  _StpPainter({required this.series, required this.color, required this.axis});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final axisPaint = Paint()
      ..color = axis.withValues(alpha: 0.4)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, c.dy), Offset(size.width, c.dy), axisPaint);
    canvas.drawLine(Offset(c.dx, 0), Offset(c.dx, size.height), axisPaint);
    if (series.isEmpty) return;
    // Автозум (ТЗ Синего, п. 2.1): масштаб по фактическому разбросу, чтобы
    // точки занимали 70–80% площади, а не жались в центре.
    var far = 0.5; // полмиллиметра — минимальный разброс, чтобы не «взорвать» масштаб
    for (final p in series) {
      far = math.max(far, math.max(p.x.abs(), p.y.abs()));
    }
    final scale = (size.shortestSide / 2 - 18) * 0.8 / far;
    final offsets = [
      for (final p in series) c + Offset(p.x * scale, -p.y * scale)
    ];
    final path = Path();
    for (var i = 0; i < offsets.length; i++) {
      if (i == 0) {
        path.moveTo(offsets[i].dx, offsets[i].dy);
      } else {
        path.lineTo(offsets[i].dx, offsets[i].dy);
      }
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2);
    for (var i = 0; i < offsets.length; i++) {
      final off = offsets[i];
      canvas.drawCircle(off, 11, Paint()..color = color.withValues(alpha: 0.18));
      canvas.drawCircle(off, 8, Paint()..color = color);
      // Номер серии — внутри маркера: подписи рядом перекрывали друг друга
      // при кучной стрельбе (ТЗ Синего, п. 2.1).
      final tp = TextPainter(
        text: TextSpan(
            text: '${i + 1}',
            style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w800)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, off - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _StpPainter old) =>
      old.series != series || old.color != color;
}

/// Траектория СТП ВНУТРИ серии: после каждого выстрела пересчитывается
/// среднее (СТП) и точки соединяются линией (отзыв 16, п. 2). Раньше на
/// серию был один пункт — сдвиг группы по ходу серии не был виден.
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
    final scale = (size.shortestSide / 2 - 18) * 0.8 / far;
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
/// 2 — корреляция (scatter + линия тренда + r).
class _MultiModeChartPainter extends CustomPainter {
  _MultiModeChartPainter({
    required this.mode,
    required this.counting,
    required this.seriesMm,
    required this.seriesCenter,
    required this.scoreColor,
    required this.stpColor,
    required this.axisColor,
  });

  final int mode;
  final List<dynamic> counting; // зачётные выстрелы по порядку
  final List<double> seriesMm;
  final List<double> seriesCenter;
  final Color scoreColor;
  final Color stpColor;
  final Color axisColor;

  static const double _left = 34;
  static const double _right = 34;
  static const double _top = 16;
  static const double _bottom = 30;

  @override
  void paint(Canvas canvas, Size size) {
    switch (mode) {
      case 0:
        _paintStability(canvas, size);
      case 1:
        _paintDeviations(canvas, size);
      case 2:
        _paintCorrelation(canvas, size);
    }
  }

  // ---- Режим 0: стабильность (очки выстрелов + СТП серий) ----
  // Отзыв 36 (C, п.10): график перерисован — аккуратные оси с «круглыми»
  // делениями (очки слева, мм справа, номер выстрела снизу), горизонтальная
  // сетка, маркеры-точки, пунктир СТП серий ромбами, легенда сверху.
  void _paintStability(Canvas canvas, Size size) {
    final scores = [for (final s in counting) s.score as double];
    const left = 42.0;
    final right = size.width - 46;
    const top = 34.0;
    final bottom = size.height - 36;
    final pw = (right - left).clamp(1.0, double.infinity);
    final ph = (bottom - top).clamp(1.0, double.infinity);

    final gridPaint = Paint()
      ..color = axisColor.withValues(alpha: 0.18)
      ..strokeWidth = 1;
    final axisPaint = Paint()
      ..color = axisColor.withValues(alpha: 0.7)
      ..strokeWidth = 1.2;

    // Шкала очков (слева): «круглые» деления с запасом по краям.
    var lo = 0.0;
    var hi = 10.9;
    if (scores.isNotEmpty) {
      lo = scores.reduce(math.min);
      hi = scores.reduce(math.max);
      final pad = math.max(0.3, (hi - lo) * 0.2);
      lo = math.max(0.0, lo - pad);
      hi = math.min(10.9, hi + pad);
      if (hi - lo < 1e-9) {
        lo = math.max(0.0, lo - 0.5);
        hi += 0.5;
      }
    }
    final step = _niceStep((hi - lo) / 4);
    lo = (lo / step).floor() * step;
    hi = (hi / step).ceil() * step;
    if (hi - lo < 1e-9) hi = lo + step;

    // Шкала мм (справа): 0 внизу, максимум СТП серий наверху.
    var mMax = 0.1;
    for (final v in seriesMm) {
      mMax = math.max(mMax, v);
    }
    mMax *= 1.2;

    String f1(double v) => v.toStringAsFixed(1);

    // Горизонтальная сетка + подписи делений: очки слева, мм справа.
    final ticks = ((hi - lo) / step).round();
    for (var i = 0; i <= ticks; i++) {
      final v = lo + i * step;
      final t = (v - lo) / (hi - lo);
      final y = bottom - ph * t;
      canvas.drawLine(Offset(left, y), Offset(right, y), gridPaint);
      _text(canvas, f1(v), Offset(left - 6, y), alignRight: true);
      _text(canvas, f1(mMax * t), Offset(right + 6, y));
    }
    // Оси.
    canvas.drawLine(Offset(left, top), Offset(left, bottom), axisPaint);
    canvas.drawLine(Offset(left, bottom), Offset(right, bottom), axisPaint);
    _text(canvas, tr('очки'), Offset(left - 6, top - 14), alignRight: true);
    _text(canvas, tr('мм'), Offset(right + 6, top - 14));

    if (scores.isEmpty) {
      _text(canvas, tr('Нет выстрелов'),
          Offset((left + right) / 2, (top + bottom) / 2), centered: true);
      return;
    }

    final n = scores.length;
    double xOf(double ord) =>
        n <= 1 ? left + pw / 2 : left + (ord - 1) * pw / (n - 1);
    double yOf(double v) => bottom - ph * (v - lo) / (hi - lo);
    double yMm(double v) => bottom - ph * (v / mMax);

    // СТП серий (правая ось, мм): пунктирная линия + ромбы-маркеры.
    final stpLine = Paint()
      ..color = stpColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    for (var i = 0; i + 1 < seriesMm.length; i++) {
      _dashedLine(
        canvas,
        Offset(xOf(seriesCenter[i]), yMm(seriesMm[i])),
        Offset(xOf(seriesCenter[i + 1]), yMm(seriesMm[i + 1])),
        stpLine,
      );
    }
    for (var i = 0; i < seriesMm.length; i++) {
      final p = Offset(xOf(seriesCenter[i]), yMm(seriesMm[i]));
      canvas.drawPath(
        Path()
          ..moveTo(p.dx, p.dy - 4.5)
          ..lineTo(p.dx + 4.5, p.dy)
          ..lineTo(p.dx, p.dy + 4.5)
          ..lineTo(p.dx - 4.5, p.dy)
          ..close(),
        Paint()..color = stpColor,
      );
    }

    // Очки выстрелов (левая ось): сплошная линия + точки-маркеры.
    final scorePath = Path();
    for (var i = 0; i < n; i++) {
      final x = xOf(i + 1);
      final y = yOf(scores[i]);
      if (i == 0) {
        scorePath.moveTo(x, y);
      } else {
        scorePath.lineTo(x, y);
      }
    }
    canvas.drawPath(scorePath,
        Paint()
          ..color = scoreColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
    for (var i = 0; i < n; i++) {
      final p = Offset(xOf(i + 1), yOf(scores[i]));
      canvas.drawCircle(p, 4.5, Paint()..color = scoreColor.withValues(alpha: 0.25));
      canvas.drawCircle(p, 2.5, Paint()..color = scoreColor);
    }

    // Номера выстрелов по оси X через «круглый» шаг, чтобы не слипались.
    final xStep = math.max(1, (n / 8).ceil());
    for (var i = 1; i <= n; i += xStep) {
      _text(canvas, '$i', Offset(xOf(i.toDouble()), bottom + 6), centered: true);
    }
    if (n % xStep != 0) {
      _text(canvas, '$n', Offset(xOf(n.toDouble()), bottom + 6), centered: true);
    }
    _text(canvas, tr('номер выстрела'),
        Offset((left + right) / 2, size.height - 8), centered: true);

    // Легенда сверху: сплошная линия с точкой — очки, пунктир с ромбом — СТП.
    final lx = _legendItem(canvas, left, 12, scoreColor, tr('Очки выстрела'),
        circle: true);
    _legendItem(canvas, lx + 18, 12, stpColor, tr('СТП серии, мм'), circle: false);
  }

  /// «Круглый» шаг шкалы: 1, 2, 5 × 10^k.
  static double _niceStep(double raw) {
    if (raw <= 0) return 1;
    final pow = math.pow(10, (math.log(raw) / math.ln10).floor());
    final m = raw / pow;
    final nice = m < 1.5 ? 1 : m < 3 ? 2 : m < 7 ? 5 : 10;
    return (nice * pow).toDouble();
  }

  /// Пунктирная линия между двумя точками.
  void _dashedLine(Canvas canvas, Offset a, Offset b, Paint paint,
      {double dash = 5, double gap = 4}) {
    final len = (b - a).distance;
    if (len < 1e-9) return;
    final dir = (b - a) / len;
    var t = 0.0;
    while (t < len) {
      final e = math.min(t + dash, len);
      canvas.drawLine(a + dir * t, a + dir * e, paint);
      t = e + gap;
    }
  }

  /// Элемент легенды: образец линии с маркером + текст; возвращает x конца.
  double _legendItem(Canvas canvas, double x, double y, Color color,
      String text,
      {required bool circle}) {
    canvas.drawLine(
      Offset(x, y),
      Offset(x + 18, y),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final p = Offset(x + 9, y);
    if (circle) {
      canvas.drawCircle(p, 3, Paint()..color = color);
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(p.dx, p.dy - 4)
          ..lineTo(p.dx + 4, p.dy)
          ..lineTo(p.dx, p.dy + 4)
          ..lineTo(p.dx - 4, p.dy)
          ..close(),
        Paint()..color = color,
      );
    }
    final tp = TextPainter(
      text: TextSpan(
          text: text, style: TextStyle(color: axisColor, fontSize: 10)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(x + 24, y - tp.height / 2));
    return x + 24 + tp.width;
  }

  // ---- Режим 1: отклонения выстрелов ----
  void _paintDeviations(Canvas canvas, Size size) {
    final pr = size.width - _right;
    final pb = size.height - _bottom;
    final pw = (pr - _left).clamp(1.0, double.infinity);
    final ph = (pb - _top).clamp(1.0, double.infinity);
    final grid = Paint()
      ..color = axisColor.withValues(alpha: 0.25)
      ..strokeWidth = 1;
    final axis = Paint()..color = axisColor..strokeWidth = 1.2;

    // Расстояния между последовательными зачётными выстрелами, мм.
    final dists = <double>[];
    for (var i = 1; i < counting.length; i++) {
      final dx = counting[i].xMm - counting[i - 1].xMm;
      final dy = counting[i].yMm - counting[i - 1].yMm;
      dists.add(math.sqrt(dx * dx + dy * dy));
    }

    var dMax = 0.1;
    for (final d in dists) {
      dMax = math.max(dMax, d);
    }
    dMax *= 1.15;

    String f1(double v) => v.toStringAsFixed(1);

    for (final t in [0.0, 0.5, 1.0]) {
      final y = pb - ph * t;
      canvas.drawLine(Offset(_left, y), Offset(pr, y), grid);
      _text(canvas, f1(dMax * t), Offset(_left - 6, y), alignRight: true);
    }
    canvas.drawLine(Offset(_left, pb), Offset(pr, pb), axis);
    canvas.drawLine(Offset(_left, _top), Offset(_left, pb), axis);
    _text(canvas, tr('мкм'), Offset(_left - 6, _top - 12), alignRight: true);

    if (dists.isEmpty) {
      _text(canvas, tr('Мало данных'),
          Offset((_left + pr) / 2, (_top + pb) / 2), centered: true);
      return;
    }

    final n = dists.length;
    final stepX = n <= 1 ? 0.0 : pw / (n - 1);
    double xOf(int i) => n <= 1 ? _left + pw / 2 : _left + i * stepX;
    double yOf(double v) => pb - ph * (v / dMax);

    final path = Path();
    for (var i = 0; i < n; i++) {
      final x = xOf(i);
      final y = yOf(dists[i]);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path,
        Paint()
          ..color = scoreColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
    for (var i = 0; i < n; i++) {
      canvas.drawCircle(Offset(xOf(i), yOf(dists[i])), 2.5,
          Paint()..color = scoreColor);
    }

    _text(canvas, '2', Offset(_left, pb + 4));
    _text(canvas, '${n + 1}', Offset(pr, pb + 4), alignRight: true);
    _text(canvas, tr('номер выстрела'),
        Offset((_left + pr) / 2, pb + 16), centered: true);
  }

  // ---- Режим 2: корреляция ----
  void _paintCorrelation(Canvas canvas, Size size) {
    final pr = size.width - _right;
    final pb = size.height - _bottom;
    final pw = (pr - _left).clamp(1.0, double.infinity);
    final ph = (pb - _top).clamp(1.0, double.infinity);
    final grid = Paint()
      ..color = axisColor.withValues(alpha: 0.25)
      ..strokeWidth = 1;
    final axis = Paint()..color = axisColor..strokeWidth = 1.2;

    final scores = [for (final s in counting) s.score as double];
    final n = scores.length;
    if (n < 2) {
      _text(canvas, tr('Мало данных'),
          Offset((_left + pr) / 2, (_top + pb) / 2), centered: true);
      return;
    }

    // Линейная регрессия: score = a + b * i
    var sumX = 0.0, sumY = 0.0, sumXX = 0.0, sumXY = 0.0;
    for (var i = 0; i < n; i++) {
      sumX += i + 1;
      sumY += scores[i];
      sumXX += (i + 1) * (i + 1);
      sumXY += (i + 1) * scores[i];
    }
    final denom = n * sumXX - sumX * sumX;
    final b = denom.abs() < 1e-9 ? 0.0 : (n * sumXY - sumX * sumY) / denom;
    final a = (sumY - b * sumX) / n;

    // Коэффициент корреляции Пирсона.
    final meanX = sumX / n;
    final meanY = sumY / n;
    var num = 0.0, denX = 0.0, denY = 0.0;
    for (var i = 0; i < n; i++) {
      final dx = (i + 1) - meanX;
      final dy = scores[i] - meanY;
      num += dx * dy;
      denX += dx * dx;
      denY += dy * dy;
    }
    final r = (denX < 1e-9 || denY < 1e-9)
        ? 0.0
        : num / math.sqrt(denX * denY);

    var lo = 0.0, hi = 10.9;
    lo = 10.9;
    hi = 0.0;
    for (final v in scores) {
      lo = math.min(lo, v);
      hi = math.max(hi, v);
    }
    final pad = math.max(0.15, (hi - lo) * 0.15);
    lo -= pad;
    hi = math.min(hi, 10.9);
    if (hi - lo < 1e-9) hi = lo + 1;

    String f1(double v) => v.toStringAsFixed(1);

    for (final t in [0.0, 0.5, 1.0]) {
      final y = pb - ph * t;
      canvas.drawLine(Offset(_left, y), Offset(pr, y), grid);
      _text(canvas, f1(lo + (hi - lo) * t), Offset(_left - 6, y),
          alignRight: true);
    }
    canvas.drawLine(Offset(_left, pb), Offset(pr, pb), axis);
    canvas.drawLine(Offset(_left, _top), Offset(_left, pb), axis);
    _text(canvas, tr('очки'), Offset(_left - 6, _top - 12), alignRight: true);

    final stepX = n <= 1 ? 0.0 : pw / (n - 1);
    double xOf(int i) => n <= 1 ? _left + pw / 2 : _left + i * stepX;
    double yOf(double v) => pb - ph * (v - lo) / (hi - lo);

    // Линия тренда.
    final yStart = a + b * 1;
    final yEnd = a + b * n;
    canvas.drawLine(
      Offset(xOf(0), yOf(yStart)),
      Offset(xOf(n - 1), yOf(yEnd)),
      Paint()
        ..color = stpColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Scatter.
    for (var i = 0; i < n; i++) {
      canvas.drawCircle(Offset(xOf(i), yOf(scores[i])), 3,
          Paint()..color = scoreColor);
    }

    // Подпись r.
    _text(canvas, tr('r = {v}', {'v': r.toStringAsFixed(3)}),
        Offset(pr - 4, _top + 4), alignRight: true);

    _text(canvas, '1', Offset(_left, pb + 4));
    _text(canvas, '$n', Offset(pr, pb + 4), alignRight: true);
    _text(canvas, tr('номер выстрела'),
        Offset((_left + pr) / 2, pb + 16), centered: true);
  }

  void _text(Canvas canvas, String text, Offset pos,
      {bool alignRight = false, bool centered = false}) {
    final tp = TextPainter(
      text: TextSpan(
          text: text, style: TextStyle(color: axisColor, fontSize: 10)),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = alignRight
        ? pos.dx - tp.width
        : centered
            ? pos.dx - tp.width / 2
            : pos.dx;
    tp.paint(canvas, Offset(dx, pos.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _MultiModeChartPainter old) =>
      old.mode != mode ||
      old.counting != counting ||
      old.seriesMm != seriesMm ||
      old.seriesCenter != seriesCenter ||
      old.scoreColor != scoreColor ||
      old.stpColor != stpColor ||
      old.axisColor != axisColor;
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
    // Отзыв 36 (B, п.6): радар крупнее; запас по ширине — под подписи лучей
    // снаружи (боковые лучи уходят под углом ±30°, подписи — за вершиной).
    final radius = math.min(
      (size.width / 2 - 70) / 0.87,
      size.height / 2 - 26,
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
      final tip = c + dir * (radius + 8);
      final tp = TextPainter(
        text: TextSpan(
          text: shortLabels[i],
          style: TextStyle(color: axisColor, fontSize: 9),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = dir.dx > 0.7
          ? tip.dx
          : dir.dx < -0.7
              ? tip.dx - tp.width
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
