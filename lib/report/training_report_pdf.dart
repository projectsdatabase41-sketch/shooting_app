// Отзыв 25.12.2026: PDF-отчёт по тренировке — краткий (как в примере) и
// подробный (краткий + по каждой серии с мишенями и графиками).
// Тёмная тема, A4: фон #141117, панели #1B1721/#1F1A26, золото #F3D27A.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../i18n/i18n.dart';
import '../logic/series_layout.dart';
import '../models/exercise.dart';
import '../models/shot.dart';

const _bg = PdfColor.fromInt(0xFF141117);
const _panel = PdfColor.fromInt(0xFF1B1721);
const _panel2 = PdfColor.fromInt(0xFF1F1A26);
const _border = PdfColor.fromInt(0xFF332C3E);
const _ink = PdfColor.fromInt(0xFFF2EEF5);
const _muted = PdfColor.fromInt(0xFFB4A7C4);
const _gold = PdfColor.fromInt(0xFFF3D27A);
const _red = PdfColor.fromInt(0xFFFF7B7B);
const _blue = PdfColor.fromInt(0xFF7FB8FF);

/// СТП (средняя точка попадания) по списку выстрелов, мм.
List<double> stpOf(List<Shot> l) {
  if (l.isEmpty) return const [0, 0];
  final mx = l.fold<double>(0.0, (a, s) => a + s.xMm) / l.length;
  final my = l.fold<double>(0.0, (a, s) => a + s.yMm) / l.length;
  return [mx, my];
}

/// Поперечник (максимальное расстояние между пробоинами), мм.
double spreadOf(List<Shot> l) {
  var mx = 0.0;
  for (var i = 0; i < l.length; i++) {
    for (var j = i + 1; j < l.length; j++) {
      final dx = l[i].xMm - l[j].xMm;
      final dy = l[i].yMm - l[j].yMm;
      mx = math.max(mx, math.sqrt(dx * dx + dy * dy));
    }
  }
  return mx;
}

/// Сводка по выстрелам: сумма, средний, лучший, худший, в десятке.
({double sum, double avg, double best, double worst, int inTen, double spread}) _stats(List<Shot> l) {
  final sum = l.fold<double>(0.0, (a, s) => a + s.score);
  final avg = l.isEmpty ? 0.0 : sum / l.length;
  final best = l.isEmpty ? 0.0 : l.map((s) => s.score).reduce(math.max);
  final worst = l.isEmpty ? 0.0 : l.map((s) => s.score).reduce(math.min);
  final inTen = l.where((s) => s.score >= 10.0).length;
  return (sum: sum, avg: avg, best: best, worst: worst, inTen: inTen, spread: spreadOf(l));
}

