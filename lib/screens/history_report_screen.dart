import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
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
import '../painters/target_painter.dart';
import '../painters/score_graph_painter.dart';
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

  @override
  Widget build(BuildContext context) {
    final colors = context.watch<PersonalizationViewModel>().scheme;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final layout = layoutExercise(widget.exercise, widget.session.shots);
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
    final centers =
        counting.where((s) => s.score >= 10.3).length;
    final notes = CommentsRepository(context.read<AppDataStore>().db)
        .forSessionAll(widget.session.id);
    final notesByShot = <String, int>{};
    for (final n in notes) {
      if (n.level == CommentLevel.shot && n.shotId != null) {
        notesByShot[n.shotId!] = (notesByShot[n.shotId!] ?? 0) + 1;
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Отчёт по тренировке')),
        actions: [
          IconButton(
            tooltip: tr('Сохранить PDF'),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: () async {
              ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('Готовлю PDF…'))));
              try {
                await _pdf(layout);
              } catch (e) {
                if (!mounted) return;
                // Точное место: тип ошибки и первый кадр стека (отзыв 16 —
                // сообщение было неинформативным).
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(tr('PDF не открылся: {e}', {'e': '$e'})),
                    duration: const Duration(seconds: 6)));
              }
            },
          ),
          PopupMenuButton<String>(
            tooltip: tr('Экспорт отчёта'),
            icon: const Icon(Icons.ios_share_outlined),
            onSelected: (v) {
              if (v == 'text') _copy(layout);
              if (v == 'csv') _copyCsv(layout);
              if (v == 'json') _copyJson(layout);
            },
            itemBuilder: (_) => [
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
            _statTile(theme, tr('Средний'), avg.toStringAsFixed(2)),
            _statTile(theme, tr('Лучший'), best.toStringAsFixed(1)),
            _statTile(theme, tr('Худший'), worst.toStringAsFixed(1)),
            _statTile(theme, tr('Поперечник'), '${group.toStringAsFixed(1)} мм'),
            _statTile(theme, tr('В десятке'), '${centers}'),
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
                    visibleShots: widget.session.shots,
                    selectedShot: null,
                    currentSeriesNo: 1,
                    // Отзыв 30 №15: зум по ВСЕМ выстрелам, а не только зачётным —
          // иначе пристрелочные/дальние выходили за кадр и была видна лишь
          // часть (например P11). Показываем все выстрелы, общую кучу.
          zoom: _fitZoom(widget.session.shots),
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
                  child: Column(children: [
                    if (layout.sighting.isNotEmpty) ...[
                      _seriesRow(theme, 0, layout.sighting,
                          label: tr('Пристрелка'), muted: true),
                      const Divider(height: 8),
                    ],
                    for (var i = 0; i < layout.series.length; i++)
                      _seriesRow(theme, i + 1, layout.series[i]),
                    if (layout.extra.isNotEmpty) ...[
                      const Divider(height: 8),
                      _seriesRow(theme, 0, layout.extra,
                          label: tr('Лишние'), muted: true),
                    ],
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
          Text(tr('Динамика результата'),
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Container(
            // График был слишком крупным для своего же текста (отзыв 12):
            // уменьшили высоту, а подписи в нём сделали крупнее.
            height: 150,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: CustomPaint(
              painter: ScoreGraphPainter(
                shots: counting,
                lineColor: cs.primary,
                axisColor: cs.onSurfaceVariant,
                maxY: 10.9,
                minY: counting.isEmpty
                    ? 0
                    : counting.map((s) => s.score).reduce(math.min) - 1,
                yTickStep: 1,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(tr('Отметки к выстрелам'),
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          if (notes.isEmpty)
            Text(tr('Отметок нет'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant))
          else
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
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(
                          n.level == CommentLevel.shot
                              ? Icons.adjust
                              : n.level == CommentLevel.series
                                  ? Icons.format_list_numbered
                                  : Icons.sticky_note_2_outlined,
                          size: 16,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(n.text, style: theme.textTheme.bodySmall)),
                      ]),
                    ),
                  if (notes.length > 12)
                    Text(tr('Ещё {n} отметок — в истории', {'n': notes.length - 12}),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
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
                  child: Row(children: [
                    SizedBox(
                      width: 30,
                      child: Text('${shot.shotNumber}',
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
                    if ((notesByShot[shot.id] ?? 0) > 0)
                      Row(children: [
                        Icon(Icons.sticky_note_2_outlined,
                            size: 14, color: cs.primary),
                        Text('${notesByShot[shot.id]}',
                            style: theme.textTheme.labelSmall),
                      ]),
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

  static String _dateLabel(DateTime? d) {
    if (d == null) return '—';
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  }

  Widget _seriesRow(ThemeData theme, int no, List<dynamic> shots,
      {String? label, bool muted = false}) {
    final sum = shots.fold<double>(0.0, (a, s) => a + (s.score as num).toDouble());
    final avg = shots.isEmpty ? 0.0 : sum / shots.length;
    final cs = theme.colorScheme;
    // Данные крупнее (отзыв 12: «сделать более видимой для чтения»): строка
    // серии читается с телефона, а не разглядывается.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(
          child: Text(label ?? tr('Серия {n}', {'n': no}),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
        ),
        Text(avg.toStringAsFixed(2),
            style: theme.textTheme.bodySmall?.copyWith(
                color: muted ? cs.onSurfaceVariant : cs.onSurfaceVariant)),
        const SizedBox(width: 12),
        Text(sum.toStringAsFixed(1),
            style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                // ТЗ Синего (3.2): результат серии — акцентным цветом, чтобы
                // читался и на чёрно-белой печати.
                color: muted ? cs.onSurfaceVariant : cs.primary)),
      ]),
    );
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
              'avg': avg.toStringAsFixed(2),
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

  Future<void> _pdf(SeriesLayout layout) async {
    // Не dynamic: при dynamic-вызове fold<double> получает непроверенный
    // int в seed и dynamic-замыкание — падало «type 'int' is not a subtype
    // of type 'double' of 'initialValue'» (отзыв 24.12).
    // Отзыв 33: PDF «не создаётся» — PdfGoogleFonts качал шрифты с Google
    // (в РФ/без VPN висит). Берём Roboto из APK; сеть — только фолбэк с таймаутом.
    pw.Font base;
    pw.Font bold;
    try {
      base = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-regular.ttf'));
      bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-bold.ttf'));
    } catch (_) {
      base = await PdfGoogleFonts.notoSansRegular()
          .timeout(const Duration(seconds: 12));
      bold = await PdfGoogleFonts.notoSansBold()
          .timeout(const Duration(seconds: 12));
    }
    final doc = pw.Document();
    final counting = layout.countingShots.toList();
    final total = counting.fold<double>(0.0, (a, sh) => a + sh.score);
    final avg = counting.isEmpty ? 0.0 : total / counting.length;
    final best = counting.isEmpty
        ? 0.0
        : counting.map((s) => s.score).reduce(math.max);
    final worst = counting.isEmpty
        ? 0.0
        : counting.map((s) => s.score).reduce(math.min);
    final central = counting.where((s) => s.score >= 10).length;
    // Поперечник: максимальное расстояние между крайними пробоинами.
    var group = 0.0;
    for (var i = 0; i < counting.length; i++) {
      for (var j = i + 1; j < counting.length; j++) {
        final dx = counting[i].xMm - counting[j].xMm;
        final dy = counting[i].yMm - counting[j].yMm;
        group = math.max(group, math.sqrt(dx * dx + dy * dy));
      }
    }

    pw.Widget cell(String text, {bool head = false}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: pw.Text(text,
              style: pw.TextStyle(
                  // Отзыв 30/16: int в тернарнике давал «type 'int' is not a
                  // subtype of type 'double'» при создании PDF (заголовок
                  // таблицы) — оба числа должны быть double.
                  fontSize: head ? 9.0 : 8.5,
                  fontWeight: head ? pw.FontWeight.bold : pw.FontWeight.normal)),
        );

    pw.TableRow row(List<String> cells, {bool head = false}) => pw.TableRow(
          decoration: head
              ? const pw.BoxDecoration(color: PdfColors.grey300)
              : null,
          children: [for (final c in cells) cell(c, head: head)],
        );

    String stpOf(List<dynamic> shots) {
      if (shots.isEmpty) return '—';
      final mx = shots.fold<double>(0.0, (a, sh) => a + sh.xMm) / shots.length;
      final my = shots.fold<double>(0.0, (a, sh) => a + sh.yMm) / shots.length;
      return '${mx.toStringAsFixed(1)} / ${my.toStringAsFixed(1)}';
    }

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.all(24),
      theme: pw.ThemeData.withFont(base: base, bold: bold),
      header: (ctx) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(bottom: 8),
        child: pw.Text('Nexus · ${_dateLabel(widget.session.startedAt)}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      ),
      build: (ctx) => [
        pw.Text(widget.exercise.shownName,
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 2),
        pw.Text(
            tr('{d} · выстрелов {n} · серий {s}', {
              'd': _dateLabel(widget.session.startedAt),
              'n': counting.length,
              's': layout.series.length,
            }),
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 10),
        pw.Table(children: [
          row([tr('Итог'), tr('Средний'), tr('Лучший'), tr('Худший'), tr('В десятке'), tr('Поперечник')], head: true),
          row([
            total.toStringAsFixed(1),
            avg.toStringAsFixed(2),
            best.toStringAsFixed(1),
            worst.toStringAsFixed(1),
            '$central',
            '${group.toStringAsFixed(1)} мм',
          ]),
        ]),
        pw.SizedBox(height: 12),
        pw.Text(tr('Результат по сериям'),
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        pw.Table(children: [
          row([tr('Серия'), tr('Сумма'), tr('Среднее'), tr('СТП, мм')], head: true),
          for (var i = 0; i < layout.series.length; i++)
            row([
              '${i + 1}',
              layout.series[i]
                  .fold<double>(0.0, (a, sh) => a + sh.score)
                  .toStringAsFixed(1),
              layout.series[i].isEmpty
                  ? '—'
                  : (layout.series[i]
                              .fold<double>(0.0, (a, sh) => a + sh.score) /
                          layout.series[i].length)
                      .toStringAsFixed(2),
              stpOf(layout.series[i]),
            ]),
        ]),
        if (layout.sighting.isNotEmpty) ...[
          pw.SizedBox(height: 8),
          pw.Text('${tr('Пристрелка')}: ${layout.sighting.fold<double>(0.0, (a, sh) => a + sh.score).toStringAsFixed(1)}',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        ],
        if (layout.extra.isNotEmpty) ...[
          pw.SizedBox(height: 4),
          pw.Text('${tr('Лишние')}: ${layout.extra.fold<double>(0.0, (a, sh) => a + sh.score).toStringAsFixed(1)}',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        ],
        pw.SizedBox(height: 16),
        pw.Text(tr('Все выстрелы'),
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
        for (var i = 0; i < layout.series.length; i++) ...[
          pw.SizedBox(height: 8),
          pw.Text(
              '${tr('Серия {n}', {'n': i + 1})} · '
              '${layout.series[i].fold<double>(0.0, (a, sh) => a + sh.score).toStringAsFixed(1)}',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 2),
          pw.Table(children: [
            row([tr('№'), tr('Оценка'), 'X', 'Y'], head: true),
            for (final sh in layout.series[i])
              row([
                '${sh.shotNumber}',
                sh.score.toStringAsFixed(1),
                sh.xMm.toStringAsFixed(1),
                sh.yMm.toStringAsFixed(1),
              ]),
          ]),
        ],
      ],
    ));
    final bytes = await doc.save();
    // Отзыв 16: текст ошибки приходит от платформенного диалога печати, поэтому
    // стек пишем в лог — иначе не понять, где именно рвётся.
    try {
      await Printing.sharePdf(bytes: bytes, filename: 'nexus-report.pdf');
    } catch (e, st) {
      debugPrint('PDF sharePdf failed: $e\n$st');
      // Журнал диагностики: в отзыве будет видно, где именно падает.
      await DiagnosticMode.record('pdf report', error: '$e');
      rethrow;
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

    // Точки СТП: для каждого выстрела — накопленное среднее (x, y).
    final tracks = <List<Offset>>[];
    for (final shots in series) {
      final track = <Offset>[];
      double sx = 0, sy = 0;
      for (var i = 0; i < shots.length; i++) {
        sx += shots[i].x;
        sy += shots[i].y;
        final mx = sx / (i + 1);
        final my = sy / (i + 1);
        track.add(Offset(mx, my));
      }
      if (track.isNotEmpty) tracks.add(track);
    }
    if (tracks.isEmpty) return;
    // Отзыв 30 №14: масштаб — под фактический разброс СТП (огромный зум),
    // иначе у центра всё сливалось в одну точку. Центр — центр мишени (0,0).
    var far = 0.5;
    for (final tr in tracks) {
      for (final p in tr) {
        far = math.max(far, math.max(p.dx.abs(), p.dy.abs()));
      }
    }
    final scale = (size.shortestSide / 2 - 18) * 0.8 / far;
    for (var s = 0; s < tracks.length; s++) {
      final track = tracks[s];
      final alpha = 0.35 + 0.65 * (s + 1) / tracks.length;
      final path = Path();
      for (var i = 0; i < track.length; i++) {
        final p = c + Offset(track[i].dx * scale, -track[i].dy * scale);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = color.withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5);
      for (var i = 0; i < track.length; i++) {
        final p = c + Offset(track[i].dx * scale, -track[i].dy * scale);
        canvas.drawCircle(
            p,
            // double, иначе int в тернарнике — та же ошибка типа.
            i == track.length - 1 ? 4.0 : 2.0,
            Paint()..color = color.withValues(alpha: alpha));
      }
    }
  }

  @override
  bool shouldRepaint(_StpByShotsPainter old) =>
      old.series != series || old.color != color || old.radiusMm != radiusMm;
}
