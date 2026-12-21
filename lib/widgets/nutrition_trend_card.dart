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
        ]),
      ),
    );
  }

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
