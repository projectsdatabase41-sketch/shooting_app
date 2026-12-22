import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../models/nutrition_meal.dart';
import '../theme/app_theme.dart';

/// Графики питания за неделю (отзыв 15): калории и БЖУ против нормы, плюс
/// следование плану тренировок. Числа — за последние 7 дней, норма показана
/// пунктиром; это ориентир, а не медицинская рекомендация.
class NutritionTrendCard extends StatelessWidget {
  const NutritionTrendCard({
    super.key,
    required this.meals,
    this.normKcal = 2300,
    this.normProtein = 120,
    this.normFat = 75,
    this.normCarbs = 280,
    this.planDone = 0,
    this.planTotal = 0,
  });

  final List<NutritionMeal> meals;
  final double normKcal;
  final double normProtein;
  final double normFat;
  final double normCarbs;

  /// Сколько пунктов плана выполнено и сколько было запланировано за неделю.
  final int planDone;
  final int planTotal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final now = DateTime.now();
    final days = <DateTime>[
      for (var i = 6; i >= 0; i--)
        DateTime(now.year, now.month, now.day - i),
    ];
    double kcal(DateTime d) => meals
        .where((m) =>
            m.occurredAt.year == d.year &&
            m.occurredAt.month == d.month &&
            m.occurredAt.day == d.day)
        .fold(0.0, (a, m) => a + m.kcal);
    double macro(DateTime d, double Function(NutritionMeal) f) => meals
        .where((m) =>
            m.occurredAt.year == d.year &&
            m.occurredAt.month == d.month &&
            m.occurredAt.day == d.day)
        .fold(0.0, (a, m) => a + f(m));

    final kcalValues = [for (final d in days) kcal(d)];
    final protein = [for (final d in days) macro(d, (m) => m.proteinG)];
    final fat = [for (final d in days) macro(d, (m) => m.fatG)];
    final carbs = [for (final d in days) macro(d, (m) => m.carbsG)];

