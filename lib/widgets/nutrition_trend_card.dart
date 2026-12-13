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
    final gap = 6.0;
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
