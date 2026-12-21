import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../models/fitness_workout.dart';
import '../models/nutrition_meal.dart';
import '../models/self_report.dart';
import '../services/fitness_repository.dart';
import '../services/nutrition_service.dart';
import '../services/health_plan_repository.dart';
import '../services/health_repository.dart';
import '../services/self_report_repository.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Статистика здоровья: нагрузка, питание и самочувствие за 7 и 30 дней.
///
/// Правила, чтобы не создавать ложную точность: рядом с каждым средним стоит
/// n (число дней), тренд не показывается при n < 3, «индекс здоровья» не
/// выводится, а калории с низкой уверенностью в общую цифру не попадают.
class HealthStatsScreen extends StatefulWidget {
  const HealthStatsScreen({super.key});

  @override
  State<HealthStatsScreen> createState() => _HealthStatsScreenState();
}

class _HealthStatsScreenState extends State<HealthStatsScreen> {
  late FitnessRepository _fitness;
  late NutritionService _nutrition;
  late SelfReportRepository _self;
  late HealthRepository _medical;
  late HealthPlanRepository _plans;
  int _medicalCount = 0;
  int _activePlans = 0;
  int _testCount = 0;
  FitnessWeekSummary _week = FitnessWeekSummary.empty;
  NutritionWeekSummary _food = NutritionWeekSummary.empty;
  SelfReportAverages _avg7 = SelfReportAverages.empty;
  SelfReportAverages _avg30 = SelfReportAverages.empty;

  /// Отзыв 18 / ревью Синего: самочувствие — переключатель 7/30 дней,
  /// чтобы не занимать пол-экрана двумя списками.
  bool _show30 = false;

  @override
  void initState() {
    super.initState();
    final db = context.read<AppDataStore>().db;
    _fitness = FitnessRepository(db);
    _nutrition = NutritionService(db);
    _self = SelfReportRepository(db);
    _medical = HealthRepository(db);
    _plans = HealthPlanRepository(db);
    _medicalCount = _medical.counts().values.fold<int>(0, (a, b) => a + b);
    _activePlans = _plans.plans().where((p) => !p.done).length;
    _testCount = _plans.tests().length;
    final workouts = _fitness.list();
    final meals = _nutrition.list();
    _week = FitnessWeekSummary.of(workouts,
        from: DateTime.now().subtract(const Duration(days: 6)));
    _food = NutritionWeekSummary.of(meals,
        from: DateTime.now().subtract(const Duration(days: 6)));
    _avg7 = _self.averages(7);
    _avg30 = _self.averages(30);
  }