Future<Uint8List> buildTrainingReportPdf({
  required Exercise exercise,
  required List<Shot> shots,
  required SeriesLayout layout,
  required String dateLabel,
  required String athlete,
  required bool detailed,
}) async {
  final base = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-bold.ttf'));
  final theme = pw.ThemeData.withFont(base: base, bold: bold);

  final counting = layout.countingShots.toList();
  final st = _stats(counting);
  final maxTotal = counting.length * 10.9;
  final series = layout.series;
  final exName = exercise.shownName;
  final who = athlete.trim();
  // Отзыв 35: номера зачётных выстрелов подряд (1–10, 11–20 …), без пристрелки.
  final sortedSeries = [
    for (final s in series) ([...s]..sort((a, b) => a.shotNumber.compareTo(b.shotNumber)))
  ];
  final ordBase = <int>[0];
  for (final s in sortedSeries) {
    ordBase.add(ordBase.last + s.length);
  }

  pw.Widget kpi(String label, String value, {PdfColor color = _ink}) => pw.Expanded(
        child: pw.Container(
          margin: const pw.EdgeInsets.symmetric(horizontal: 3),
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: pw.BoxDecoration(
            color: _panel2,
            borderRadius: pw.BorderRadius.circular(8),
            border: pw.Border.all(color: _border, width: 0.6),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(label.toUpperCase(),
                  style: const pw.TextStyle(fontSize: 6.2, color: _muted)),
              pw.SizedBox(height: 2),
              pw.Text(value,
                  style: pw.TextStyle(
                      fontSize: 12.5, fontWeight: pw.FontWeight.bold, color: color)),
            ],
          ),
        ),
      );

  pw.Widget panel(String title, pw.Widget child, {String? subtitle}) => pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 8),
        padding: const pw.EdgeInsets.all(9),
        decoration: pw.BoxDecoration(
          color: _panel,
          borderRadius: pw.BorderRadius.circular(10),
          border: pw.Border.all(color: _border, width: 0.7),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(title,
                style: pw.TextStyle(
                    fontSize: 10, fontWeight: pw.FontWeight.bold, color: _ink)),
            if (subtitle != null) ...[
              pw.SizedBox(height: 1),
              pw.Text(subtitle, style: const pw.TextStyle(fontSize: 6.5, color: _muted)),
            ],
            pw.SizedBox(height: 5),
            child,
          ],
        ),
      );

  // ---------------- мишень с пробоинами ----------------
  pw.Widget targetMap(List<Shot> list, {double size = 196}) {
    final maxR = list.fold<double>(0.0, (a, s) => math.max(a, s.radiusMm));
    const ring10 = 2.5;
    final lim = math.max(ring10 + 1.3, maxR + 0.9);
    final stp = stpOf(list);
    return pw.CustomPaint(
      size: PdfPoint(size, size),
      painter: (canvas, sz) {
        final cx = sz.x / 2, cy = sz.y / 2;
        final sc = (sz.x / 2 - 7) / lim;
        canvas
          ..setFillColor(_panel2)
          ..drawEllipse(cx, cy, sz.x / 2 - 1, sz.y / 2 - 1)
          ..fillPath()
          ..setStrokeColor(_border)
          ..setLineWidth(0.8)
          ..drawEllipse(cx, cy, sz.x / 2 - 2, sz.y / 2 - 2)
          ..strokePath()
          ..setStrokeColor(_muted)
          ..setLineWidth(0.35)
          ..drawLine(cx - sz.x / 2 + 7, cy, cx + sz.x / 2 - 7, cy)
          ..drawLine(cx, cy - sz.y / 2 + 7, cx, cy + sz.y / 2 - 7);
        // Зона 10 (красное кольцо).
        canvas
          ..setStrokeColor(_red)
          ..setLineWidth(0.9)
          ..drawEllipse(cx, cy, ring10 * sc, ring10 * sc)
          ..strokePath();
        // Пунктир поперечника.
        if (list.length >= 2) {
          Shot? a, b;
          var mx = 0.0;
          for (var i = 0; i < list.length; i++) {
            for (var j = i + 1; j < list.length; j++) {
              final dx = list[i].xMm - list[j].xMm;
              final dy = list[i].yMm - list[j].yMm;
              final d = math.sqrt(dx * dx + dy * dy);
              if (d > mx) {
                mx = d;
                a = list[i];
                b = list[j];
              }
            }
          }
          if (a != null && b != null) {
            canvas
              ..setStrokeColor(_blue)
              ..setLineWidth(0.5);
            final x1 = cx + a.xMm * sc, y1 = cy - a.yMm * sc;
            final x2 = cx + b.xMm * sc, y2 = cy - b.yMm * sc;
            const n = 14;
            for (var k = 0; k < n; k += 2) {
              final t1 = k / n, t2 = (k + 1) / n;
              canvas
                ..moveTo(x1 + (x2 - x1) * t1, y1 + (y2 - y1) * t1)
                ..lineTo(x1 + (x2 - x1) * t2, y1 + (y2 - y1) * t2);
            }
            canvas.strokePath();
          }
        }
        for (final s in list) {
          final x = cx + s.xMm * sc;
          final y = cy - s.yMm * sc;
          canvas
            ..setFillColor(_gold)
            ..drawEllipse(x, y, 2.0, 2.0)
            ..fillPath();
        }
        // Крест СТП.
        final sx = cx + stp[0] * sc, sy = cy - stp[1] * sc;
        canvas
          ..setStrokeColor(_blue)
          ..setLineWidth(0.8)
          ..drawLine(sx - 4, sy, sx + 4, sy)
          ..drawLine(sx, sy - 4, sx, sy + 4)
          ..strokePath();
      },
    );
  }

  // ---------------- столбики по сериям ----------------
  pw.Widget seriesBars({double w = 250, double h = 92}) {
    final sums = [for (final s in series) s.fold<double>(0.0, (a, sh) => a + sh.score)];
    final maxSum = sums.isEmpty ? 1.0 : sums.reduce(math.max);
    return pw.CustomPaint(
      size: PdfPoint(w, h),
      painter: (canvas, sz) {
        if (sums.isEmpty) return;
        final n = sums.length;
        final gap = sz.x / n;
        final bw = math.min(22.0, gap * 0.55);
        canvas
          ..setStrokeColor(_border)
          ..setLineWidth(0.4)
          ..drawLine(0, 2, sz.x, 2)
          ..strokePath();
        for (var i = 0; i < n; i++) {
          final bh = (sz.y - 12) * (sums[i] / maxSum);
          final x = gap * i + (gap - bw) / 2;
          canvas
            ..setFillColor(i == n - 1 ? _gold : _blue)
            ..drawRect(x, 3, bw, math.max(1.0, bh))
            ..fillPath();
        }
      },
    );
  }

  // ---------------- карта СТП и траектория ----------------
  pw.Widget trajectory(double w, double h) {
    final pts = [...counting]..sort((a, b) => a.shotNumber.compareTo(b.shotNumber));
    var lim = 2.5;
    for (final s in pts) {
      lim = math.max(lim, math.max(s.xMm.abs(), s.yMm.abs()) + 0.5);
    }
    final stp = stpOf(pts);
    return pw.CustomPaint(
      size: PdfPoint(w, h),
      painter: (canvas, sz) {
        final cx = sz.x / 2, cy = sz.y / 2;
        final sc = math.min(sz.x, sz.y) / 2 / lim * 0.92;
        canvas
          ..setStrokeColor(_border)
          ..setLineWidth(0.4)
          ..drawLine(0, cy, sz.x, cy)
          ..drawLine(cx, 0, cx, sz.y)
          ..strokePath();
        if (pts.isEmpty) return;
        canvas
          ..setStrokeColor(_blue)
          ..setLineWidth(0.55);
        for (var i = 0; i < pts.length; i++) {
          final x = cx + pts[i].xMm * sc, y = cy - pts[i].yMm * sc;
          if (i == 0) {
            canvas.moveTo(x, y);
          } else {
            canvas.lineTo(x, y);
          }
        }
        canvas.strokePath();
        for (final s in pts) {
          final x = cx + s.xMm * sc, y = cy - s.yMm * sc;
          canvas
            ..setFillColor(_gold)
            ..drawEllipse(x, y, 1.5, 1.5)
            ..fillPath();
        }
        final sx = cx + stp[0] * sc, sy = cy - stp[1] * sc;
        canvas
          ..setStrokeColor(_red)
          ..setLineWidth(0.8)
          ..drawLine(sx - 4, sy, sx + 4, sy)
          ..drawLine(sx, sy - 4, sx, sy + 4)
          ..strokePath();
      },
    );
  }

  // ---------------- динамика по выстрелам ----------------
  pw.Widget dynamics(List<Shot> list, double w, {double h = 84}) {
    final pts = [...list]..sort((a, b) => a.shotNumber.compareTo(b.shotNumber));
    var lo = 10.9, hi = 0.0;
    for (final s in pts) {
      lo = math.min(lo, s.score);
      hi = math.max(hi, s.score);
    }
    if (pts.isEmpty) return pw.SizedBox(height: h);
    final pad = math.max(0.15, (hi - lo) * 0.15);
    lo -= pad;
    hi += pad;
    return pw.CustomPaint(
      size: PdfPoint(w, h),
      painter: (canvas, sz) {
        final n = pts.length;
        final stepX = n <= 1 ? 0.0 : (sz.x - 8) / (n - 1);
        double yOf(double v) => 4 + (sz.y - 8) * (1 - (v - lo) / (hi - lo));
        canvas
          ..setStrokeColor(_border)
          ..setLineWidth(0.4)
          ..drawLine(0, yOf(st.avg), sz.x, yOf(st.avg))
          ..strokePath();
        canvas
          ..setStrokeColor(_gold)
          ..setLineWidth(1.1);
        for (var i = 0; i < n; i++) {
          final x = 4 + i * stepX, y = yOf(pts[i].score);
          if (i == 0) {
            canvas.moveTo(x, y);
          } else {
            canvas.lineTo(x, y);
          }
        }
        canvas.strokePath();
        canvas.setFillColor(_gold);
        for (var i = 0; i < n; i++) {
          canvas
            ..drawEllipse(4 + i * stepX, yOf(pts[i].score), 1.7, 1.7)
            ..fillPath();
        }
      },
    );
  }

  // ---------------- таблицы ----------------
  pw.Widget cell(String t, {bool head = false, PdfColor? color}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2.2),
        child: pw.Text(t,
            style: pw.TextStyle(
                fontSize: head ? 6.8 : 7.8,
                fontWeight: head ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: color ?? (head ? _gold : _ink))),
      );
  pw.TableRow row(List<String> cells, {bool head = false}) => pw.TableRow(
        decoration: head ? const pw.BoxDecoration(color: _panel2) : null,
        children: [for (final c in cells) cell(c, head: head)],
      );

  String f1(double v) => v.toStringAsFixed(1);

  // ---------------- страница 1: краткий отчёт ----------------
  final p1 = <pw.Widget>[
    pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('${tr('Отчёт по тренировке')} · $exName',
                style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _ink)),
            pw.SizedBox(height: 2),
            pw.Text(
                '$dateLabel · ${tr('{n} серий', {'n': '${series.length}'})} '
                '(${tr('{n} выстрелов', {'n': '${counting.length}'})})',
                style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ]),
        ),
        if (who.isNotEmpty)
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: pw.BoxDecoration(
                color: _panel2,
                borderRadius: pw.BorderRadius.circular(6),
                border: pw.Border.all(color: _gold, width: 0.6)),
            child: pw.Text(who,
                style: pw.TextStyle(
                    fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: _gold)),
          ),
      ],
    ),
    pw.SizedBox(height: 8),
    pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 8),
      padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: pw.BoxDecoration(
          color: _panel,
          borderRadius: pw.BorderRadius.circular(10),
          border: pw.Border.all(color: _border, width: 0.7)),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Text(f1(st.sum),
              style: pw.TextStyle(
                  fontSize: 30, fontWeight: pw.FontWeight.bold, color: _ink)),
          pw.SizedBox(width: 8),
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 4),
            child: pw.Text('${tr('очков из')} ${f1(maxTotal)} ${tr('макс.')}',
                style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ),
          pw.Spacer(),
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 4),
            child: pw.Text(
                '${counting.length} ${tr('выстрелов')} · ${st.inTen} ${tr('в десятке')}',
                style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ),
        ],
      ),
    ),
    pw.Row(children: [
      kpi(tr('Средний'), st.avg.toStringAsFixed(2)),
      kpi(tr('Лучший'), f1(st.best)),
      kpi(tr('Худший'), f1(st.worst)),
      kpi(tr('Поперечник'), '${f1(st.spread)} ${tr('мм')}'),
      kpi(tr('В десятке'), '${st.inTen} / ${counting.length}', color: _gold),
    ]),
    pw.SizedBox(height: 8),
    pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          flex: 11,
          child: panel(
            tr('Мишень'),
            targetMap(counting),
            subtitle: '${tr('Масштаб')}: ±${f1(math.max(2.5, counting.fold<double>(0.0, (a, s) => math.max(a, s.radiusMm))))} ${tr('мм')} · '
                '${tr('красное кольцо')} — ${tr('зона 10')} · ${tr('крест')} — ${tr('СТП')}',
          ),
        ),
        pw.Expanded(
          flex: 9,
          child: pw.Column(children: [
            panel(tr('Результат по сериям'), seriesBars(w: 220, h: 92),
                subtitle: '${tr('Сумма очков по сериям')}'),
            panel(
              tr('Динамика результата'),
              dynamics(counting, 220),
              subtitle: '${tr('мин')} ${f1(st.worst)} · ${tr('макс')} ${f1(st.best)} · ${tr('средняя')} ${st.avg.toStringAsFixed(2)}',
            ),
          ]),
        ),
      ],
    ),
    panel(tr('Карта СТП и траектория (X/Y, мм)'), trajectory(360, 96),
        subtitle: '${tr('СТП')}: ${f1(stpOf(counting)[0])} / ${f1(stpOf(counting)[1])} ${tr('мм')}'),
  ];

  // ---------------- страница 2: сводка по сериям + протокол ----------------
  final p2 = <pw.Widget>[
    pw.Text(tr('Детализация по сериям и выстрелам'),
        style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: _ink)),
    pw.SizedBox(height: 2),
    pw.Text(
        '${who.isEmpty ? '' : '$who · '}$exName · $dateLabel — ${f1(st.sum)} ${tr('очков')} · ${st.avg.toStringAsFixed(2)} ${tr('средний')}',
        style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
    pw.SizedBox(height: 8),
    pw.Text(tr('Сводка по сериям'),
        style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: _ink)),
    pw.SizedBox(height: 4),
    pw.Table(children: [
      row([tr('Серия'), tr('Выстрелы'), tr('Сумма'), tr('Средний'), tr('СТП (мм)'), tr('Статус')], head: true),
      for (var i = 0; i < series.length; i++)
        row([
          '${i + 1}',
          '${series[i].length}',
          f1(_stats(series[i]).sum),
          _stats(series[i]).avg.toStringAsFixed(2),
          '${f1(stpOf(series[i])[0])} / ${f1(stpOf(series[i])[1])}',
          tr('зачёт'),
        ]),
      if (layout.sighting.isNotEmpty)
        row([tr('Пристрелка'), '${layout.sighting.length}', f1(_stats(layout.sighting).sum), _stats(layout.sighting).avg.toStringAsFixed(2), '—', tr('не в зачёт')]),
      if (layout.extra.isNotEmpty)
        row([tr('Лишние'), '${layout.extra.length}', f1(_stats(layout.extra).sum), _stats(layout.extra).avg.toStringAsFixed(2), '—', tr('не в зачёт')]),
    ]),
    pw.SizedBox(height: 10),
    pw.Text('${tr('Полный протокол')} · ${counting.length} ${tr('выстрелов')}',
        style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: _ink)),
    pw.SizedBox(height: 4),
    pw.Table(children: [
      row([tr('Серия'), tr('№'), tr('Очки'), 'X, ${tr('мм')}', 'Y, ${tr('мм')}'], head: true),
      for (var i = 0; i < sortedSeries.length; i++)
        for (var k = 0; k < sortedSeries[i].length; k++)
          row([
            '${i + 1}',
            '${ordBase[i] + k + 1}',
            f1(sortedSeries[i][k].score),
            f1(sortedSeries[i][k].xMm),
            f1(sortedSeries[i][k].yMm),
          ]),
    ]),
  ];

  final doc = pw.Document();
  pw.PageTheme pt() => pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(22),
        theme: theme,
        buildBackground: (ctx) => pw.FullPage(
          ignoreMargins: true,
          child: pw.Container(color: _bg),
        ),
      );
  pw.Widget footer(pw.Context ctx) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 6),
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text('${who.isEmpty ? 'Nexus' : who} · $exName',
              style: const pw.TextStyle(fontSize: 6.5, color: _muted)),
          pw.Text('${tr('Сформировано автоматически')} · ${tr('Стр. {n} из {m}', {'n': '${ctx.pageNumber}', 'm': '${ctx.pagesCount}'})}',
              style: const pw.TextStyle(fontSize: 6.5, color: _muted)),
        ]),
      );

  doc.addPage(pw.MultiPage(
    pageTheme: pt(),
    footer: footer,
    build: (ctx) => [...p1, pw.SizedBox(height: 8), ...p2],
  ));

  if (detailed) {
    for (var i = 0; i < series.length; i++) {
      final s = [...series[i]]..sort((a, b) => a.shotNumber.compareTo(b.shotNumber));
      final ss = _stats(s);
      doc.addPage(pw.MultiPage(
        pageTheme: pt(),
        footer: footer,
        build: (ctx) => [
          pw.Text('${tr('Серия {n}', {'n': '${i + 1}'})} · $exName',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: _ink)),
          pw.SizedBox(height: 2),
          pw.Text('${tr('Сумма')} ${f1(ss.sum)} · ${tr('Среднее')} ${ss.avg.toStringAsFixed(2)} · '
              '${tr('СТП (мм)')} ${f1(stpOf(s)[0])} / ${f1(stpOf(s)[1])} · ${tr('Поперечник')} ${f1(ss.spread)} ${tr('мм')}',
              style: const pw.TextStyle(fontSize: 8, color: _muted)),
          pw.SizedBox(height: 8),
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(
              flex: 10,
              child: panel(tr('Мишень серии'), targetMap(s)),
            ),
            pw.Expanded(
              flex: 10,
              child: pw.Column(children: [
                panel(tr('Динамика серии'), dynamics(s, 240)),
                pw.Row(children: [
                  kpi(tr('Сумма'), f1(ss.sum)),
                  kpi(tr('Среднее'), ss.avg.toStringAsFixed(2)),
                  kpi(tr('В десятке'), '${ss.inTen} / ${s.length}', color: _gold),
                ]),
              ]),
            ),
          ]),
          pw.SizedBox(height: 2),
          pw.Text(tr('Протокол серии'),
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: _ink)),
          pw.SizedBox(height: 4),
          pw.Table(children: [
            row([tr('№'), tr('Очки'), 'X, ${tr('мм')}', 'Y, ${tr('мм')}'], head: true),
            for (var k = 0; k < s.length; k++)
              row(['${ordBase[i] + k + 1}', f1(s[k].score), f1(s[k].xMm), f1(s[k].yMm)]),
          ]),
        ],
      ));
    }
  }
  return doc.save();
}
