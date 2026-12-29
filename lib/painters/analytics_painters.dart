import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../logic/shot_analytics.dart';
import '../models/shot.dart';
import '../models/target_face.dart';
import '../i18n/i18n.dart';

/// Три графика разбора стрельбы. Все — свои `CustomPainter` без внешних
/// библиотек (раздел 5 ТЗ), в одном файле, потому что они всегда
/// используются вместе, одним блоком (`AnalyticsPanel`).
///
/// Общее правило по цветам: painter'ы НЕ лезут в `Theme.of(context)`
/// сами — цвета передаются параметрами. Так их можно рисовать и в
/// светлой, и в тёмной теме, и в тестах, не поднимая дерево виджетов.

/// Гистограмма "сколько выстрелов в каком габарите".
///
/// Горизонтальные полосы, а не вертикальные: подписи габаритов (10, 9,
/// 8...) и количество читаются в строку, а при вертикальных столбцах на
/// узком экране подписи пришлось бы поворачивать.
class RingDistributionPainter extends CustomPainter {
  /// Строки гистограммы сверху вниз: подпись и количество.
  ///
  /// Раньше painter принимал `Map<int,int>` и сам знал, что подпись —
  /// это габарит. Теперь строки готовит панель: та же гистограмма
  /// рисует и габариты (10, 9, 8…), и разбивку десятки по десятым
  /// (10.9, 10.8…), когда все выстрелы легли в десятку.
  final List<({String label, int count})> rows;
  final Color barColor;
  final Color axisColor;

  /// Ширина колонки подписей. «10.9» шире, чем «10», и на общей ширине
  /// столбики бы разъезжались.
  final double labelWidth;

  RingDistributionPainter({
    required this.rows,
    required this.barColor,
    required this.axisColor,
    this.labelWidth = 22,
  });

  static const double _countWidth = 30;
  static const double _rowGap = 4;

  @override
  void paint(Canvas canvas, Size size) {
    if (rows.isEmpty) return;

    final maxCount = rows.fold<int>(0, (a, r) => a > r.count ? a : r.count);
    final rowHeight = (size.height - _rowGap * (rows.length - 1)) / rows.length;
    if (rowHeight <= 0) return;

    final barLeft = labelWidth + 6;
    final barMaxWidth = size.width - barLeft - _countWidth;
    if (barMaxWidth <= 0) return;

    final trackPaint = Paint()..color = axisColor.withValues(alpha: 0.12);
    final barPaint = Paint()..color = barColor;

    for (var i = 0; i < rows.length; i++) {
      final count = rows[i].count;
      final top = i * (rowHeight + _rowGap);
      final barHeight = math.min(rowHeight, 14.0);
      final barTop = top + (rowHeight - barHeight) / 2;

      _drawText(canvas, rows[i].label, Offset(labelWidth, top + rowHeight / 2), axisColor, 11,
          align: TextAlign.right, bold: true);

      final trackRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(barLeft, barTop, barMaxWidth, barHeight),
        const Radius.circular(4),
      );
      canvas.drawRRect(trackRect, trackPaint);

      if (count > 0 && maxCount > 0) {
        // Минимальная видимая ширина: одна единица из большого набора
        // иначе вырождается в невидимую полоску нулевой ширины.
        final w = math.max(barMaxWidth * count / maxCount, 3.0);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(barLeft, barTop, w, barHeight),
            const Radius.circular(4),
          ),
          barPaint,
        );
      }

      _drawText(canvas, '$count', Offset(size.width, top + rowHeight / 2), axisColor, 11,
          align: TextAlign.right);
    }
  }

  @override
  bool shouldRepaint(covariant RingDistributionPainter old) {
    if (old.barColor != barColor ||
        old.axisColor != axisColor ||
        old.labelWidth != labelWidth ||
        old.rows.length != rows.length) {
      return true;
    }
    for (var i = 0; i < rows.length; i++) {
      if (old.rows[i].label != rows[i].label || old.rows[i].count != rows[i].count) return true;
    }
    return false;
  }
}

/// Карта попаданий: пробоины, СТП и круг кучности.
///
/// Масштаб подбирается по самой дальней пробоине, а не по бланку мишени:
/// на срезе одной хорошей серии все выстрелы лежат в пределах десятки, и
/// на полном бланке группа выродилась бы в точку. Кольца мишени
/// рисуются те, что попадают в выбранный масштаб.
class GroupScatterPainter extends CustomPainter {
  final List<Shot> shots;
  final TargetFace face;
  final Offset meanPointMm;