  // Отзыв 24 (запись 15): в статистике все шкалы «больше звёзд = лучше».
  // Стресс и боль поэтому показываем как «Спокойствие» и «Без боли»
  // (значения инвертированы: 6 − стресс, 6 − боль).
  String _scaleLabel(String key) => switch (key) {
        'stress' => tr('Спокойствие'),
        'pain' => tr('Без боли'),
        // Отзыв 30: названия шкал («Стресс», «Настроение»…) переводим.
        _ => tr(SelfReport.scaleTitles[key] ?? key),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(title: Text(tr('Статистика здоровья'))),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + GlassHeader.height + 12,
              16,
              32),
          children: [
            _section(theme, tr('Нагрузка за 7 дней'), [
              tr('Записей: {n}', {'n': _week.workouts}),
              tr('Подходов: {n}', {'n': _week.sets}),
              tr('Объём: {v} кг', {'v': _week.volumeKg.toStringAsFixed(0)}),
              for (final e in _week.byType.entries)
                '${e.key.title}: ${e.value}',
              if (_week.workouts > 0 && _week.workouts < 3)
                tr('Мало данных для выводов (n = {n})', {'n': _week.workouts}),
            ]),
            _section(theme, tr('Питание за 7 дней'), [
              tr('Приёмов: {n}', {'n': _food.meals}),
              tr('Ккал: {k} · в среднем {d}/день', {
                'k': _food.kcal.toStringAsFixed(0),
                'd': _food.kcalPerDay.toStringAsFixed(0),
              }),
              tr('Б {p} · Ж {f} · У {c}', {
                'p': _food.proteinG.toStringAsFixed(0),
                'f': _food.fatG.toStringAsFixed(0),
                'c': _food.carbsG.toStringAsFixed(0),
              }),
              if (_food.meals < 7)
                tr('Итог считается по записанным приёмам, не по всем дням'),
            ]),
            _flowerCard(theme, cs),
            // Отзыв 20: один блок с переключателем 7/30, а не два графика.
            _selfSection(
              theme,
              cs,
              _show30
                  ? tr('Самочувствие за 30 дней')
                  : tr('Самочувствие за 7 дней'),
              _show30 ? _avg30 : _avg7,
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tr('Это дневник и статистика, не медицинское заключение.'),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// «Цветок»: покрытие данными по областям, а не оценка здоровья.
  Widget _flowerCard(ThemeData theme, ColorScheme cs) {
    double cap(num v, int max) => (v / max).clamp(0.0, 1.0).toDouble();
    final petals = <({String title, double value, String caption})>[
      (
        title: tr('Нагрузка'),
        value: cap(_week.workouts, 7),
        caption: tr('{n} за 7 дней', {'n': _week.workouts})
      ),
      (
        title: tr('Питание'),
        value: cap(_food.meals, 7),
        caption: tr('{n} приёмов', {'n': _food.meals})
      ),
      (
        title: tr('Самочувствие'),
        value: cap(_avg7.days == 0 ? 0 : _avg7.overall, 5),
        caption: _avg7.days == 0
            ? tr('нет отметок')
            : tr('{v} из 5, n = {n}', {
                'v': _avg7.overall.toStringAsFixed(1),
                'n': _avg7.days
              })
      ),
      (
        title: tr('Медкарта'),
        value: cap(_medicalCount, 5),
        caption: tr('{n} записей', {'n': _medicalCount})
      ),
      (
        title: tr('Планы'),
        value: cap(_activePlans, 3),
        caption: tr('{n} активных', {'n': _activePlans})
      ),
      (
        title: tr('Тесты'),
        value: cap(_testCount, 5),
        caption: tr('{n} результатов', {'n': _testCount})
      ),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Цветок здоровья'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              tr('Длина лепестка — сколько данных накоплено, не оценка здоровья.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Center(child: HealthFlower(petals: petals)),
          ],
        ),
      ),
    );
  }

  Widget _section(ThemeData theme, String title, List<String> lines) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(l,
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant)),
                ),
            ],
          ),
        ),
      );

  Widget _selfSection(ThemeData theme, ColorScheme cs, String title,
      SelfReportAverages avg) {
    if (avg.days == 0) {
      return _section(theme, title, [tr('Пока нет отметок самочувствия')]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Переключатель 7/30 дней (ревью Синего).
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(tr('7 дней'))),
              ButtonSegment(value: true, label: Text(tr('30 дней'))),
            ],
            selected: {_show30},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _show30 = v.first),
          ),
        ]),
      ),
      _section(theme, title, [
        tr('Дней с отметкой: {n}', {'n': avg.days}),
        if (avg.days < 3) tr('Мало данных для тренда (n = {n})', {'n': avg.days}),
      ]),
      // Отзыв 20: самочувствие «звездой» (радар), как цветок выше, и с линией
      // нормы — сразу видно, где проседает.
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: SizedBox(
          height: 240,
          child: CustomPaint(
            painter: _SelfRadarPainter(
              values: [
                for (final k in SelfReport.scales)
                  (SelfReport.invertedScales.contains(k)
                          ? 6.0 - (avg.byScale[k] ?? 0)
                          : (avg.byScale[k] ?? 0)) /
                      5.0
              ],
              labels: [for (final k in SelfReport.scales) _scaleLabel(k)],
              color: cs.primary,
              normColor: cs.tertiary,
              grid: cs.outlineVariant,
            ),
          ),
        ),
      ),
      Text(
        tr('Норма — пунктирный круг 3.5 из 5. «Спокойствие» и «Без боли»: больше — лучше (инвертированы относительно стресса и боли)'),
        style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
      ),
      const SizedBox(height: 6),      // Полоски вместо строк: видно сразу, где проседает; у стресса и боли
      // полоска краснеет при высоком значении (ревью Синего).
      for (final e in avg.byScale.entries)
        Builder(builder: (ctx) {
          final inverted = SelfReport.invertedScales.contains(e.key);
          final v = inverted ? 6 - e.value : e.value; // больше = лучше
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              SizedBox(
                width: 110,
                child: Text(_scaleLabel(e.key),
                    style: Theme.of(ctx).textTheme.labelMedium),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (v / 5).clamp(0.0, 1.0),
                    minHeight: 6,
                    color: inverted && e.value >= 3.5
                        ? Theme.of(ctx).colorScheme.error
                        : Theme.of(ctx).colorScheme.primary,
                    backgroundColor:
                        Theme.of(ctx).colorScheme.surfaceContainerHighest,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(v.toStringAsFixed(1),
                  style: Theme.of(ctx).textTheme.labelMedium),
            ]),
          );
        }),
    ]);
  }
}

