import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../logic/series_layout.dart';
import '../models/exercise.dart';
import '../models/target_face.dart';
import '../models/training_session.dart';
import '../state/personalization_view_model.dart';
import '../painters/target_painter.dart';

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
    final layout = layoutExercise(widget.exercise, widget.session.shots);
    final counting = layout.countingShots.toList();
    final total = counting.fold<double>(0, (a, s) => a + s.score);
    final avg = counting.isEmpty ? 0.0 : total / counting.length;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Отчёт по тренировке')),
        actions: [
          IconButton(
            tooltip: tr('Сохранить PDF'),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: () => _pdf(layout),
          ),
          IconButton(
            tooltip: tr('Скопировать отчёт'),
            icon: const Icon(Icons.copy_all_outlined),
            onPressed: () => _copy(layout),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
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
          Text(widget.exercise.label,
              style: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            tr('{p} очка · среднее {a}', {
              'p': total.toStringAsFixed(1),
              'a': avg.toStringAsFixed(2),
            }),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 12),
          // Мишень: в отчёте нужна одна, в удобном зуме.
          AspectRatio(
            aspectRatio: 1,
            child: Container(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
              ),
              clipBehavior: Clip.antiAlias,
              child: CustomPaint(
                painter: TargetPainter(
                  face: widget.face,
                  colors: colors,
                  visibleShots: widget.session.shots,
                  selectedShot: null,
                  currentSeriesNo: 1,
                  zoom: 1.0,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (!_detailed) ...[
            for (var i = 0; i < layout.series.length; i++)
              _seriesRow(theme, i + 1, layout.series[i]),
          ] else ...[
            for (var i = 0; i < layout.series.length; i++) ...[
              _seriesHeader(theme, i + 1, layout.series[i]),
              const SizedBox(height: 4),
              for (final shot in layout.series[i])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    tr('№{n} · {s} · X {x} · Y {y} мм', {
                      'n': shot.shotNumber,
                      's': shot.score.toStringAsFixed(1),
                      'x': shot.xMm.toStringAsFixed(1),
                      'y': shot.yMm.toStringAsFixed(1),
                    }),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 10),
            ],
            if (layout.sighting.isNotEmpty) ...[
              Text(tr('Пристрелка (не входит в зачёт)'),
                  style: theme.textTheme.titleSmall),
              for (final shot in layout.sighting)
                Text(
                  tr('P{n} · {s}', {
                    'n': shot.shotNumber,
                    's': shot.score.toStringAsFixed(1),
                  }),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _seriesRow(ThemeData theme, int no, List<dynamic> shots) {
    final sum = shots.fold<double>(0, (a, s) => a + (s.score as double));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Text(tr('Серия {n}', {'n': no}),
            style: theme.textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
        const Spacer(),
        Text('${sum.toStringAsFixed(1)}',
            style: theme.textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
      ]),
    );
  }

  Widget _seriesHeader(ThemeData theme, int no, List<dynamic> shots) {
    final sum = shots.fold<double>(0, (a, s) => a + (s.score as double));
    final avg = shots.isEmpty ? 0.0 : sum / shots.length;
    // СТП серии: средние координаты.
    var x = 0.0, y = 0.0;
    for (final s in shots) {
      x += (s.xMm as double);
      y += (s.yMm as double);
    }
    if (shots.isNotEmpty) {
      x /= shots.length;
      y /= shots.length;
    }
    final dist = math.sqrt(x * x + y * y);
    return Text(
      tr('Серия {n}: {sum} · среднее {avg} · СТП {d} мм', {
        'n': no,
        'sum': sum.toStringAsFixed(1),
        'avg': avg.toStringAsFixed(2),
        'd': dist.toStringAsFixed(1),
      }),
      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
    );
  }

  Future<void> _pdf(layout) async {
    final base = pw.Font.ttf(
        await rootBundle.load('assets/fonts/Roboto-regular.ttf'));
    final bold = pw.Font.ttf(
        await rootBundle.load('assets/fonts/Roboto-bold.ttf'));
    final doc = pw.Document();
    final counting = layout.countingShots.toList();
    final total = counting.fold<double>(0, (a, s) => a + s.score);
    final avg = counting.isEmpty ? 0.0 : total / counting.length;
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      theme: pw.ThemeData.withFont(base: base, bold: bold),
      build: (ctx) => [
        pw.Header(level: 0, text: widget.exercise.label),
        pw.Text(
            tr('Итог: {p} · среднее {a}', {
              'p': total.toStringAsFixed(1),
              'a': avg.toStringAsFixed(2),
            }),
            style: const pw.TextStyle(fontSize: 14)),
        pw.SizedBox(height: 12),
        for (var i = 0; i < layout.series.length; i++) ...[
          pw.Text(
              tr('Серия {n}', {'n': i + 1}),
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          for (final sh in layout.series[i])
            pw.Text(
                tr('№{n} · {s} · X {x} · Y {y} мм', {
                  'n': sh.shotNumber,
                  's': sh.score.toStringAsFixed(1),
                  'x': sh.xMm.toStringAsFixed(1),
                  'y': sh.yMm.toStringAsFixed(1),
                }),
                style: const pw.TextStyle(fontSize: 10)),
          pw.SizedBox(height: 8),
        ],
        if (layout.sighting.isNotEmpty) ...[
          pw.Text(tr('Пристрелка'),
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          for (final sh in layout.sighting)
            pw.Text(
                tr('P{n} · {s}', {
                  'n': sh.shotNumber,
                  's': sh.score.toStringAsFixed(1),
                }),
                style: const pw.TextStyle(fontSize: 10)),
        ],
      ],
    ));
    await Printing.sharePdf(
        bytes: await doc.save(), filename: 'nexus-report.pdf');
  }

  Future<void> _copy(layout) async {
    final buf = StringBuffer()
      ..writeln(widget.exercise.label)
      ..writeln(tr('Отчёт по тренировке'));
    final counting = layout.countingShots.toList();
    final total = counting.fold<double>(0, (a, s) => a + s.score);
    buf.writeln(tr('Итог: {p}', {'p': total.toStringAsFixed(1)}));
    for (var i = 0; i < layout.series.length; i++) {
      final shots = layout.series[i];
      final sum = shots.fold<double>(0, (a, s) => a + s.score);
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