  /// Радиус СТП (Mean Radius) — среднее расстояние пробоин до центра
  /// группы. Строгая метрика кучности, в отличие от «среднего разброса».
  final double meanRadiusMm;

  /// Окружность максимального рассеивания: центр и радиус в мм.
  /// `null` — выстрелов слишком мало или слишком много для расчёта.
  final Offset? spreadCenterMm;
  final double? spreadRadiusMm;

  /// Радиусы вокруг СТП, внутрь которых попадает половина и девять
  /// десятых выстрелов. `null` — выборка мала.
  final double? cep50Mm;
  final double? cep90Mm;

  /// Рисовать ли номер выстрела внутри пробоины. На срезе в тысячу
  /// выстрелов цифры сливаются в кашу, поэтому решает вызывающий.
  final bool showNumbers;

  final Color shotColor;
  final Color meanColor;
  final Color ringColor;

  GroupScatterPainter({
    required this.shots,
    required this.face,
    required this.meanPointMm,
    required this.meanRadiusMm,
    required this.shotColor,
    required this.meanColor,
    required this.ringColor,
    this.spreadCenterMm,
    this.spreadRadiusMm,
    this.cep50Mm,
    this.cep90Mm,
    this.showNumbers = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxPx = math.min(size.width, size.height) / 2 - 6;
    if (maxPx <= 0 || shots.isEmpty) return;

    // Радиус охвата: самая дальняя пробоина плюс её собственный радиус,
    // минимум — чтобы не делить на ноль и не растягивать одну пробоину
    // на весь холст.
    var spanMm = face.caliberRadiusMm * 3;
    for (final s in shots) {
      final r = s.radiusMm + face.caliberRadiusMm;
      if (r > spanMm) spanMm = r;
    }
    // Окружность рассеивания строится вокруг центра ГРУППЫ, а не центра
    // мишени, и при сильно смещённой группе вылезала бы за холст.
    final sc = spreadCenterMm;
    final sr = spreadRadiusMm;
    if (sc != null && sr != null) {
      final reach = sc.distance + sr;
      if (reach > spanMm) spanMm = reach;
    }
    final mmToPx = maxPx / spanMm;

    final ringPaint = Paint()
      ..color = ringColor.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final rMm in face.ringRadiiMm) {
      if (rMm > spanMm) break;
      canvas.drawCircle(center, rMm * mmToPx, ringPaint);
    }

    // Перекрестие центра мишени. Отзыв 25.11 (ae4fcda4): на светлой бумаге
    // крестик с alpha 0.5 и толщиной 1 терялся между кольцами и пробоинами.
    // Теперь он контрастный («негативный» к бумаге — как просил владелец):
    // под тёмной линией идёт светлый подслой, она почти непрозрачная и
    // толще кольца, а в центре — точка.
    final crossColor = ringColor.computeLuminance() < 0.5
        ? Colors.black.withValues(alpha: 0.85)
        : Colors.white.withValues(alpha: 0.9);
    final haloColor = ringColor.computeLuminance() < 0.5
        ? Colors.white.withValues(alpha: 0.75)
        : Colors.black.withValues(alpha: 0.55);
    final armPx = maxPx * 0.9;
    void crossLine(Paint paint, double half) {
      canvas.drawLine(Offset(center.dx - half, center.dy), Offset(center.dx + half, center.dy), paint);
      canvas.drawLine(Offset(center.dx, center.dy - half), Offset(center.dx, center.dy + half), paint);
    }

    crossLine(Paint()
      ..color = haloColor
      ..strokeWidth = 3, armPx);
    crossLine(Paint()
      ..color = crossColor
      ..strokeWidth = 1.4, armPx);
    canvas.drawCircle(center, 1.8, Paint()..color = crossColor);

    final meanPos = center + Offset(meanPointMm.dx, -meanPointMm.dy) * mmToPx;

    // Окружность максимального рассеивания — самая внешняя, поэтому
    // рисуется первой и пунктиром: это габарит группы, а не метрика
    // кучности, и спорить с кругами CEP за внимание ей незачем.
    if (sc != null && sr != null && sr > 0) {
      _dashedCircle(
        canvas,
        center + Offset(sc.dx, -sc.dy) * mmToPx,
        sr * mmToPx,
        Paint()
          ..color = ringColor.withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // Круги CEP: внутри 90% и 50% выстрелов. Заливка слабая, нарастающая
    // к центру — так «ядро» группы видно сразу, без чтения цифр.
    void cep(double? r, double alpha) {
      if (r == null || r <= 0) return;
      canvas.drawCircle(
        meanPos,
        r * mmToPx,
        Paint()..color = meanColor.withValues(alpha: alpha),
      );
    }

    cep(cep90Mm, 0.08);
    cep(cep50Mm, 0.12);

    if (cep50Mm != null && cep50Mm! > 0) {
      canvas.drawCircle(
        meanPos,
        cep50Mm! * mmToPx,
        Paint()
          ..color = meanColor.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    // Круг радиуса СТП — основная метрика кучности, сплошной линией.
    if (meanRadiusMm > 0) {
      canvas.drawCircle(
        meanPos,
        meanRadiusMm * mmToPx,
        Paint()
          ..color = meanColor.withValues(alpha: 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    final shotRadiusPx = math.max(face.caliberRadiusMm * mmToPx, 1.5);
    final shotPaint = Paint()..color = shotColor.withValues(alpha: 0.65);
    final numbers = showNumbers && shotRadiusPx >= 6;
    for (final s in shots) {
      // Экранная Y инвертирована относительно мм-координат — та же
      // конвенция, что и в TargetPainter.
      final pos = center + Offset(s.xMm, -s.yMm) * mmToPx;
      canvas.drawCircle(pos, shotRadiusPx, shotPaint);
      if (numbers) {
        _drawText(
          canvas,
          '${s.shotNumber}',
          pos,
          ringColor,
          math.min(shotRadiusPx * 0.95, 11),
          align: TextAlign.center,
          centerY: true,
          bold: true,
        );
      }
    }

    // Линия от центра мишени к СТП — куда именно ушла группа. Без неё
    // «смещение 0.1 мм» ничего не говорит: неясно, в какую сторону.
    if (meanPointMm.distance > 1e-6) {
      canvas.drawLine(
        center,
        meanPos,
        Paint()
          ..color = meanColor.withValues(alpha: 0.55)
          ..strokeWidth = 1.2,
      );
    }

    // Сама СТП — крестом, а не точкой: точка терялась бы среди пробоин.
    final meanPaint = Paint()
      ..color = meanColor
      ..strokeWidth = 2;
    const arm = 7.0;
    canvas.drawLine(meanPos - const Offset(arm, 0), meanPos + const Offset(arm, 0), meanPaint);
    canvas.drawLine(meanPos - const Offset(0, arm), meanPos + const Offset(0, arm), meanPaint);
  }

  /// Пунктирная окружность. В Flutter из коробки пунктира нет, поэтому
  /// рисуем дугами: длина штриха задана в пикселях, чтобы на большом и
  /// маленьком круге пунктир выглядел одинаково.
  static void _dashedCircle(Canvas canvas, Offset c, double r, Paint paint) {
    if (r <= 0) return;
    const dashPx = 6.0;
    const gapPx = 4.0;
    final circumference = 2 * math.pi * r;
    final steps = math.max((circumference / (dashPx + gapPx)).floor(), 8);
    final sweep = 2 * math.pi / steps;
    final rect = Rect.fromCircle(center: c, radius: r);
    for (var i = 0; i < steps; i++) {
      canvas.drawArc(rect, i * sweep, sweep * 0.6, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant GroupScatterPainter old) {
    return old.shots != shots ||
        old.face != face ||
        old.meanPointMm != meanPointMm ||
        old.meanRadiusMm != meanRadiusMm ||
        old.spreadCenterMm != spreadCenterMm ||
        old.spreadRadiusMm != spreadRadiusMm ||
        old.cep50Mm != cep50Mm ||
        old.cep90Mm != cep90Mm ||
        old.showNumbers != showNumbers ||
        old.shotColor != shotColor ||
        old.meanColor != meanColor ||
        old.ringColor != ringColor;
  }
}

/// Столбики результатов по сериям: сумма или средний выстрел.
class SeriesBarsPainter extends CustomPainter {
  final List<SeriesStat> series;
  final double maxY;
  final Color barColor;
  final Color axisColor;

  /// Явная нижняя граница шкалы.
  final double? minY;

  /// Минимальный выстрел: для среднего результата ось начинается немного
  /// ниже него, а не от нуля.
  final double? minShot;

  /// Сумма серии вместо среднего выстрела.
  final bool useTotal;

  /// Подсвеченная серия; остальные столбики слегка приглушаются.
  final int? selectedSeries;

  SeriesBarsPainter({
    required this.series,
    required this.barColor,
    required this.axisColor,
    this.maxY = 10.9,
    this.minY,
    this.minShot,
    this.useTotal = false,
    this.selectedSeries,
  });

  static const double _leftMargin = 30;
  static const double _rightMargin = 8;
  static const double _topMargin = 24;
  static const double _bottomMargin = 20;

  double valueOf(SeriesStat s) => useTotal ? s.total : s.average;

  double get _effectiveMinY {
    final explicit = minY;
    if (explicit != null) return explicit;
    if (!useTotal && minShot != null) return math.max(0, minShot! - 0.5);
    return axisMin(series.map(valueOf), step: maxY > 30 ? 10 : 1);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (series.isEmpty) {
      _drawText(canvas, tr('Нет серий'), Offset(size.width / 2, size.height / 2),
          axisColor, 12, align: TextAlign.center, centerY: true);
      return;
    }
    final plotLeft = _leftMargin;
    final plotRight = size.width - _rightMargin;
    final plotTop = _topMargin;
    final plotBottom = size.height - _bottomMargin;
    final plotWidth = plotRight - plotLeft;
    final plotHeight = plotBottom - plotTop;
    final lo = _effectiveMinY;
    final hi = math.max(maxY, lo + 0.1);
    final span = hi - lo;
    if (plotWidth <= 0 || plotHeight <= 0 || span <= 0) return;

    final gridPaint = Paint()
      ..color = axisColor.withValues(alpha: 0.25)
      ..strokeWidth = 1;
    final axisPaint = Paint()
      ..color = axisColor
      ..strokeWidth = 1.2;
    for (var i = 0; i <= 4; i++) {
      final v = lo + span * i / 4;
      final py = plotBottom - plotHeight * i / 4;
      canvas.drawLine(Offset(plotLeft, py), Offset(plotRight, py), gridPaint);
      _drawText(canvas, v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1),
          Offset(plotLeft - 5, py), axisColor, 9,
          align: TextAlign.right, centerY: true);
    }
    canvas.drawLine(Offset(plotLeft, plotTop), Offset(plotLeft, plotBottom), axisPaint);
    canvas.drawLine(Offset(plotLeft, plotBottom), Offset(plotRight, plotBottom), axisPaint);

    final slot = plotWidth / series.length;
    final barWidth = math.min(slot * 0.6, 34.0);
    for (var i = 0; i < series.length; i++) {
      final s = series[i];
      final cx = plotLeft + slot * (i + 0.5);
      final value = valueOf(s);
      final h = ((value - lo) / span).clamp(0.0, 1.0) * plotHeight;
      final color = selectedSeries == null || selectedSeries == s.seriesNo
          ? barColor
          : barColor.withValues(alpha: 0.35);
      if (h > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(cx - barWidth / 2, plotBottom - h, barWidth, h),
            topLeft: const Radius.circular(3),
            topRight: const Radius.circular(3),
          ),
          Paint()..color = color,
        );
      }
      // Значение над столбцом, чтобы не искать его на оси Y.
      _drawText(canvas, value.toStringAsFixed(1), Offset(cx, plotBottom - h - 5),
          axisColor, 10, align: TextAlign.center, centerY: true);
      _drawText(canvas, '${s.seriesNo}', Offset(cx, plotBottom + 4), axisColor, 10,
          align: TextAlign.center);
    }
  }

  @override
  bool shouldRepaint(covariant SeriesBarsPainter old) {
    if (old.maxY != maxY ||
        old.minY != minY ||
        old.minShot != minShot ||
        old.useTotal != useTotal ||
        old.selectedSeries != selectedSeries ||
        old.barColor != barColor ||
        old.axisColor != axisColor ||
        old.series.length != series.length) {
      return true;
    }
    for (var i = 0; i < series.length; i++) {
      final a = old.series[i];
      final b = series[i];
      if (a.seriesNo != b.seriesNo || a.count != b.count || a.total != b.total) return true;
    }
    return false;
  }
}

/// График результатов по сериям: каждая серия — своя ломаная,
/// X — номер выстрела внутри серии, Y — результат.
///
/// Отзыв 30 №10: вместо списка кнопок «серия · сумма» нужен график,
/// где видна прогрессия — старые серии тусклее, последняя ярче, плюс
/// средняя линия цвета кнопок.
///
/// Отзыв 33 (зум под серию): когда в `series` ровно один элемент и заданы
/// свои `minY`/`maxY`, painter рисует ТОЛЬКО эту серию в её масштабе —
/// со точками; средняя линия в этом режиме не рисуется (она совпала бы
/// с самой серией).
///
/// Средняя линия сплошная (а не пунктир): в этой версии Flutter нет
/// `PathMetric.getSegment` для пунктира, а цвет `cs.primary` и так
/// контрастирует с янтарными (`accent`) сериями.
class SeriesGraphPainter extends CustomPainter {
  /// Серии в порядке возрастания номера: каждая — результаты выстрелов
  /// по порядку (индекс 0 = первый выстрел серии).
  final List<List<double>> series;

  /// Цвет ломаных серий. Старые рисуются с пониженной альфой, последняя —
  /// полной.
  final Color lineColor;

  /// Цвет средней линии (цвет кнопок темы).
  final Color meanColor;

  final Color axisColor;

  /// Верх шкалы Y — максимум одного выстрела (или верх зумированной
  /// шкалы, когда заданы `minY`/`maxY`).
  final double maxY;

  /// Низ шкалы Y. `null` — посчитать по данным (`axisMin`).
  final double? minY;

  SeriesGraphPainter({
    required this.series,
    required this.lineColor,
    required this.meanColor,
    required this.axisColor,
    this.maxY = 10.9,
    this.minY,
  });

  static const double _leftMargin = 30;
  static const double _bottomMargin = 20;
  static const double _topMargin = 8;
  static const double _rightMargin = 10;

  double get _effectiveMinY {
    final m = minY;
    if (m != null) return m;
    var worst = maxY;
    for (final s in series) {
      for (final v in s) {
        if (v < worst) worst = v;
      }
    }
    return axisMin(series.expand((s) => s), step: 1);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (series.isEmpty) return;

    const plotLeft = _leftMargin;
    const plotTop = _topMargin;
    final plotRight = size.width - _rightMargin;
    final plotBottom = size.height - _bottomMargin;
    final plotWidth = (plotRight - plotLeft).clamp(1.0, double.infinity);
    final plotHeight = (plotBottom - plotTop).clamp(1.0, double.infinity);

    final lo = _effectiveMinY;
    final span = (maxY - lo).abs() < 1e-9 ? 1.0 : maxY - lo;

    // Максимальная длина серии — по ней масштабируем ось X.
    var maxLen = 0;
    for (final s in series) {
      if (s.length > maxLen) maxLen = s.length;
    }
    if (maxLen == 0) return;

    // Сетка по Y с подписями.
    final gridPaint = Paint()
      ..color = axisColor.withValues(alpha: 0.25)
      ..strokeWidth = 1;
    final axisPaint = Paint()
      ..color = axisColor
      ..strokeWidth = 1.2;

    // Сетка по Y с подписями. В обзоре всех серий — как раньше
    // (8/9/10); в зуме под одну серию шкала своя (`minY` задан), и шаг
    // подбирается по размаху, иначе подписей было бы одна-две.
    final yTicks = minY == null
        ? [for (final v in const [8.0, 9.0, 10.0]) if (v >= lo && v <= maxY) v]
        : _yTicks(lo, maxY);
    for (final v in yTicks) {
      final py = plotBottom - ((v - lo) / span) * plotHeight;
      canvas.drawLine(Offset(plotLeft, py), Offset(plotRight, py), gridPaint);
      _drawText(
          canvas,
          v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1),
          Offset(plotLeft - 5, py),
          axisColor,
          10,
          align: TextAlign.right,
          centerY: true);
    }

    // Оси.
    canvas.drawLine(Offset(plotLeft, plotBottom), Offset(plotRight, plotBottom), axisPaint);
    canvas.drawLine(const Offset(plotLeft, plotTop), Offset(plotLeft, plotBottom), axisPaint);

    // Подписи X: 1..maxLen, но не больше ~8 подписей чтобы не слипались.
    final labelStep = maxLen <= 10 ? 1 : (maxLen / 8).ceil();
    for (var i = 1; i <= maxLen; i++) {
      if (i % labelStep != 0 && i != maxLen && i != 1) continue;
      final x = maxLen <= 1
          ? plotLeft + plotWidth / 2
          : plotLeft + (i - 1) / (maxLen - 1) * plotWidth;
      canvas.drawLine(Offset(x, plotBottom), Offset(x, plotBottom + 3), axisPaint);
      _drawText(canvas, '$i', Offset(x, plotBottom + 4), axisColor, 10,
          align: TextAlign.center);
    }

    double xAt(int shotIndex) => maxLen <= 1
        ? plotLeft + plotWidth / 2
        : plotLeft + shotIndex / (maxLen - 1) * plotWidth;

    double yAt(double score) =>
        plotBottom - (((score - lo) / span).clamp(0.0, 1.0)) * plotHeight;

    // Ломаные серий: от старых (тусклых) к новой (яркой).
    final n = series.length;
    for (var si = 0; si < n; si++) {
      final s = series[si];
      if (s.length < 2) {
        // Одна точка — просто кружок.
        if (s.length == 1) {
          final t = n <= 1 ? 1.0 : (si + 1) / n;
          canvas.drawCircle(
            Offset(xAt(0), yAt(s[0])),
            3,
            Paint()..color = lineColor.withValues(alpha: 0.25 + 0.75 * t),
          );
        }
        continue;
      }
      // Альфа: самая старая ~0.2, последняя 1.0.
      final t = n <= 1 ? 1.0 : (si + 1) / n;
      final alpha = 0.2 + 0.8 * t;
      final isLast = si == n - 1;
      final paint = Paint()
        ..color = lineColor.withValues(alpha: alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isLast ? 2.4 : 1.6;
      final path = Path();
      for (var i = 0; i < s.length; i++) {
        final p = Offset(xAt(i), yAt(s[i]));
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, paint);
      // Точки на последней серии — чтобы было видно отдельные выстрелы.
      if (isLast) {
        final dotPaint = Paint()..color = lineColor;
        for (var i = 0; i < s.length; i++) {
          canvas.drawCircle(Offset(xAt(i), yAt(s[i])), 2.2, dotPaint);
        }
      }
    }

    // Средняя линия (только в обзоре всех серий — в зуме под одну серию
    // она совпала бы с самой серией): для каждой позиции — среднее по
    // всем сериям, у которых есть выстрел на этой позиции. Сплошная
    // линия цвета кнопок — контрастирует с янтарными сериями.
    if (n > 1) {
      final meanPaint = Paint()
        ..color = meanColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      final meanPath = Path();
      var meanStarted = false;
      for (var i = 0; i < maxLen; i++) {
        var sum = 0.0;
        var cnt = 0;
        for (final s in series) {
          if (i < s.length) {
            sum += s[i];
            cnt++;
          }
        }
        if (cnt == 0) continue;
        final p = Offset(xAt(i), yAt(sum / cnt));
        if (!meanStarted) {
          meanPath.moveTo(p.dx, p.dy);
          meanStarted = true;
        } else {
          meanPath.lineTo(p.dx, p.dy);
        }
      }
      if (meanStarted) {
        canvas.drawPath(meanPath, meanPaint);
      }
    }
  }

  /// Подписи сетки Y для зумированной шкалы: шаг из «хороших» значений,
  /// чтобы на шкале было 3–5 подписей.
  static List<double> _yTicks(double lo, double hi) {
    const steps = [0.2, 0.5, 1.0, 2.0, 5.0];
    final span = hi - lo;
    var step = steps.last;
    for (final s in steps) {
      if (span / s <= 5) {
        step = s;
        break;
      }
    }
    final first = (lo / step).ceil() * step;
    final count = ((hi - first) / step).floor();
    return [for (var i = 0; i <= count; i++) first + i * step];
  }

  @override
  bool shouldRepaint(covariant SeriesGraphPainter old) {
    if (old.lineColor != lineColor ||
        old.meanColor != meanColor ||
        old.axisColor != axisColor ||
        old.maxY != maxY ||
        old.minY != minY ||
        old.series.length != series.length) {
      return true;
    }
    for (var i = 0; i < series.length; i++) {
      final a = old.series[i];
      final b = series[i];
      if (a.length != b.length) return true;
      for (var j = 0; j < a.length; j++) {
        if (a[j] != b[j]) return true;
      }
    }
    return false;
  }
}

/// Общий помощник отрисовки подписи. `centerY` — выровнять по
/// вертикальному центру переданной точки (иначе текст рисуется вниз от
/// неё).
void _drawText(
  Canvas canvas,
  String text,
  Offset pos,
  Color color,
  double fontSize, {
  TextAlign align = TextAlign.left,
  bool centerY = false,
  bool bold = false,
}) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: align,
  )..layout();
  final dx = switch (align) {
    TextAlign.right => pos.dx - tp.width,
    TextAlign.center => pos.dx - tp.width / 2,
    _ => pos.dx,
  };
  final dy = centerY || align == TextAlign.right ? pos.dy - tp.height / 2 : pos.dy;
  tp.paint(canvas, Offset(dx, dy));
}