/// «Цветок здоровья»: лепестки по областям. Длина лепестка — сколько данных
/// накопилось по области за период (не «качество здоровья»), цвет — та же
/// величина. Никакого индекса здоровья: это визуализация покрытия данными.
class HealthFlower extends StatelessWidget {
  /// Название области, значение 0..1 и подпись под лепестком.
  final List<({String title, double value, String caption})> petals;
  const HealthFlower({super.key, required this.petals});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        SizedBox(
          height: 240,
          width: 240,
          child: CustomPaint(
            painter: _FlowerPainter(
              values: [for (final p in petals) p.value.clamp(0.0, 1.0)],
              color: cs.primary,
              grid: cs.outlineVariant,
              fill: true,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: [
            for (final p in petals)
              Text('${p.title}: ${p.caption}',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant)),
          ],
        ),
      ],
    );
  }
}

class _FlowerPainter extends CustomPainter {
  final bool fill;
  final List<double> values;
  final Color color;
  final Color grid;
  _FlowerPainter(
      {required this.values,
      required this.color,
      required this.grid,
      this.fill = false});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 6;
    final n = values.isEmpty ? 1 : values.length;
    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = grid;
    final petal = Paint()..color = color.withValues(alpha: 0.35);
    final fillPaint = Paint()..color = color.withValues(alpha: 0.18);
    final petalEdge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color;

    for (final f in [0.33, 0.66, 1.0]) {
      canvas.drawCircle(c, r * f, gridPaint);
    }
    for (var i = 0; i < n; i++) {
      final a = -1.5707963267948966 + i * 2 * 3.141592653589793 / n;
      canvas.drawLine(
        c,
        c + Offset(math.cos(a) * r, math.sin(a) * r),
        gridPaint,
      );
    }

    final path = Path();
    for (var i = 0; i < n; i++) {
      final a = -1.5707963267948966 + i * 2 * 3.141592653589793 / n;
      final v = values[i] <= 0 ? 0.04 : values[i];
      final p = c + Offset(math.cos(a) * r * v, math.sin(a) * r * v);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    // Ревью Синего: фигура залита полупрозрачным, иначе читается как паутинка.
    canvas.drawPath(path, fill ? fillPaint : petal);
    canvas.drawPath(path, petalEdge);
  }

  @override
  bool shouldRepaint(_FlowerPainter old) =>
      old.values != values || old.color != color;
}

/// Радар самочувствия: 7 осей, значения 0..1 (стресс и боль перевёрнуты —
/// низкий уровень это хорошо), пунктирная линия нормы 3.5/5 (отзыв 20).
class _SelfRadarPainter extends CustomPainter {
  _SelfRadarPainter({
    required this.values,
    required this.labels,
    required this.color,
    required this.normColor,
    required this.grid,
  });

  final List<double> values;
  final List<String> labels;
  final Color color;
  final Color normColor;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2 + 4);
    final r = math.min(size.width, size.height) / 2 - 34;
    final n = values.isEmpty ? 1 : values.length;
    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = grid.withValues(alpha: 0.55);

    for (final f in [0.2, 0.4, 0.6, 0.8, 1.0]) {
      canvas.drawCircle(c, r * f, gridPaint);
    }
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / n;
      canvas.drawLine(c, c + Offset(math.cos(a) * r, math.sin(a) * r), gridPaint);
    }

    // Норма 3.5 из 5 = 0.7 радиуса, пунктиром.
    final normPath = Path()..addOval(Rect.fromCircle(center: c, radius: r * 0.7));
    final normPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = normColor.withValues(alpha: 0.85);
    for (final m in normPath.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, d + 6), normPaint);
        d += 12;
      }
    }

    final path = Path();
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / n;
      final v = values[i].clamp(0.04, 1.0).toDouble();
      final p = c + Offset(math.cos(a) * r * v, math.sin(a) * r * v);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.22));
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / n;
      final v = values[i].clamp(0.04, 1.0).toDouble();
      canvas.drawCircle(
        c + Offset(math.cos(a) * r * v, math.sin(a) * r * v),
        3,
        Paint()..color = color,
      );
    }

    // Подписи осей по кругу.
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / n;
      final pos = c + Offset(math.cos(a) * (r + 20), math.sin(a) * (r + 16));
      final tp = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: TextStyle(color: color.withValues(alpha: 0.85), fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_SelfRadarPainter old) =>
      old.values != values || old.color != color || old.labels != labels;
}
