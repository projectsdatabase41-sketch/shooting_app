// Отзыв 36 (26.12.2026): PDF-отчёт по тренировке — краткий (как в примере) и
// подробный (краткий + по каждой серии с мишенями и графиками).
// Тёмная тема, A4: фон #141117, панели #1B1721/#1F1A26, золото #F3D27A.
//
// Правки отзыва 36: очки с десятыми, «центральных» целым числом; KPI «В десятке»
// заменён на «Центральных»; «Результат по сериям» (столбики) — график стабильности
// с двумя линиями (очки выстрела + СТП серии, мм от центра); компактная карта СТП
// (1 — первый, N — последний); сводка по сериям упрощена, СТП — стрелкой; полный
// протокол на последнюю страницу (без колонки «Серия», X/Y вместе, очки со
// стрелкой направления); страницы серий без повтора даты/имени и мелкого текста
// в заголовке, мишень с кольцами, динамика серии с разметкой осей и подписью
// роста/спада; добавлен график отклонений выстрелов (мм между соседними).
//
// ВАЖНО: холст pw.CustomPaint в package:pdf —native PDF-координаты, Y вверх.
// Поэтому мм-координаты выстрела откладываются как cy + yMm * sc (в Flutter-
// пейнтерах Y вниз, там нужно cy - yMm * sc).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../i18n/i18n.dart';
import '../logic/series_layout.dart';
import '../models/comment.dart';
import '../models/exercise.dart';
import '../models/shot.dart';
import '../models/target_face.dart';

const _bg = PdfColor.fromInt(0xFF141117);
const _panel = PdfColor.fromInt(0xFF1B1721);
const _panel2 = PdfColor.fromInt(0xFF1F1A26);
const _border = PdfColor.fromInt(0xFF332C3E);
const _ink = PdfColor.fromInt(0xFFF2EEF5);
const _muted = PdfColor.fromInt(0xFFB4A7C4);
const _gold = PdfColor.fromInt(0xFFF3D27A);
const _red = PdfColor.fromInt(0xFFFF7B7B);
const _blue = PdfColor.fromInt(0xFF7FB8FF);
/// Градиент траектории СТП: «холодный» — первый выстрел, «тёплый» — последний.
const _trajCold = PdfColor.fromInt(0xFF6FB3FF);
const _trajWarm = PdfColor.fromInt(0xFFFF7B3D);

/// Линейная интерполяция цветов.
PdfColor lerpColor(PdfColor a, PdfColor b, double t) => PdfColor(
      a.red + (b.red - a.red) * t,
      a.green + (b.green - a.green) * t,
      a.blue + (b.blue - a.blue) * t,
    );

/// Подписи осей графиков.
const _tick = pw.TextStyle(fontSize: 5.5, color: _muted);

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

/// Сводка по выстрелам: сумма, средний, лучший, худший, центральных, поперечник.
({double sum, double avg, double best, double worst, int central, double spread})
    _stats(List<Shot> l) {
  final sum = l.fold<double>(0.0, (a, s) => a + s.score);
  final avg = l.isEmpty ? 0.0 : sum / l.length;
  final best = l.isEmpty ? 0.0 : l.map((s) => s.score).reduce(math.max);
  final worst = l.isEmpty ? 0.0 : l.map((s) => s.score).reduce(math.min);
  // «Центральных» — выстрелы в десятке (10.x), целым числом.
  final central = l.where((s) => s.score >= 10.0).length;
  return (
    sum: sum,
    avg: avg,
    best: best,
    worst: worst,
    central: central,
    spread: spreadOf(l)
  );
}

String f1(double v) => v.toStringAsFixed(1);

