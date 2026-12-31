import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../i18n/i18n.dart';

/// Единый график с тремя режимами, переключаемыми тапом (отчёт по тренировке
/// и панель статистики): 0 — стабильность результата (очки выстрелов по
/// порядку + СТП серий), 1 — отклонения между последовательными выстрелами,
/// 2 — корреляция (scatter + тренд + r).
class MultiModeChartPainter extends CustomPainter {
  MultiModeChartPainter({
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
    // Отзыв 31.12: на мишени максимум 10.9 — шкала не должна показывать 11.0.
    hi = math.min(10.9, (hi / step).ceil() * step);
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
  bool shouldRepaint(covariant MultiModeChartPainter old) =>
      old.mode != mode ||
      old.counting != counting ||
      old.seriesMm != seriesMm ||
      old.seriesCenter != seriesCenter ||
      old.scoreColor != scoreColor ||
      old.stpColor != stpColor ||
      old.axisColor != axisColor;
}
