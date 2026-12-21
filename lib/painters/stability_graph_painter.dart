import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/shot.dart';
import '../models/target_face.dart';

/// Стабильность стрельбы по выстрелам (отзыв 13).
///
/// Оценка — не стабильность: 10.5 с разных сторон даёт «ровную» линию при
/// реальном разлёте. Здесь метрика — расстояние выстрела от **локального СТП**
/// (среднее по окну соседних выстрелов), нормированное на калибр. Так убирается
/// постоянный снос СТП (ошибка прицеливания) и остаётся именно кучность.
///
/// Формула (ревью Синего): `d_i = |p_i − μ_i|`, `u_i = d_i / (2·caliberRadiusMm)`
/// — в «калибрах». Порог 0.8 — ровно, 1.2 — разлёт.
class StabilityPoint {
  final int index;
  final double calibers;
  const StabilityPoint(this.index, this.calibers);
}

/// Расчёт по выстрелам одной тренировки. Окно не пересекает границу серии:
/// между сериями стрелок меняет положение, и усреднять через границу нельзя.
List<StabilityPoint> stabilitySeries(
  List<Shot> shots,
  TargetFace face, {
  int window = 5,
}) {
  final out = <StabilityPoint>[];
  final bySeries = <int, List<Shot>>{};
  // Отзыв 30 №13: график стабильности должен реагировать на галочки
  // «С пристрелкой» / «С лишними» — как «Динамика выстрелов». Поэтому
  // состав выстрелов задаёт вызывающий (он уже отфильтрован галочками), а
  // мы не выбрасываем пристрелку сами.
  for (final s in shots) {
    (bySeries[s.seriesNo] ??= []).add(s);
  }
  var index = 0;
  for (final key in bySeries.keys.toList()..sort()) {
    final list = bySeries[key]!;
    final pts = [for (final s in list) Offset(s.xMm, s.yMm)];
    for (var i = 0; i < pts.length; i++) {
      final a = math.max(0, i - window ~/ 2);
      final b = math.min(pts.length, a + window);
      var cx = 0.0, cy = 0.0;
      for (var j = a; j < b; j++) {
        cx += pts[j].dx;
        cy += pts[j].dy;
      }
      final n = b - a;
      if (n < 2) {
        // Один выстрел в окне — усреднять нечего, точку не рисуем.
        index++;
        continue;
      }
      final d = (pts[i] - Offset(cx / n, cy / n)).distance;
      final caliber = math.max(0.1, 2 * face.caliberRadiusMm);
      out.add(StabilityPoint(index, d / caliber));
      index++;
    }
  }
  return out;
}

/// График: по X — номер зачётного выстрела, по Y — отклонение в калибрах.
class StabilityGraphPainter extends CustomPainter {
  StabilityGraphPainter({
    required this.points,
    required this.lineColor,
    required this.axisColor,
    this.maxY = 2.0,
    this.thresholds = const [0.8, 1.2],
  });

  final List<StabilityPoint> points;
  final Color lineColor;
  final Color axisColor;
  final double maxY;
  final List<double> thresholds;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 34.0, top = 8.0, right = 10.0, bottom = 22.0;
    final pr = size.width - right;
    final pb = size.height - bottom;
    final pw = (pr - left).clamp(1.0, double.infinity);
    final ph = (pb - top).clamp(1.0, double.infinity);
    final grid = Paint()..color = axisColor.withValues(alpha: 0.25);
    final axis = Paint()
      ..color = axisColor
      ..strokeWidth = 1.2;

    for (var k = 0; k <= 4; k++) {
      final y = pb - ph * k / 4;
      canvas.drawLine(Offset(left, y), Offset(pr, y), grid);
      // Шкала Y: сверху — ровно (1.0), снизу — разлёт (0).
      _text(canvas, (1 - k / 4).toStringAsFixed(2),
          Offset(left - 6, y), alignRight: true);
    }
    for (final th in thresholds) {
      // Порог разлёта — линия на своём уровне «ровности».
      final y = pb - ph * (1 - (th / maxY).clamp(0.0, 1.0));
      final dash = Paint()
        ..color = lineColor.withValues(alpha: 0.5)
        ..strokeWidth = 1;
      var x = left;
      while (x < pr) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 6, pr), y), dash);
        x += 10;
      }
    }
    canvas.drawLine(Offset(left, pb), Offset(pr, pb), axis);
    canvas.drawLine(Offset(left, top), Offset(left, pb), axis);
    if (points.length < 2) return;

    final lastIndex = math.max(points.last.index, 1);
    // Отзыв 18: график должен падать при плохой стрельбе — выше значит
    // лучше. Считаем «ровность»: 1 без отклонения, 0 на пределе шкалы.
    Offset at(StabilityPoint p) => Offset(
          left + pw * (p.index / lastIndex),
          pb - ph * (1 - (p.calibers / maxY).clamp(0.0, 1.0)),
        );
    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (var i = 1; i < points.length; i++) {
      final p = at(points[i]);
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = lineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
    for (final p in points) {
      canvas.drawCircle(at(p), 2.5, Paint()..color = lineColor);
    }
    // Подпись X: номера первого и последнего выстрела.
    _text(canvas, '1', Offset(left, pb + 6));
    _text(canvas, '${lastIndex + 1}',
        Offset(pr, pb + 6), alignRight: true);
  }

  void _text(Canvas canvas, String text, Offset pos,
      {bool alignRight = false}) {
    final tp = TextPainter(
      text: TextSpan(
          text: text,
          style: TextStyle(color: axisColor, fontSize: 10)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pos - Offset(alignRight ? tp.width : 0, tp.height / 2));
  }

  @override
  bool shouldRepaint(StabilityGraphPainter old) =>
      old.points != points ||
      old.lineColor != lineColor ||
      old.maxY != maxY;
}

/// Подобрать шкалу под разброс: отзыв 15 — «график лежит на полу». Берём
/// максимум по точкам, добавляем воздух и не опускаемся ниже 0.6 калибра,
/// чтобы кучная стрельба не рисовалась пустым полем.
double stabilityMaxY(List<StabilityPoint> points, {double min = 0.6}) {
  if (points.isEmpty) return min;
  var top = 0.0;
  for (final p in points) {
    if (p.calibers > top) top = p.calibers;
  }
  final padded = top * 1.25;
  // Человеческие шаги шкалы: 0.6, 1, 1.5, 2, 3, 4, 6, 8…
  for (final step in const [0.6, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0, 12.0]) {
    if (padded <= step) return step;
  }
  return padded;
}