Future<Uint8List> buildTrainingReportPdf({
  required Exercise exercise,
  required List<Shot> shots,
  required SeriesLayout layout,
  required String dateLabel,
  required String athlete,
  required bool detailed,
  List<Comment> notes = const [],
}) async {
  final base = pw.TtfFont(await rootBundle.load('assets/fonts/Roboto-regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-bold.ttf'));
  final theme = pw.ThemeData.withFont(base: base, bold: bold);
  // Документ создаётся заранее: пейнтер мишени рисует номера габаритов
  // через PdfGraphics.drawString (отзыв 01.01 п.6).
  final doc = pw.Document();
  // Шрифт для номеров габаритов на мишенях (PdfGraphics.drawString) —
  // встроенный Roboto, не Type1 Helvetica (та не поддерживает Unicode).
  late final PdfFont numFont = base.buildFont(doc.document);

  final counting = layout.countingShots.toList();
  final st = _stats(counting);
  final series = layout.series;
  final exName = exercise.shownName;
  final who = athlete.trim();
  // Отзыв 35: номера зачётных выстрелов подряд (1–10, 11–20 …), без пристрелки.
  final sortedSeries = [
    for (final s in series) ([...s]..sort((a, b) => a.shotNumber.compareTo(b.shotNumber)))
  ];
  // Сквозной порядок зачётных выстрелов 1..N.
  final allShots = [for (final s in sortedSeries) ...s];
  final ordBase = <int>[0];
  for (final s in sortedSeries) {
    ordBase.add(ordBase.last + s.length);
  }

  // Отзыв 01.01 п.5,8,9: заметки (к выстрелам и к сериям) для PDF.
  final shotNoteCount = <String, int>{};
  for (final n in notes) {
    if (n.level == CommentLevel.shot && n.shotId != null) {
      shotNoteCount.update(n.shotId!, (v) => v + 1, ifAbsent: () => 1);
    }
  }

  /// Кол-во заметок к серии: к её выстрелам + заметка к самой серии.
  int seriesNoteCount(int seriesNo, List<Shot> shots) {
    final ids = shots.map((s) => s.id).toSet();
    var c = 0;
    for (final n in notes) {
      if (n.level == CommentLevel.series && n.seriesNo == seriesNo) c++;
      if (n.level == CommentLevel.shot && n.shotId != null && ids.contains(n.shotId)) c++;
    }
    return c;
  }

  pw.Widget kpi(String label, String value,
          {PdfColor color = _ink, double valueSize = 12.5, bool compact = false}) =>
      pw.Expanded(
        child: pw.Container(
          margin: pw.EdgeInsets.symmetric(horizontal: compact ? 2 : 3),
          padding: pw.EdgeInsets.symmetric(
              horizontal: compact ? 4 : 6, vertical: compact ? 3 : 6),
          decoration: pw.BoxDecoration(
            color: _panel2,
            borderRadius: pw.BorderRadius.circular(8),
            border: pw.Border.all(color: _border, width: 0.6),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(label.toUpperCase(),
                  style: pw.TextStyle(
                      fontSize: compact ? 5.8 : 6.2, color: _muted)),
              pw.SizedBox(height: 2),
              pw.Text(value,
                  style: pw.TextStyle(
                      fontSize: valueSize, fontWeight: pw.FontWeight.bold, color: color)),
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

  // ---------------- стрелка направления (вектор в мм, Y вверх) ----------------
  /// Стрелка по вектору смещения (dx, dy, мм): для СТП — от центра мишени,
  /// для выстрела — direction от центра к пробоине. При нулевом векторе — точка.
  pw.Widget directionArrow(double dx, double dy, {double size = 11, PdfColor color = _blue}) {
    return pw.CustomPaint(
      size: PdfPoint(size, size),
      painter: (canvas, sz) {
        final len = math.sqrt(dx * dx + dy * dy);
        final cx = sz.x / 2, cy = sz.y / 2;
        if (len < 0.05) {
          canvas
            ..setFillColor(color)
            ..drawEllipse(cx, cy, 1.3, 1.3)
            ..fillPath();
          return;
        }
        final ux = dx / len, uy = dy / len;
        final half = size / 2 - 1.5;
        final hx = cx + ux * half, hy = cy + uy * half;
        canvas
          ..setStrokeColor(color)
          ..setLineWidth(1.0)
          ..moveTo(cx - ux * half, cy - uy * half)
          ..lineTo(hx, hy);
        final ang = math.atan2(uy, ux) + math.pi;
        for (final s in [-0.5, 0.5]) {
          canvas
            ..moveTo(hx, hy)
            ..lineTo(hx + math.cos(ang + s) * 3.4, hy + math.sin(ang + s) * 3.4);
        }
        canvas.strokePath();
      },
    );
  }

  // ---------------- мишень с кольцами и пробоинами ----------------
  pw.Widget targetMap(List<Shot> list, {double size = 190, bool seriesZoom = false}) {
    final face = TargetFace.byCode(exercise.targetFaceCode);
    final rings = face.ringRadiiMm;
    final stp = stpOf(list);

    // Видимая область: центр bbox пробоин, полукадр halfView мм.
    // Отзыв 42: зум заметно слабее — поле шире, чтобы вокруг кучки была
    // видна часть мишени, а пробоины не были огромными: для серии
    // halfView = max(span*1.5, 12 мм), для главной — max(span*1.2, 15 мм).
    var viewX = 0.0, viewY = 0.0;
    var halfView = face.faceRadiusMm;
    if (list.isNotEmpty) {
      var minX = list.first.xMm, maxX = minX;
      var minY = list.first.yMm, maxY = minY;
      for (final s in list.skip(1)) {
        minX = math.min(minX, s.xMm);
        maxX = math.max(maxX, s.xMm);
        minY = math.min(minY, s.yMm);
        maxY = math.max(maxY, s.yMm);
      }
      viewX = (minX + maxX) / 2;
      viewY = (minY + maxY) / 2;
      final span = math.max(maxX - minX, maxY - minY);
      halfView = seriesZoom
          ? math.max(span * 1.1, 8)
          : math.max(span * 1.0, 8);
    }

    const paper = PdfColor.fromInt(0xFFB0BEC5);
    const bullseye = PdfColor.fromInt(0xFF1A1A1A);
    const ringLine = PdfColor.fromInt(0xFFEDEDED); // белые габариты — контраст на тёмном фоне
    const ipscLine = PdfColor.fromInt(0xFF6B4F35);
    const ipscOuter = PdfColor.fromInt(0xFFB98F5E);
    const ipscD = PdfColor.fromInt(0xFFB98F5E);
    const ipscC = PdfColor.fromInt(0xFFD9B98A);
    const ipscA = PdfColor.fromInt(0xFFF2D49B);

    PdfColor archeryColor(int ring) {
      if (ring >= 9) return const PdfColor.fromInt(0xFFFFD84A);
      if (ring >= 7) return const PdfColor.fromInt(0xFFE53935);
      if (ring >= 5) return const PdfColor.fromInt(0xFF3FA7E0);
      if (ring >= 3) return const PdfColor.fromInt(0xFF1B1B1B);
      return const PdfColor.fromInt(0xFFFFFFFF);
    }

    return pw.CustomPaint(
      size: PdfPoint(size, size),
      painter: (canvas, sz) {
        final sc = (math.min(sz.x, sz.y) / 2 - 5) / halfView;
        double px(double xMm) => sz.x / 2 + (xMm - viewX) * sc;
        double py(double yMm) => sz.y / 2 + (yMm - viewY) * sc;
        void circle(double xMm, double yMm, double rMm, PdfColor color) {
          canvas
            ..setFillColor(color)
            ..drawEllipse(px(xMm), py(yMm), rMm * sc, rMm * sc)
            ..fillPath();
        }
        void polygon(List<List<double>> points, PdfColor fill) {
          if (points.isEmpty) return;
          canvas.moveTo(px(points.first[0]), py(points.first[1]));
          for (final p in points.skip(1)) {
            canvas.lineTo(px(p[0]), py(p[1]));
          }
          canvas
            ..closePath()
            ..setFillColor(fill)
            ..setStrokeColor(ipscLine)
            ..setLineWidth(0.45)
            ..fillAndStrokePath();
        }

        canvas
          ..setFillColor(_panel2)
          ..drawRect(1, 1, sz.x - 2, sz.y - 2)
          ..fillPath();
        canvas.saveContext();
        canvas
          ..drawRect(2, 2, sz.x - 4, sz.y - 4)
          ..clipPath();

        if (face.zones.isNotEmpty) {
          // IPSC: настоящие контуры зон, от внешней к внутренней.
          final outline = face.outline;
          if (outline != null) polygon(outline.poly, ipscOuter);
          for (var i = face.zones.length - 1; i >= 0; i--) {
            final color = i == 0 ? ipscA : (i == 1 ? ipscC : ipscD);
            polygon(face.zones[i].poly, color);
          }
        } else if (face.isArchery) {
          circle(0, 0, face.faceRadiusMm, paper);
          for (var i = rings.length - 1; i >= 0; i--) {
            circle(0, 0, rings[i], archeryColor(10 - i));
          }
        } else {
          // Бланк ISSF — квадрат, яблоко — чёрный круг.
          final r = face.faceRadiusMm;
          canvas
            ..setFillColor(paper)
            ..drawRect(px(-r), py(-r), 2 * r * sc, 2 * r * sc)
            ..fillPath();
          if (face.bullseyeRadiusMm > 0) {
            circle(0, 0, face.bullseyeRadiusMm, bullseye);
          }
        }

        if (face.zones.isEmpty) {
          for (var i = 0; i < rings.length; i++) {
            canvas
              ..setStrokeColor(ringLine)
              ..setLineWidth(0.35)
              ..drawEllipse(px(0), py(0), rings[i] * sc, rings[i] * sc)
              ..strokePath();
          }
          final innerTen = face.innerTenRadiusMm;
          if (innerTen != null) {
            canvas
              ..setStrokeColor(ringLine)
              ..setLineWidth(0.35)
              ..drawEllipse(px(0), py(0), innerTen * sc, innerTen * sc)
              ..strokePath();
          }
        }
        // Отзыв 01.01 п.6: номера габаритов прямо на мишени — через
        // PdfGraphics.drawString (позиционирование виджетами давало
        // огромные цифры). Пропускаем кольца, слишком близкие по пикселям.
        if (face.zones.isEmpty && rings.isNotEmpty) {
          canvas.setFillColor(ringLine);
          var lastY = double.infinity;
          for (var i = 0; i < rings.length; i++) {
            final y = py(rings[i]);
            if ((lastY - y).abs() < 8) continue;
            lastY = y;
            canvas.drawString(numFont, 5, '${rings.length - i}', px(0) - 2, y - 1.5);
          }
        }
        canvas.restoreContext();

        // Пунктир поперечника (не координатная сетка).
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
            canvas..setStrokeColor(_blue)..setLineWidth(0.5);
            final x1 = px(a.xMm), y1 = py(a.yMm);
            final x2 = px(b.xMm), y2 = py(b.yMm);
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

        // Реальный калибр мишени; для IPSC с caliberMm = 0 оставляем
        // минимальный видимый кружок. Отзыв 42: калибр не раздувать —
        // ограничить сверху, чтобы пробоины не были огромными.
        // Отзыв 29.12 (скриншот): в сериях пробоины крупнее — место есть.
        // Отзыв 30.12: пробоины по реальному калибру в масштабе (без обрезки).
        final holeRadius = math.max(1.2, face.caliberRadiusMm * sc);

        // Отзыв 01.01 п.3 (откат правки 31.12): слои — для КАЖДОГО выстрела
        // заливка + контур за одну итерацию, следующий перекрывает предыдущий.
        for (final s in list) {
          canvas
            ..setFillColor(_gold)
            ..setStrokeColor(const PdfColor.fromInt(0xFF3B2B00))
            ..setLineWidth(0.7)
            ..drawEllipse(px(s.xMm), py(s.yMm), holeRadius, holeRadius)
            ..fillAndStrokePath();
        }
        if (list.isNotEmpty) {
          final sx = px(stp[0]), sy = py(stp[1]);
          canvas
            ..setStrokeColor(_blue)
            ..setLineWidth(0.8)
            ..drawLine(sx - 4, sy, sx + 4, sy)
            ..drawLine(sx, sy - 4, sx, sy + 4)
            ..strokePath();
        }
        canvas
          ..setStrokeColor(_border)
          ..setLineWidth(0.8)
          ..drawRect(1, 1, sz.x - 2, sz.y - 2)
          ..strokePath();
      },
    );
  }

  // ---------------- карта СТП и траектория (компактная, квадратная) ----------------
  /// Сетка, точки по порядку выстрелов, соединённые линиями градиентом
  /// «холодный» → «тёплый» (первый → последний выстрел); кружок — первый,
  /// квадрат — последний выстрел, крест — СТП.
  pw.Widget trajectoryMap(double size) {
    final pts = allShots;
    var minX = 0.0, maxX = 0.0, minY = 0.0, maxY = 0.0;
    if (pts.isNotEmpty) {
      minX = maxX = pts.first.xMm;
      minY = maxY = pts.first.yMm;
      for (final s in pts.skip(1)) {
        minX = math.min(minX, s.xMm);
        maxX = math.max(maxX, s.xMm);
        minY = math.min(minY, s.yMm);
        maxY = math.max(maxY, s.yMm);
      }
    }
    // Центрируем по bbox и оставляем только небольшой запас вокруг крайних
    // точек: дальняя пробоина почти касается края карты.
    final viewX = (minX + maxX) / 2;
    final viewY = (minY + maxY) / 2;
    final halfSpan = math.max(maxX - minX, maxY - minY) / 2;
    final lim = math.max(halfSpan * 1.08, 0.5);
    final stp = stpOf(pts);
    final sc = (size / 2 - 8) / lim;
    const scaleSteps = [0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000];
    var scaleMm = scaleSteps.first;
    for (final step in scaleSteps) {
      if (step <= lim / 2) scaleMm = step;
    }
    final scaleLabel = scaleMm.toStringAsFixed(scaleMm < 1 ? 1 : 0);
    return pw.SizedBox(
      width: size,
      height: size,
      child: pw.Stack(children: [
        pw.CustomPaint(
          size: PdfPoint(size, size),
          painter: (canvas, sz) {
            final cx = sz.x / 2, cy = sz.y / 2;
            final mapSc = (math.min(sz.x, sz.y) / 2 - 8) / lim;
            canvas
              ..setStrokeColor(_border)
              ..setLineWidth(0.4)
              ..drawRect(1, 1, sz.x - 2, sz.y - 2)
              ..drawLine(0, cy, sz.x, cy)
              ..drawLine(cx, 0, cx, sz.y)
              ..strokePath();
            if (pts.isEmpty) return;
            final n = pts.length;
            double px(double xMm) => cx + (xMm - viewX) * mapSc;
            double py(double yMm) => cy + (yMm - viewY) * mapSc;
            // Траектория — градиентом: каждый сегмент крашен в lerp(холодный, тёплый).
            canvas.setLineWidth(0.55);
            for (var i = 0; i < n - 1; i++) {
              final t = n > 1 ? (i + 0.5) / (n - 1) : 0.0;
              canvas
                ..setStrokeColor(lerpColor(_trajCold, _trajWarm, t))
                ..moveTo(px(pts[i].xMm), py(pts[i].yMm))
                ..lineTo(px(pts[i + 1].xMm), py(pts[i + 1].yMm))
                ..strokePath();
            }
            for (var i = 0; i < n; i++) {
              final x = px(pts[i].xMm), y = py(pts[i].yMm);
              // Точки тоже по градиенту: t = 0 — первый, t = 1 — последний.
              final c = lerpColor(_trajCold, _trajWarm, n > 1 ? i / (n - 1) : 0);
              if (i == 0) {
                // Первый выстрел — векторный кружок (глифа ● в Roboto нет).
                canvas
                  ..setFillColor(c)
                  ..drawEllipse(x, y, 2.6, 2.6)
                  ..fillPath();
              } else if (i == n - 1) {
                // Последний выстрел — векторный квадрат (глифа ■ в Roboto нет).
                canvas
                  ..setFillColor(c)
                  ..drawRect(x - 2.2, y - 2.2, 4.4, 4.4)
                  ..fillPath();
              } else {
                canvas
                  ..setFillColor(c)
                  ..drawEllipse(x, y, 1.3, 1.3)
                  ..fillPath();
              }
            }
            final sx = px(stp[0]), sy = py(stp[1]);
            canvas
              ..setStrokeColor(_red)
              ..setLineWidth(0.8)
              ..drawLine(sx - 4, sy, sx + 4, sy)
              ..drawLine(sx, sy - 4, sx, sy + 4)
              ..strokePath();
          },
        ),
        // Масштабная линейка прямо на карте, чтобы понятен был размер в мм.
        pw.Positioned(
          left: 8,
          bottom: 5,
          child: pw.Row(children: [
            pw.Container(width: scaleMm * sc, height: 1, color: _muted),
            pw.SizedBox(width: 3),
            pw.Text('$scaleLabel ${tr('мм')}', style: _tick),
          ]),
        ),
      ]),
    );
  }

  // ---------------- график с разметкой осей ----------------
  /// Обрамление графика: [plot] занимает область между полями, вокруг —
  /// сетка рисуется в [plot], подписи — виджетами. [yTicks]/[xTicks] — пары
  /// (доля 0..1 от низа/левого края, подпись); [yTicksRight] — вторая ось справа.
  pw.Widget framedChart({
    required double w,
    required double h,
    required pw.Widget plot,
    required List<(double, String)> yTicks,
    required List<(double, String)> xTicks,
    required String yTitle,
    required String xTitle,
    List<(double, String)>? yTicksRight,
    String? yTitleRight,
  }) {
    const padL = 24.0, padT = 9.0, padB = 20.0;
    final padR = yTicksRight == null ? 4.0 : 26.0;
    final totalH = padT + h + padB;
    final plotW = w - padL - padR;
    return pw.SizedBox(
      width: w,
      height: totalH,
      child: pw.Stack(children: [
        pw.Positioned(
            left: padL, right: padR, top: padT, bottom: padB, child: plot),
        pw.Positioned(
            left: padL,
            top: 0,
            child: pw.Text(yTitle, style: _tick)),
        if (yTitleRight != null)
          pw.Positioned(
              left: w - padR,
              top: 0,
              child: pw.SizedBox(
                  width: padR,
                  child: pw.Text(yTitleRight,
                      style: _tick, textAlign: pw.TextAlign.right))),
        for (final t in yTicks)
          pw.Positioned(
            left: 0,
            top: h + padB - t.$1 * h - 3,
            child: pw.SizedBox(
                width: padL - 3,
                child: pw.Text(t.$2, style: _tick, textAlign: pw.TextAlign.right)),
          ),
        if (yTicksRight != null)
          for (final t in yTicksRight)
            pw.Positioned(
              left: w - padR + 3,
              top: h + padB - t.$1 * h - 3,
              child: pw.SizedBox(
                  width: padR - 3,
                  child: pw.Text(t.$2, style: _tick, textAlign: pw.TextAlign.left)),
            ),
        for (final t in xTicks)
          pw.Positioned(
            left: padL + t.$1 * plotW - 8,
            top: padT + h + 2,
            child: pw.SizedBox(
                width: 16,
                child: pw.Text(t.$2,
                    style: _tick, textAlign: pw.TextAlign.center)),
          ),
        pw.Positioned(
          left: padL,
          top: padT + h + 11,
          child: pw.SizedBox(
              width: plotW,
              child: pw.Text(xTitle,
                  style: _tick, textAlign: pw.TextAlign.center)),
        ),
      ]),
    );
  }

  /// Сетка (3 горизонтали) inside plot-области.
  void grid(PdfGraphics canvas, PdfPoint sz) {
    canvas..setStrokeColor(_border)..setLineWidth(0.3);
    for (final t in [0.0, 0.5, 1.0]) {
      final y = 4 + (sz.y - 8) * t;
      canvas.moveTo(0, y);
      canvas.lineTo(sz.x, y);
    }
    canvas.strokePath();
  }

  // ---------------- динамика по выстрелам (очки, с разметкой) ----------------
  ({pw.Widget chart, List<(double, String)> yTicks}) dynamics(List<Shot> list,
      {double h = 84}) {
    final pts = [...list]..sort((a, b) => a.shotNumber.compareTo(b.shotNumber));
    if (pts.isEmpty) {
      return (chart: pw.SizedBox(height: h), yTicks: const []);
    }
    var lo = 10.9, hi = 0.0;
    for (final s in pts) {
      lo = math.min(lo, s.score);
      hi = math.max(hi, s.score);
    }
    final pad = math.max(0.15, (hi - lo) * 0.15);
    lo -= pad;
    // Шкала — не выше фактического максимума выстрелов (≤10.9, без 11.1).
    hi = math.min(hi, 10.9);
    final n = pts.length;
    final chart = pw.CustomPaint(
      painter: (canvas, sz) {
        grid(canvas, sz);
        final stepX = n <= 1 ? 0.0 : (sz.x - 8) / (n - 1);
        // Отзыв 31.12: холст pdf — Y вверх, поэтому больший результат = выше:
    // без инверсии высокие очки (10.8–10.9) рисовались внизу, как 10.2.
    double yOf(double v) => 4 + (sz.y - 8) * ((v - lo) / (hi - lo));
        // Средняя — пунктир.
        canvas..setStrokeColor(_muted)..setLineWidth(0.4);
        final ya = yOf(st.avg);
        const dn = 16;
        for (var k = 0; k < dn; k += 2) {
          canvas
            ..moveTo(sz.x * k / dn, ya)
            ..lineTo(sz.x * (k + 1) / dn, ya);
        }
        canvas.strokePath();
        // Линия очков.
        canvas..setStrokeColor(_gold)..setLineWidth(1.1);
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
    return (
      chart: chart,
      yTicks: [(1.0, f1(hi)), (0.5, f1((hi + lo) / 2)), (0.0, f1(lo))],
    );
  }

  // ---------------- график стабильности результата (две линии) ----------------
  /// Золото — очки каждого выстрела по порядку 1..N (ось Y слева, очки);
  /// синий — СТП серии как расстояние от центра, мм (ось Y справа), точка
  /// серии стоит на середине её выстрелов по оси X (номер выстрела).
  ({pw.Widget chart, List<(double, String)> yLeft, List<(double, String)> yRight})
      stability() {
    final xs = <double>[], scores = <double>[];
    final sx = <double>[], smm = <double>[];
    var ord = 0;
    for (final s in sortedSeries) {
      if (s.isEmpty) continue;
      for (final sh in s) {
        ord++;
        xs.add(ord.toDouble());
        scores.add(sh.score);
      }
      final stp = stpOf(s);
      sx.add(ord - s.length / 2.0 + 0.5);
      smm.add(math.sqrt(stp[0] * stp[0] + stp[1] * stp[1]));
    }
    if (xs.isEmpty) {
      return (
        chart: pw.SizedBox(height: 84),
        yLeft: const [],
        yRight: const [],
      );
    }
    var lo = 10.9, hi = 0.0;
    for (final v in scores) {
      lo = math.min(lo, v);
      hi = math.max(hi, v);
    }
    final pad = math.max(0.15, (hi - lo) * 0.15);
    lo -= pad;
    // Шкала — не выше фактического максимума выстрелов (≤10.9, без 11.1).
    hi = math.min(hi, 10.9);
    var mMax = 0.1;
    for (final v in smm) {
      mMax = math.max(mMax, v);
    }
    mMax *= 1.15;
    final n = xs.length;
    final chart = pw.CustomPaint(
      painter: (canvas, sz) {
        grid(canvas, sz);
        final stepX = n <= 1 ? 0.0 : (sz.x - 8) / (n - 1);
        double xOf(double o) => 4 + (o - 1) * stepX;
        double yOf(double v) => 4 + (sz.y - 8) * (1 - (v - lo) / (hi - lo));
        double yMm(double v) => 4 + (sz.y - 8) * (1 - v / mMax);
        // Синий: СТП серии, мм от центра (правая ось).
        canvas..setStrokeColor(_blue)..setLineWidth(1.0);
        for (var i = 0; i < sx.length; i++) {
          final x = xOf(sx[i]), y = yMm(smm[i]);
          if (i == 0) {
            canvas.moveTo(x, y);
          } else {
            canvas.lineTo(x, y);
          }
        }
        canvas.strokePath();
        canvas.setFillColor(_blue);
        for (var i = 0; i < sx.length; i++) {
          canvas
            ..drawEllipse(xOf(sx[i]), yMm(smm[i]), 1.6, 1.6)
            ..fillPath();
        }
        // Золото: очки выстрела (левая ось).
        canvas..setStrokeColor(_gold)..setLineWidth(1.1);
        for (var i = 0; i < n; i++) {
          final x = xOf(xs[i]), y = yOf(scores[i]);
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
            ..drawEllipse(xOf(xs[i]), yOf(scores[i]), 1.5, 1.5)
            ..fillPath();
        }
      },
    );
    return (
      chart: chart,
      yLeft: [(1.0, f1(hi)), (0.5, f1((hi + lo) / 2)), (0.0, f1(lo))],
      yRight: [(1.0, f1(mMax)), (0.5, f1(mMax / 2)), (0.0, '0.0')],
    );
  }

  // ---------------- график отклонений выстрелов (мм между соседними) ----------------
  ({pw.Widget chart, List<(double, String)> yTicks}) deviations() {
    final pts = allShots;
    if (pts.length < 2) {
      return (chart: pw.SizedBox(height: 84), yTicks: const []);
    }
    final ds = <double>[];
    for (var i = 1; i < pts.length; i++) {
      final dx = pts[i].xMm - pts[i - 1].xMm;
      final dy = pts[i].yMm - pts[i - 1].yMm;
      ds.add(math.sqrt(dx * dx + dy * dy));
    }
    var hi = 0.1;
    for (final d in ds) {
      hi = math.max(hi, d);
    }
    hi *= 1.15;
    final m = ds.length;
    final chart = pw.CustomPaint(
      painter: (canvas, sz) {
        grid(canvas, sz);
        final stepX = m <= 1 ? 0.0 : (sz.x - 8) / (m - 1);
        double yOf(double v) => 4 + (sz.y - 8) * (1 - v / hi);
        canvas..setStrokeColor(_blue)..setLineWidth(1.1);
        for (var i = 0; i < m; i++) {
          final x = 4 + i * stepX, y = yOf(ds[i]);
          if (i == 0) {
            canvas.moveTo(x, y);
          } else {
            canvas.lineTo(x, y);
          }
        }
        canvas.strokePath();
        canvas.setFillColor(_blue);
        for (var i = 0; i < m; i++) {
          canvas..drawEllipse(4 + i * stepX, yOf(ds[i]), 1.5, 1.5)..fillPath();
        }
      },
    );
    return (
      chart: chart,
      yTicks: [(1.0, f1(hi)), (0.5, f1(hi / 2)), (0.0, '0.0')],
    );
  }

  // ---------------- таблицы ----------------
  pw.Widget cell(String t,
      {bool head = false,
      bool bold = false,
      PdfColor? color,
      double? fontSize,
      double padY = 2.2}) => pw.Padding(
        padding: pw.EdgeInsets.symmetric(horizontal: 3, vertical: padY),
        child: pw.Text(t,
            style: pw.TextStyle(
                fontSize: fontSize ?? (head ? 6.8 : 7.8),
                fontWeight:
                    head || bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: color ?? (head ? _gold : _ink))),
      );
  pw.TableRow row(List<String> cells, {bool head = false, double? fontSize}) => pw.TableRow(
        decoration: head ? const pw.BoxDecoration(color: _panel2) : null,
        children: [for (final c in cells) cell(c, head: head, fontSize: fontSize)],
      );
  pw.TableRow rowW(List<pw.Widget> cells, {bool head = false}) => pw.TableRow(
        decoration: head ? const pw.BoxDecoration(color: _panel2) : null,
        children: cells,
      );

  /// Протокол выстрелов: № | очки со стрелкой направления | X / Y.
  /// Узкая таблица — справа остаётся место под текстовую отметку к выстрелу.
  /// [fontSize] увеличен для полного протокола, [highlightScores] подсвечивает
  /// значения очков золотым жирным (отзыв 42).
  /// [noteCounts] (отзыв 01.01 п.7,8): добавляет колонку «Заметка» (кол-во
  /// заметок к выстрелу); колонки при этом уже.
  pw.Widget protocolTable(List<Shot> list, int ordStart,
          {double fontSize = 7.8,
          bool highlightScores = false,
          Map<String, int>? noteCounts}) =>
      pw.Table(
        columnWidths: noteCounts == null
            ? const {
                0: pw.FixedColumnWidth(34),
                1: pw.FixedColumnWidth(78),
                2: pw.FixedColumnWidth(88),
              }
            : {
                0: const pw.FixedColumnWidth(26),
                1: const pw.FixedColumnWidth(64),
                2: const pw.FixedColumnWidth(72),
                3: const pw.FixedColumnWidth(44),
              },
        children: [
          if (noteCounts == null)
            row([tr('№'), tr('Очки'), 'X / Y, ${tr('мм')}'], head: true,
                fontSize: fontSize - 1)
          else
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: _panel2),
              children: [
                cell(tr('№'), head: true, fontSize: fontSize - 1),
                cell(tr('Очки'), head: true, fontSize: fontSize - 1),
                cell('X / Y, ${tr('мм')}', head: true, fontSize: fontSize - 1),
                cell(tr('Заметка'), head: true, fontSize: fontSize - 1),
              ],
            ),
          for (var k = 0; k < list.length; k++)
            rowW([
              cell('${ordStart + k + 1}', fontSize: fontSize),
              pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
                cell(f1(list[k].score),
                    fontSize: fontSize,
                    bold: highlightScores,
                    color: highlightScores ? _gold : null),
                pw.SizedBox(width: 2),
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 2.2),
                  child: directionArrow(list[k].xMm, list[k].yMm,
                      size: fontSize + 2.2),
                ),
              ]),
              cell('${f1(list[k].xMm)} / ${f1(list[k].yMm)}',
                  fontSize: fontSize),
              if (noteCounts != null)
                cell('${noteCounts[list[k].id] ?? 0}', fontSize: fontSize),
            ]),
        ],
      );

  // ---------------- сводка по сериям: таблица + строка «Итого» ----------------
  // «Итого» — только зачётные серии (пристрелка и лишние не включены).
  final totShots = counting;
  final totSum = st.sum;
  final totAvg = st.avg;
  // Единая сетка страницы: обе колонки и все панели имеют одинаковые поля.
  final pageContentWidth = PdfPageFormat.a4.width - 44;
  const leftColumnWidth = 246.0;
  const columnGap = 8.0;
  final rightColumnWidth = pageContentWidth - leftColumnWidth - columnGap;
  const leftContentWidth = leftColumnWidth - 18;
  final rightContentWidth = rightColumnWidth - 18;

  // Отзыв 01.01 п.4,5: текст сводки крупнее, строки выше — блок занимает
  // высоту до нижнего края мишени.
  pw.Widget summaryCell(String t,
          {bool bold = false, PdfColor? color, double? fontSize}) =>
      cell(t, fontSize: fontSize ?? 7, bold: bold, color: color, padY: 4);

  // Отзыв 01.01 п.5,8: колонки — Серия | Сумма (с центральными) | СТП
  // стрелкой | X/Y | Средний | Выстрелов | Заметка.
  pw.TableRow summaryRow(int i) {
    final ss = _stats(series[i]);
    final stp = stpOf(series[i]);
    return rowW([
      // Номер серии цветной, шрифт на 10% меньше остальных ячеек.
      summaryCell('${i + 1}', color: i.isEven ? _gold : _blue, fontSize: 6.3),
      // Сумма — через тире число центральных без десятых («106.2 — 10»).
      summaryCell('${f1(ss.sum)} — ${ss.central}', bold: true, color: _gold),
      // СТП — стрелкой направления смещения от центра.
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 4),
        child: directionArrow(stp[0], stp[1], size: 9),
      ),
      // Отзыв 42: координаты СТП числом, мм (колонка «X/Y»).
      summaryCell('${f1(stp[0])} / ${f1(stp[1])}'),
      summaryCell(f1(ss.avg)),
      summaryCell('${series[i].length}'),
      // Заметки к выстрелам серии или к самой серии.
      summaryCell('${seriesNoteCount(i + 1, series[i])}'),
    ]);
  }

  // Компактная сводка помещается под KPI в правой колонке, без horizontal overflow.
  final summaryTable = pw.Table(
    columnWidths: {
      0: const pw.FixedColumnWidth(22),
      1: const pw.FixedColumnWidth(56),
      2: const pw.FixedColumnWidth(18),
      3: const pw.FixedColumnWidth(48),
      4: const pw.FixedColumnWidth(34),
      5: const pw.FixedColumnWidth(30),
      6: pw.FixedColumnWidth(rightContentWidth - 208),
    },
    children: [
      row(
          [tr('Серия'), tr('Сумма'), tr('СТП'), 'X/Y', tr('Средний'), tr('Выстрелов'), tr('Заметка')],
          head: true,
          fontSize: 6.5),
      for (var i = 0; i < series.length; i++)
        if (series[i].isNotEmpty) summaryRow(i),
      // «Итого» — только зачётные серии (строки пристрелки/лишних убраны из сводки).
      rowW([
        summaryCell(tr('Итого'), bold: true),
        summaryCell('${f1(totSum)} — ${st.central}', bold: true, color: _gold),
        summaryCell('—'),
        summaryCell('—'),
        summaryCell(f1(totAvg), bold: true),
        summaryCell('${totShots.length}', bold: true),
        summaryCell(
            '${notes.where((n) => n.level == CommentLevel.shot || n.level == CommentLevel.series).length}',
            bold: true),
      ]),
    ],
  );

  // ---------------- страница 1: краткий отчёт ----------------
  /// Панель с фиксированной высотой: заголовок/подзаголовок — в SizedBox
  /// фиксированной высоты, высота контента задана явно. Нужна для
  /// совмещения нижних краёв панелей в одной строке: Row со stretch в
  /// MultiPage даёт бесконечную высоту (отзыв 01.01 п.4,7).
  ({pw.Widget panel, double height}) fixedPanel(
      String title, pw.Widget child, double childH,
      {String? subtitle}) {
    const titleH = 14.0, subtitleH = 9.0;
    final h = 8 + 18 + titleH + (subtitle != null ? 1 + subtitleH : 0) + 5 + childH;
    return (
      panel: pw.Container(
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
            pw.SizedBox(
              height: titleH,
              child: pw.Text(title,
                  style: pw.TextStyle(
                      fontSize: 10, fontWeight: pw.FontWeight.bold, color: _ink)),
            ),
            if (subtitle != null) ...[
              pw.SizedBox(height: 1),
              pw.SizedBox(
                height: subtitleH,
                child: pw.Text(subtitle,
                    style: const pw.TextStyle(fontSize: 6.5, color: _muted)),
              ),
            ],
            pw.SizedBox(height: 5),
            child,
          ],
        ),
      ),
      height: h,
    );
  }

  final stab = stability();
  final dev = deviations();
  final targetPanel = fixedPanel(
      tr('Мишень'),
      targetMap(counting, size: leftContentWidth),
      leftContentWidth,
      subtitle: '${tr('крест')} — ${tr('СТП')}');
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
            // Отзыв 42: максимум не показывать — только «632.2 очков».
            child: pw.Text(tr('очков'),
                style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ),
          pw.Spacer(),
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 4),
            child: pw.Text(
                '${counting.length} ${tr('выстрелов')} · ${st.central} ${tr('центральных')}',
                style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ),
        ],
      ),
    ),
    // Краткий отчёт: слева мишень и карта СТП, справа KPI, сводка и графики.
    // Обе колонки вместе занимают ровно pageContentWidth, как шапка и футер.
    // Отзыв 01.01 п.4,10: нижний край «Сводки по сериям» совпадает с нижним
    // краем блока «Мишень» — обе панели фиксированной высоты; KPI
    // «Центральных» убран — он дублирует строку «N выстрелов · M центральных».
    pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(width: leftColumnWidth, child: targetPanel.panel),
        pw.SizedBox(width: columnGap),
        pw.SizedBox(
          width: rightColumnWidth,
          height: targetPanel.height,
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 9),
                child: pw.Column(children: [
                  pw.Row(children: [
                    kpi(tr('Средний'), f1(st.avg), compact: true, valueSize: 11.5),
                    kpi(tr('Лучший'), f1(st.best), compact: true, valueSize: 11.5),
                  ]),
                  pw.SizedBox(height: 4),
                  pw.Row(children: [
                    kpi(tr('Худший'), f1(st.worst), compact: true, valueSize: 11.5),
                    kpi(tr('Поперечник'), '${f1(st.spread)} ${tr('мм')}', compact: true, valueSize: 11.5),
                  ]),
                ]),
              ),
              panel(tr('Сводка по сериям'), summaryTable),
            ],
          ),
        ),
      ],
    ),
    pw.SizedBox(height: 8),
    pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(
          width: leftColumnWidth,
          child: panel(
            tr('Карта СТП и траектория (X/Y, мм)'),
            trajectoryMap(leftContentWidth),
            subtitle: '1 — ${tr('первый')} · N — ${tr('последний')} · ${tr('крест')} — ${tr('СТП')}',
          ),
        ),
        pw.SizedBox(width: columnGap),
        pw.SizedBox(
          width: rightColumnWidth,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              panel(
                tr('График стабильности результата'),
                framedChart(
                  w: rightContentWidth,
                  h: 62,
                  plot: stab.chart,
                  yTicks: stab.yLeft,
                  yTicksRight: stab.yRight,
                  yTitle: tr('очки'),
                  yTitleRight: tr('мм'),
                  xTicks: [
                    (0.0, '1'),
                    (1.0, '${allShots.length}'),
                  ],
                  xTitle: tr('номер выстрела'),
                ),
                subtitle: '${tr('золото')} — ${tr('очки выстрела')} · ${tr('синий')} — ${tr('СТП серии, мм от центра')}',
              ),
              panel(
                tr('График отклонений выстрелов'),
                framedChart(
                  w: rightContentWidth,
                  h: 62,
                  plot: dev.chart,
                  yTicks: dev.yTicks,
                  yTitle: tr('мм'),
                  xTicks: [
                    (0.0, '2'),
                    (1.0, '${allShots.length}'),
                  ],
                  xTitle: tr('номер выстрела'),
                ),
                subtitle: tr('расстояние между последовательными выстрелами'),
              ),
            ],
          ),
        ),
      ],
    ),
  ];

  // ---------------- последняя страница: полный протокол ----------------
  final pLast = <pw.Widget>[
    pw.Text('${tr('Полный протокол')} · ${counting.length} ${tr('выстрелов')}',
        style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: _ink)),
    pw.SizedBox(height: 4),
    // Отзыв 42: больший шрифт и подсветка значений очков.
    protocolTable(allShots, 0, fontSize: 10.5, highlightScores: true),
  ];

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
    build: (ctx) => p1,
  ));

  if (detailed) {
    for (var i = 0; i < series.length; i++) {
      final s = sortedSeries[i];
      if (s.isEmpty) continue;
      final ss = _stats(s);
      final stp = stpOf(s);
      // Подпись роста/спада: последний выстрел vs первый, числом и процентом.
      String dynamicsCaption() {
        if (s.length < 2) return '';
        final d = s.last.score - s.first.score;
        if (d.abs() < 0.05) return tr('без изменений');
        final pct = s.first.score == 0 ? 0.0 : d / s.first.score * 100;
        final word = d > 0 ? tr('рост') : tr('спад');
        final sign = d > 0 ? '+' : '';
        return '$word $sign${f1(d)} ($sign${pct.toStringAsFixed(1)}%)';
      }

      final dyn = dynamics(s);

      // Отзыв 01.01 п.9: отметки к выстрелам этой серии —
      // № выстрела → очки → стрелка направления → текст заметки.
      final seriesNoteRows = <pw.Widget>[];
      for (var k = 0; k < s.length; k++) {
        final sh = s[k];
        for (final n in notes) {
          if (n.level == CommentLevel.shot && n.shotId == sh.id) {
            seriesNoteRows.add(
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 2),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    cell('${ordBase[i] + k + 1}', fontSize: 8),
                    pw.SizedBox(width: 6),
                    cell(f1(sh.score), fontSize: 8, bold: true, color: _gold),
                    pw.SizedBox(width: 6),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(vertical: 2.2),
                      child: directionArrow(sh.xMm, sh.yMm, size: 10),
                    ),
                    pw.SizedBox(width: 6),
                    pw.Expanded(child: cell(n.text, fontSize: 8)),
                  ],
                ),
              ),
            );
          }
        }
      }
      final seriesTargetPanel = fixedPanel(
          tr('Мишень серии'), targetMap(s, size: 240, seriesZoom: true), 240);
      doc.addPage(pw.MultiPage(
        pageTheme: pt(),
        footer: footer,
        build: (ctx) => [
          // Отзыв 36: только «Серия N» — без даты, имени и мелкого текста статистики.
          pw.Text(tr('Серия {n}', {'n': '${i + 1}'}),
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: _ink)),
          pw.SizedBox(height: 8),
          // Отзыв 01.01 п.7: протокол серии прижат к нижнему краю блока
          // мишени — панели фиксированной высоты, шрифт крупнее, колонки
          // уже, есть «Заметка».
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            seriesTargetPanel.panel,
            pw.SizedBox(width: 8),
            pw.SizedBox(
              height: seriesTargetPanel.height,
              child: pw.Expanded(
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Row(children: [
                        kpi(tr('Сумма'), f1(ss.sum), compact: true, valueSize: 10.5),
                        kpi(tr('Среднее'), f1(ss.avg), compact: true, valueSize: 10.5),
                        kpi(tr('Центральных'), '${ss.central}',
                            color: _gold, compact: true, valueSize: 10.5),
                      ]),
                      pw.SizedBox(height: 4),
                      pw.Row(children: [
                        kpi(tr('Поперечник'), '${f1(ss.spread)} ${tr('мм')}',
                            compact: true, valueSize: 10.5),
                        kpi(tr('СТП (мм)'), '${f1(stp[0])} / ${f1(stp[1])}',
                            compact: true, valueSize: 9),
                      ]),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(tr('Протокол серии'),
                          style: pw.TextStyle(
                              fontSize: 10, fontWeight: pw.FontWeight.bold, color: _ink)),
                      pw.SizedBox(height: 4),
                      protocolTable(s, ordBase[i],
                          fontSize: 9.5, noteCounts: shotNoteCount),
                      // Отступ под маржу панели мишени — нижние края совпадают.
                      pw.SizedBox(height: 8),
                    ],
                  ),
                ],
              ),
            ),
            ),
          ]),
          pw.SizedBox(height: 8),
          pw.SizedBox(
            width: pageContentWidth,
            child: panel(
              tr('Динамика серии'),
              // График занимает всю ширину контента, как шапка и футер.
              framedChart(
                w: pageContentWidth - 18,
                h: 84,
                plot: dyn.chart,
                yTicks: dyn.yTicks,
                yTitle: tr('очки'),
                xTicks: [
                  (0.0, '1'),
                  (1.0, '${s.length}'),
                ],
                xTitle: tr('номер выстрела'),
              ),
              subtitle: dynamicsCaption(),
            ),
          ),
          if (seriesNoteRows.isNotEmpty)
            panel(
              tr('Отметки к выстрелам'),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: seriesNoteRows,
              ),
            ),
        ],
      ));
    }
  }

  // Полный протокол — всегда последняя страница.
  doc.addPage(pw.MultiPage(
    pageTheme: pt(),
    footer: footer,
    build: (ctx) => pLast,
  ));
  return doc.save();
}