    // Для графика дефицита/профицита: есть ли записи в день и отклонение от нормы.
    bool hasMealsOn(DateTime d) => meals.any((m) =>
        m.occurredAt.year == d.year &&
        m.occurredAt.month == d.month &&
        m.occurredAt.day == d.day);
    final balanceHasData = [for (final d in days) hasMealsOn(d)];
    final balanceDeviations = [for (final d in days) kcal(d) - normKcal];
    const weekdaysShort = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];
    final balanceWeekdays = [for (final d in days) weekdaysShort[d.weekday - 1]];

    // Средняя уверенность оценки (confidence > 0) по дням; null — разрыв линии.
    double? avgConfidence(DateTime d) {
      var sum = 0.0;
      var n = 0;
      for (final m in meals) {
        if (m.occurredAt.year == d.year &&
            m.occurredAt.month == d.month &&
            m.occurredAt.day == d.day &&
            m.confidence > 0) {
          sum += m.confidence;
          n++;
        }
      }
      return n == 0 ? null : sum / n;
    }

    final confidenceValues = [for (final d in days) avgConfidence(d)];
    final confidenceEnoughData = confidenceValues.any((v) => v != null);

    // Для кольца БЖУ: калории из макро за неделю (белки×4, жиры×9, углеводы×4).
    final proteinKcal = protein.fold(0.0, (a, b) => a + b) * 4;
    final fatKcal = fat.fold(0.0, (a, b) => a + b) * 9;
    final carbsKcal = carbs.fold(0.0, (a, b) => a + b) * 4;
    final totalMacroKcal = proteinKcal + fatKcal + carbsKcal;
    final daysWithMeals = balanceHasData.where((d) => d).length;
    final macroEnoughData = totalMacroKcal > 0 && daysWithMeals >= 3;
    final avgMacroKcalPerDay = totalMacroKcal / 7;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Питание за неделю'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SizedBox(
            height: 110,
            child: CustomPaint(
              painter: _WeekBarsPainter(
                values: kcalValues,
                norm: normKcal,
                color: cs.primary,
                axis: cs.onSurfaceVariant,
              ),
              child: const SizedBox.expand(),
            ),
          ),
          const SizedBox(height: 4),
          Text(tr('Калории за день, пунктир — ориентир {n}', {'n': normKcal.round()}),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 10),
          Row(children: [
            _macroMini(context, tr('Белки'), protein, normProtein, cs),
            _macroMini(context, tr('Жиры'), fat, normFat, cs),
            _macroMini(context, tr('Углеводы'), carbs, normCarbs, cs),
          ]),
          if (planTotal > 0) ...[
            const SizedBox(height: 10),
            Row(children: [
              Icon(Icons.event_available_outlined, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Text(tr('План за неделю: {d} из {t}', {'d': planDone, 't': planTotal}),
                  style: theme.textTheme.bodySmall),
              const SizedBox(width: 8),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (planDone / planTotal).clamp(0.0, 1.0),
                    minHeight: 5,
                  ),
                ),
              ),
            ]),
          ],
          const SizedBox(height: 10),
          Text(tr('Дефицит/профицит калорий'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(tr('Норма: {n} ккал/день', {'n': normKcal.round()}),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 4),
          SizedBox(
            height: 120,
            child: CustomPaint(
              painter: _KcalBalancePainter(
                deviations: balanceDeviations,
                hasData: balanceHasData,
                weekdays: balanceWeekdays,
                deficitColor: cs.tertiary,
                surplusColor: cs.error,
                axis: cs.onSurfaceVariant,
                textColor: cs.onSurface,
              ),
              child: const SizedBox.expand(),
            ),
          ),
          const SizedBox(height: 10),
          Text(tr('Доля БЖУ в калориях за неделю'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(tr('Белки×4 · Жиры×9 · Углеводы×4 ккал/г'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 4),
          if (macroEnoughData) ...[
            SizedBox(
              height: 140,
              child: Row(children: [
                SizedBox(
                  width: 140,
                  height: 140,
                  child: CustomPaint(
                    painter: _MacroDonutPainter(
                      proteinKcal: proteinKcal,
                      fatKcal: fatKcal,
                      carbsKcal: carbsKcal,
                      proteinColor: cs.primary,
                      fatColor: cs.tertiary,
                      carbsColor: cs.secondary,
                      centerText: avgMacroKcalPerDay.toStringAsFixed(0),
                      centerColor: cs.onSurface,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _legendRow(tr('Белки'), proteinKcal, totalMacroKcal,
                          cs.primary, theme),
                      const SizedBox(height: 6),
                      _legendRow(tr('Жиры'), fatKcal, totalMacroKcal,
                          cs.tertiary, theme),
                      const SizedBox(height: 6),
                      _legendRow(tr('Углеводы'), carbsKcal, totalMacroKcal,
                          cs.secondary, theme),
                    ],
                  ),
                ),
              ]),
            ),
          ] else ...[
            Text(
              tr('Мало данных для кольца БЖУ — минимум 3 дня с приёмами пищи.'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 14),
          _MealRegularityCard(meals: meals, theme: theme, cs: cs),
          if (daysWithMeals > 0) ...[
            const SizedBox(height: 14),
            Text(tr('БЖУ по дням к цели'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(
                tr('Пунктир — цель: Б {p} · Ж {f} · У {c} г', {
                  'p': normProtein.round(),
                  'f': normFat.round(),
                  'c': normCarbs.round(),
                }),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            SizedBox(
              height: 150,
              child: CustomPaint(
                painter: _MacroStackPainter(
                  protein: protein,
                  fat: fat,
                  carbs: carbs,
                  hasData: balanceHasData,
                  weekdays: balanceWeekdays,
                  normProtein: normProtein,
                  normFat: normFat,
                  normCarbs: normCarbs,
                  proteinColor: cs.primary,
                  fatColor: cs.tertiary,
                  carbsColor: cs.secondary,
                  axis: cs.onSurfaceVariant,
                ),
                child: const SizedBox.expand(),
              ),
            ),
            const SizedBox(height: 4),
            Row(children: [
              _dotLabel(tr('Белки'), cs.primary, theme),
              const SizedBox(width: 12),
              _dotLabel(tr('Жиры'), cs.tertiary, theme),
              const SizedBox(width: 12),
              _dotLabel(tr('Углеводы'), cs.secondary, theme),
            ]),
          ],
          if (confidenceEnoughData) ...[
            const SizedBox(height: 14),
            Text(tr('Уверенность оценки (средняя за день)'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(tr('Чем ниже — тем приблизительнее КБЖУ'),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            SizedBox(
              height: 120,
              child: CustomPaint(
                painter: _ConfidenceLinePainter(
                  values: confidenceValues,
                  weekdays: balanceWeekdays,
                  color: cs.primary,
                  axis: cs.onSurfaceVariant,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _legendRow(String label, double value, double total, Color color,
      ThemeData theme) {
    final pct = total <= 0 ? 0 : (value / total * 100).round();
    return Row(children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text('$label — $pct%', style: theme.textTheme.bodySmall),
    ]);
  }

  Widget _dotLabel(String label, Color color, ThemeData theme) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      );

  Widget _macroMini(BuildContext context, String title, List<double> values,
      double norm, ColorScheme cs) {
    final theme = Theme.of(context);
    final avg = values.isEmpty ? 0.0 : values.reduce((a, b) => a + b) / values.length;
    final ratio = norm <= 0 ? 0.0 : (avg / norm).clamp(0.0, 1.5);
    return Expanded(
      child: Column(children: [
        Text(title, style: theme.textTheme.labelSmall),
        const SizedBox(height: 2),
        Text('${avg.round()} / ${norm.round()}',
            style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: AppTheme.accentFor(cs))),
        const SizedBox(height: 3),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (ratio / 1.5).clamp(0.0, 1.0),
            minHeight: 5,
            backgroundColor: cs.surfaceContainerHighest,
          ),
        ),
      ]),
    );
  }
}

/// Столбики по дням с линией нормы.
class _WeekBarsPainter extends CustomPainter {
  _WeekBarsPainter({
    required this.values,
    required this.norm,
    required this.color,
    required this.axis,
  });

  final List<double> values;
  final double norm;
  final Color color;
  final Color axis;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final top = math.max(norm, values.reduce(math.max)) * 1.15;
    const gap = 6.0;
    final w = (size.width - gap * (values.length - 1)) / values.length;
    final base = size.height - 1;
    final grid = Paint()..color = axis.withValues(alpha: 0.3);
    final yNorm = base - (norm / top) * size.height;
    var x = 0.0;
    while (x < size.width) {
      canvas.drawLine(Offset(x, yNorm), Offset(math.min(x + 5, size.width), yNorm),
          Paint()
            ..color = axis.withValues(alpha: 0.55)
            ..strokeWidth = 1);
      x += 9;
    }
    for (var i = 0; i < values.length; i++) {
      final h = (values[i] / top) * size.height;
      final r = RRect.fromRectAndRadius(
          Rect.fromLTWH(i * (w + gap), base - h, w, h),
          const Radius.circular(3));
      canvas.drawRRect(r, Paint()..color = color.withValues(alpha: 0.8));
      if (values[i] > 0) {
        canvas.drawLine(Offset(i * (w + gap), base),
            Offset(i * (w + gap) + w, base), grid);
      }
    }
  }

  @override
  bool shouldRepaint(_WeekBarsPainter old) =>
      old.values != values || old.norm != norm || old.color != color;
}

/// Столбики дефицита/профицита калорий относительно центральной линии:
/// вверх — профицит (kcal > норма), вниз — дефицит. День без записей —
/// серая точка у центра, а не нулевой столбик.
class _KcalBalancePainter extends CustomPainter {
  _KcalBalancePainter({
    required this.deviations,
    required this.hasData,
    required this.weekdays,
    required this.deficitColor,
    required this.surplusColor,
    required this.axis,
    required this.textColor,
  });

  /// Отклонение kcal − normKcal для каждого из 7 дней.
  final List<double> deviations;

  /// true, если в день были приёмы пищи (иначе — серая отметка, не ноль).
  final List<bool> hasData;

  /// Короткие названия дней недели (пн..вс).
  final List<String> weekdays;

  final Color deficitColor;
  final Color surplusColor;
  final Color axis;
  final Color textColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (deviations.isEmpty) return;

    const weekdayH = 16.0;
    const labelH = 14.0;
    final barAreaH = size.height - weekdayH;
    final centerY = barAreaH / 2;
    final maxBarH = centerY - labelH;

    // Масштаб по максимальному отклонению среди дней с данными.
    var maxAbs = 0.0;
    for (var i = 0; i < deviations.length; i++) {
      if (hasData[i]) maxAbs = math.max(maxAbs, deviations[i].abs());
    }
    final scaleMax = math.max(maxAbs * 1.1, 100.0);

    // Центральная линия.
    canvas.drawLine(
      Offset(0, centerY),
      Offset(size.width, centerY),
      Paint()
        ..color = axis.withValues(alpha: 0.5)
        ..strokeWidth = 1,
    );

    const gap = 6.0;
    final w = (size.width - gap * (deviations.length - 1)) / deviations.length;

    for (var i = 0; i < deviations.length; i++) {
      final x = i * (w + gap);
      final dev = deviations[i];

      if (!hasData[i]) {
        // Нет записей — маленькая серая отметка у центра, не столбик.
        canvas.drawCircle(
          Offset(x + w / 2, centerY),
          3,
          Paint()..color = axis.withValues(alpha: 0.4),
        );
      } else if (dev > 0) {
        // Профицит — столбик вверх, оранжевый/красный.
        final h = (dev / scaleMax) * maxBarH;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, centerY - h, w, h), const Radius.circular(3)),
          Paint()..color = surplusColor.withValues(alpha: 0.8),
        );
        _drawText(canvas, '+${dev.round()}',
            Offset(x, centerY - h - labelH), w, surplusColor);
      } else if (dev < 0) {
        // Дефицит — столбик вниз, зелёный/teal.
        final h = (dev.abs() / scaleMax) * maxBarH;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, centerY, w, h), const Radius.circular(3)),
          Paint()..color = deficitColor.withValues(alpha: 0.8),
        );
        _drawText(canvas, '−${dev.abs().round()}',
            Offset(x, centerY + h + 2), w, deficitColor);
      } else {
        // Ровно по норме — крошечная метка и «0».
        canvas.drawRect(
          Rect.fromLTWH(x, centerY - 1, w, 2),
          Paint()..color = axis.withValues(alpha: 0.6),
        );
        _drawText(canvas, '0', Offset(x, centerY - labelH), w, axis);
      }

      // Подпись дня недели внизу.
      _drawText(canvas, weekdays[i],
          Offset(x, size.height - weekdayH + 2), w, axis);
    }
  }

  void _drawText(Canvas canvas, String text, Offset offset, double width,
      Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);
    painter.paint(
        canvas, Offset(offset.dx + (width - painter.width) / 2, offset.dy));
  }

  @override
  bool shouldRepaint(_KcalBalancePainter old) =>
      old.deviations != deviations ||
      old.hasData != hasData ||
      old.weekdays != weekdays ||
      old.deficitColor != deficitColor ||
      old.surplusColor != surplusColor ||
      old.axis != axis ||
      old.textColor != textColor;
}

/// Кольцо доли БЖУ в калориях: сегменты по калориям из белков/жиров/углеводов.
/// В центре — средние ккал/день за неделю.
class _MacroDonutPainter extends CustomPainter {
  _MacroDonutPainter({
    required this.proteinKcal,
    required this.fatKcal,
    required this.carbsKcal,
    required this.proteinColor,
    required this.fatColor,
    required this.carbsColor,
    required this.centerText,
    required this.centerColor,
  });

  final double proteinKcal;
  final double fatKcal;
  final double carbsKcal;
  final Color proteinColor;
  final Color fatColor;
  final Color carbsColor;
  final String centerText;
  final Color centerColor;

  @override
  void paint(Canvas canvas, Size size) {
    final total = proteinKcal + fatKcal + carbsKcal;
    if (total <= 0) return;

    const strokeWidth = 16.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final segments = [
      (proteinKcal, proteinColor),
      (fatKcal, fatColor),
      (carbsKcal, carbsColor),
    ];

    var sweepStart = -math.pi / 2; // старт сверху
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.butt;

    for (final (value, color) in segments) {
      if (value <= 0) continue;
      final sweep = (value / total) * 2 * math.pi;
      paint.color = color;
      canvas.drawArc(rect, sweepStart, sweep, false, paint);
      sweepStart += sweep;
    }

    // Центр: средние ккал/день.
    final valuePainter = TextPainter(
      text: TextSpan(
        text: centerText,
        style: TextStyle(
          color: centerColor,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final labelPainter = TextPainter(
      text: TextSpan(
        text: 'ккал/день',
        style: TextStyle(
          color: centerColor.withValues(alpha: 0.6),
          fontSize: 10,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final totalH = valuePainter.height + 2 + labelPainter.height;
    valuePainter.paint(
      canvas,
      Offset(
        center.dx - valuePainter.width / 2,
        center.dy - totalH / 2,
      ),
    );
    labelPainter.paint(
      canvas,
      Offset(
        center.dx - labelPainter.width / 2,
        center.dy - totalH / 2 + valuePainter.height + 2,
      ),
    );
  }

  @override
  bool shouldRepaint(_MacroDonutPainter old) =>
      old.proteinKcal != proteinKcal ||
      old.fatKcal != fatKcal ||
      old.carbsKcal != carbsKcal ||
      old.proteinColor != proteinColor ||
      old.fatColor != fatColor ||
      old.carbsColor != carbsColor ||
      old.centerText != centerText ||
      old.centerColor != centerColor;
}

/// План Синего, «Питание»: heatmap-календарь регулярности приёмов пищи
/// за 8 недель — столбцы = недели (пн сверху, 7 строк), цвет ячейки =
/// число приёмов пищи в день: 0 — серый, 1–2 / 3–4 / 5+ — primary
/// с нарастающей яркостью; будущие дни — цвет surface.
class _MealRegularityCard extends StatelessWidget {
  const _MealRegularityCard(
      {required this.meals, required this.theme, required this.cs});

  final List<NutritionMeal> meals;
  final ThemeData theme;
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final monday =
        DateTime(today.year, today.month, today.day - (today.weekday - 1));
    const weeks = 8;
    final start =
        DateTime(monday.year, monday.month, monday.day - (weeks - 1) * 7);

    // Число приёмов пищи в день за окном 8 недель.
    final byDay = <int, int>{};
    var total = 0;
    for (final m in meals) {
      final t = m.occurredAt;
      final d = DateTime(t.year, t.month, t.day);
      if (d.isBefore(start) || d.isAfter(today)) continue;
      final key = d.difference(start).inDays;
      byDay[key] = (byDay[key] ?? 0) + 1;
      total++;
    }
    if (total == 0) return const SizedBox.shrink();

    final title = Text(tr('Регулярность приёмов пищи за 8 недель'),
        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700));
    if (total < 3) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          const SizedBox(height: 4),
          Text(
            tr('Мало данных ({n}) — нужно минимум 3 приёма пищи.', {'n': total}),
            style:
                theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      );
    }

    Color cellColor(int v, bool future) {
      if (future) return cs.surface;
      if (v == 0) return cs.outlineVariant.withValues(alpha: 0.35);
      if (v <= 2) return cs.primary.withValues(alpha: 0.3);
      if (v <= 4) return cs.primary.withValues(alpha: 0.6);
      return cs.primary.withValues(alpha: 0.9);
    }

    final cells = <Widget>[];
    for (var col = 0; col < weeks; col++) {
      cells.add(Column(children: [
        for (var row = 0; row < 7; row++)
          Padding(
            padding: const EdgeInsets.all(1.5),
            child: Builder(builder: (_) {
              final idx = col * 7 + row;
              final d = DateTime(start.year, start.month, start.day + idx);
              return Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: cellColor(byDay[idx] ?? 0, d.isAfter(today)),
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          ),
      ]));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title,
        const SizedBox(height: 6),
        Row(children: [for (final c in cells) c]),
        const SizedBox(height: 4),
        Text(
            tr('Серый — нет записей; светлее → ярче — меньше → больше приёмов'),
            style:
                theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
      ],
    );
  }
}

/// Стек БЖУ по дням к цели: для каждого дня столбик из белков/жиров/углеводов
/// (граммы, цвета как в кольце БЖУ); пунктир — линии цели по каждому макро;
/// день без приёмов пищи — серая заглушка 2px, а не нулевой столбик.
class _MacroStackPainter extends CustomPainter {
  _MacroStackPainter({
    required this.protein,
    required this.fat,
    required this.carbs,
    required this.hasData,
    required this.weekdays,
    required this.normProtein,
    required this.normFat,
    required this.normCarbs,
    required this.proteinColor,
    required this.fatColor,
    required this.carbsColor,
    required this.axis,
  });

  final List<double> protein;
  final List<double> fat;
  final List<double> carbs;

  /// true, если в день были приёмы пищи (иначе — серая заглушка).
  final List<bool> hasData;

  /// Короткие названия дней недели (пн..вс).
  final List<String> weekdays;

  final double normProtein;
  final double normFat;
  final double normCarbs;
  final Color proteinColor;
  final Color fatColor;
  final Color carbsColor;
  final Color axis;

  @override
  void paint(Canvas canvas, Size size) {
    if (protein.length != 7 || fat.length != 7 || carbs.length != 7) return;

    const weekdayH = 16.0;
    final base = size.height - weekdayH;

    var maxTotal = 0.0;
    for (var i = 0; i < 7; i++) {
      if (!hasData[i]) continue;
      maxTotal = math.max(maxTotal, protein[i] + fat[i] + carbs[i]);
    }
    final scaleMax = math.max(
        math.max(
                maxTotal, math.max(normProtein, math.max(normFat, normCarbs))) *
            1.15,
        1.0);

    double y(double grams) => base - (grams / scaleMax) * base;

    // Пунктирные линии цели по белкам/жирам/углеводам.
    final normPaint = Paint()
      ..color = axis.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    void goalLine(double grams) {
      final yy = y(grams);
      var x = 0.0;
      while (x < size.width) {
        canvas.drawLine(
            Offset(x, yy),
            Offset(math.min(x + 5, size.width), yy),
            normPaint);
        x += 9;
      }
    }

    goalLine(normProtein);
    goalLine(normFat);
    goalLine(normCarbs);

    const gap = 6.0;
    final w = (size.width - gap * 6) / 7;

    for (var i = 0; i < 7; i++) {
      final x = i * (w + gap);
      if (!hasData[i]) {
        // Нет приёмов пищи — серая заглушка 2px, не ноль.
        canvas.drawRect(Rect.fromLTWH(x, base - 2, w, 2),
            Paint()..color = axis.withValues(alpha: 0.4));
      } else {
        var bottom = base;
        final segments = [
          (protein[i], proteinColor),
          (fat[i], fatColor),
          (carbs[i], carbsColor),
        ];
        for (final (value, color) in segments) {
          if (value <= 0) continue;
          final h = (value / scaleMax) * base;
          canvas.drawRect(Rect.fromLTWH(x, bottom - h, w, h),
              Paint()..color = color.withValues(alpha: 0.85));
          bottom -= h;
        }
      }
      _drawText(canvas, weekdays[i],
          Offset(x, size.height - weekdayH + 2), w, axis);
    }
  }

  void _drawText(Canvas canvas, String text, Offset offset, double width,
      Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);
    painter.paint(
        canvas, Offset(offset.dx + (width - painter.width) / 2, offset.dy));
  }

  @override
  bool shouldRepaint(_MacroStackPainter old) =>
      old.protein != protein ||
      old.fat != fat ||
      old.carbs != carbs ||
      old.hasData != hasData ||
      old.weekdays != weekdays ||
      old.normProtein != normProtein ||
      old.normFat != normFat ||
      old.normCarbs != normCarbs ||
      old.proteinColor != proteinColor ||
      old.fatColor != fatColor ||
      old.carbsColor != carbsColor ||
      old.axis != axis;
}

/// Линия средней уверенности оценки (confidence 0..1 → %) по дням недели:
/// усреднение по приёмам пищи с confidence > 0; день без оценок — разрыв.
class _ConfidenceLinePainter extends CustomPainter {
  _ConfidenceLinePainter({
    required this.values,
    required this.weekdays,
    required this.color,
    required this.axis,
  });

  /// Средний confidence за день (0..1); null — день без оценок (разрыв).
  final List<double?> values;

  /// Короткие названия дней недели (пн..вс).
  final List<String> weekdays;
  final Color color;
  final Color axis;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length != 7) return;

    const weekdayH = 16.0;
    const labelH = 13.0;
    final base = size.height - weekdayH;
    const top = labelH + 6;

    double y(double v) => base - v * (base - top);

    // Пунктирные сетки 50% и 100%, базовая линия 0%.
    final gridPaint = Paint()
      ..color = axis.withValues(alpha: 0.4)
      ..strokeWidth = 1;
    for (final v in [0.5, 1.0]) {
      final yy = y(v);
      var x = 0.0;
      while (x < size.width) {
        canvas.drawLine(
            Offset(x, yy),
            Offset(math.min(x + 5, size.width), yy),
            gridPaint);
        x += 9;
      }
    }
    canvas.drawLine(Offset(0, base), Offset(size.width, base), gridPaint);

    const gap = 6.0;
    final w = (size.width - gap * 6) / 7;

    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final dotPaint = Paint()..color = color;
    Offset? prev;
    for (var i = 0; i < 7; i++) {
      final x = i * (w + gap) + w / 2;
      final v = values[i];
      if (v != null) {
        final p = Offset(x, y(v));
        // Соединяем только соседние дни; null сбрасывает prev (разрыв).
        if (prev != null) canvas.drawLine(prev, p, linePaint);
        canvas.drawCircle(p, 3.5, dotPaint);
        _drawText(canvas, '${(v * 100).round()}%',
            Offset(x - w / 2, p.dy - labelH), w, color);
        prev = p;
      } else {
        prev = null;
      }
      _drawText(canvas, weekdays[i],
          Offset(i * (w + gap), size.height - weekdayH + 2), w, axis);
    }
  }

  void _drawText(Canvas canvas, String text, Offset offset, double width,
      Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);
    painter.paint(
        canvas, Offset(offset.dx + (width - painter.width) / 2, offset.dy));
  }

  @override
  bool shouldRepaint(_ConfidenceLinePainter old) =>
      old.values != values ||
      old.weekdays != weekdays ||
      old.color != color ||
      old.axis != axis;
}
