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
  // План Синего (фаза 1): сырые отметки самочувствия для графиков.
  List<SelfReport> _reports = const [];
  // План Синего: тренировки для карточки связей с самочувствием.
  List<FitnessWorkout> _workouts = const [];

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
    _workouts = _fitness.list();
    final workouts = _workouts;
    final meals = _nutrition.list();
    _week = FitnessWeekSummary.of(workouts,
        from: DateTime.now().subtract(const Duration(days: 6)));
    _food = NutritionWeekSummary.of(meals,
        from: DateTime.now().subtract(const Duration(days: 6)));
    _avg7 = _self.averages(7);
    _avg30 = _self.averages(30);
    _reports = _self.list();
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
                '${tr(e.key.title)}: ${e.value}',
              if (_week.workouts > 0 && _week.workouts < 3)
                tr('Мало данных для выводов (n = {n})', {'n': _week.workouts}),
            ]),
            const SizedBox(height: 10),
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
            const SizedBox(height: 10),
            _flowerCard(theme, cs),
            const SizedBox(height: 10),
            // Отзыв 20: один блок с переключателем 7/30, а не два графика.
            _selfSection(
              theme,
              cs,
              _show30
                  ? tr('Самочувствие за 30 дней')
                  : tr('Самочувствие за 7 дней'),
              _show30 ? _avg30 : _avg7,
            ),
            const SizedBox(height: 10),
            _WellbeingCharts(reports: _reports, theme: theme, cs: cs),
            const SizedBox(height: 10),
            _WellbeingRadarCard(reports: _reports, theme: theme, cs: cs),
            const SizedBox(height: 10),
            _WellbeingBaselineCard(reports: _reports, theme: theme, cs: cs),
            const SizedBox(height: 10),
            _WellbeingCorrelationCard(
                reports: _reports,
                workouts: _workouts,
                theme: theme,
                cs: cs),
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

/// Точка графика самочувствия: день и значение (шкала 1..5 или индекс 0..100).
class _ScalePoint {
  final DateTime day;
  final double value;
  const _ScalePoint(this.day, this.value);
}

/// Композитный индекс самочувствия дня 0–100: среднее нормализованных (v-1)/4
/// по заполненным шкалам, стресс и боль инвертированы («выше — лучше»).
/// День считается только если заполнено не меньше 4 из 7 шкал, иначе null.
double? wellbeingIndexOf(SelfReport r) {
  var sum = 0.0;
  var n = 0;
  for (final k in SelfReport.scales) {
    final v = r.values[k];
    if (v == null) continue;
    n++;
    final x = SelfReport.invertedScales.contains(k) ? 6 - v : v;
    sum += (x - 1) / 4;
  }
  if (n < 4) return null;
  return sum / n * 100;
}

/// План Синего (фаза 1): визуализации самочувствия по самоотчётам —
/// мини-графики по шкалам, композитный индекс и календарь за 8 недель.
/// Справочно, не диагноз: это самоотчёт пользователя.
class _WellbeingCharts extends StatelessWidget {
  final List<SelfReport> reports;
  final ThemeData theme;
  final ColorScheme cs;
  const _WellbeingCharts(
      {required this.reports, required this.theme, required this.cs});

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = _dayOf(now);
    final start30 = DateTime(today.year, today.month, today.day - 29);

    // Индекс по дням (одна запись на день, но на всякий случай последний wins).
    final indexByDay = <DateTime, double>{};
    for (final r in reports) {
      final idx = wellbeingIndexOf(r);
      if (idx == null) continue;
      final d = _dayOf(r.date);
      if (d.isBefore(start30) || d.isAfter(today)) continue;
      indexByDay[d] = idx;
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _scalesCard(today, start30),
      const SizedBox(height: 10),
      _indexCard(today, start30, indexByDay),
      const SizedBox(height: 10),
      _calendarCard(today, indexByDay),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          tr('Справочно, не диагноз. Это самоотчёт.'),
          style:
              theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ),
    ]);
  }

  /// 1) Мини-графики 7 шкал, сетка 2 колонки, последние 30 дней.
  Widget _scalesCard(DateTime today, DateTime start30) {
    final minis = <Widget>[
      for (final k in SelfReport.scales) _miniScale(k, today, start30),
    ];
    final rows = <Widget>[];
    for (var i = 0; i < minis.length; i += 2) {
      rows.add(Padding(
        padding: EdgeInsets.only(bottom: i + 2 < minis.length ? 10 : 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: minis[i]),
            if (i + 1 < minis.length) ...[
              const SizedBox(width: 10),
              Expanded(child: minis[i + 1]),
            ],
          ],
        ),
      ));
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Самочувствие по шкалам'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final r in rows) r,
            const SizedBox(height: 8),
            Text(
              tr('Последние 30 дней. Стресс и боль инвертированы: выше — лучше.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniScale(String key, DateTime today, DateTime start30) {
    final byDay = <DateTime, double>{};
    for (final r in reports) {
      final d = _dayOf(r.date);
      if (d.isBefore(start30) || d.isAfter(today)) continue;
      final v = r.values[key];
      if (v == null) continue;
      byDay[d] = SelfReport.invertedScales.contains(key)
          ? (6 - v).toDouble()
          : v.toDouble();
    }
    final points = [
      for (final e in byDay.entries) _ScalePoint(e.key, e.value)
    ]..sort((a, b) => a.day.compareTo(b.day));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(tr(SelfReport.scaleTitles[key] ?? key),
          style: theme.textTheme.labelMedium),
      const SizedBox(height: 4),
      SizedBox(
        height: 64,
        width: double.infinity,
        child: points.length < 2
            ? Center(
                child: Text(
                  tr('Мало данных ({n})', {'n': points.length}),
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            : CustomPaint(
                painter: _ScaleSparkPainter(
                  points: points,
                  start: start30,
                  color: cs.primary,
                  grid: cs.outlineVariant,
                ),
              ),
      ),
    ]);
  }

  /// 2) Композитный индекс: KPI за 7 дней + линия по дням со скользящим средним.
  Widget _indexCard(DateTime today, DateTime start30,
      Map<DateTime, double> indexByDay) {
    double? avgBetween(DateTime from, DateTime to) {
      var sum = 0.0;
      var n = 0;
      for (final e in indexByDay.entries) {
        if (e.key.isBefore(from) || e.key.isAfter(to)) continue;
        sum += e.value;
        n++;
      }
      return n == 0 ? null : sum / n;
    }

    int countBetween(DateTime from, DateTime to) => indexByDay.keys
        .where((d) => !d.isBefore(from) && !d.isAfter(to))
        .length;

    final curFrom = DateTime(today.year, today.month, today.day - 6);
    final prevFrom = DateTime(today.year, today.month, today.day - 13);
    final prevTo = DateTime(today.year, today.month, today.day - 7);
    final curCount = countBetween(curFrom, today);
    final prevCount = countBetween(prevFrom, prevTo);
    final curAvg = avgBetween(curFrom, today);
    final prevAvg = avgBetween(prevFrom, prevTo);

    // Линия индекса по дням и 7-дневное скользящее среднее.
    final daily = [
      for (final e in indexByDay.entries) _ScalePoint(e.key, e.value)
    ]..sort((a, b) => a.day.compareTo(b.day));
    final average = <_ScalePoint>[];
    for (var i = 0; i < 30; i++) {
      final d = DateTime(start30.year, start30.month, start30.day + i);
      final from = DateTime(d.year, d.month, d.day - 6);
      var sum = 0.0;
      var n = 0;
      for (final e in indexByDay.entries) {
        if (e.key.isBefore(from) || e.key.isAfter(d)) continue;
        sum += e.value;
        n++;
      }
      // Скользящее среднее только где в окне >= 4 полных дня, иначе разрыв.
      if (n >= 4) average.add(_ScalePoint(d, sum / n));
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Индекс самочувствия'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (curCount < 4 || curAvg == null)
              Text(
                tr('Мало данных ({n} полных дней)', {'n': curCount}),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              )
            else
              Row(children: [
                Expanded(
                  child: _kpiMetric(
                    theme,
                    tr('{v} / 100', {'v': curAvg.toStringAsFixed(0)}),
                    tr('Средний индекс за 7 дней'),
                  ),
                ),
                if (prevCount >= 4 && prevAvg != null) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: _kpiMetric(
                      theme,
                      '${(curAvg - prevAvg) >= 0 ? '+' : ''}${(curAvg - prevAvg).toStringAsFixed(1)}',
                      tr('дельта к предыдущим 7 дням'),
                    ),
                  ),
                ],
              ]),
            const SizedBox(height: 10),
            SizedBox(
              height: 120,
              width: double.infinity,
              child: CustomPaint(
                painter: _IndexLinePainter(
                  daily: daily,
                  average: average,
                  start: start30,
                  color: cs.primary,
                  averageColor: cs.tertiary,
                  grid: cs.outlineVariant,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              tr('Дневной индекс 0–100 по заполненным шкалам (день — от 4 из 7 шкал); линия — 7-дневное среднее.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kpiMetric(ThemeData t, String value, String label) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value,
              style: t.textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800)),
          Text(label,
              style:
                  t.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
      );

  /// 3) Календарь самочувствия: недели x дни недели за 8 недель, цвет — индекс.
  Widget _calendarCard(DateTime today, Map<DateTime, double> indexByDay) {
    const weeks = 8;
    final monday =
        DateTime(today.year, today.month, today.day - (today.weekday - 1));
    final start =
        DateTime(monday.year, monday.month, monday.day - (weeks - 1) * 7);
    final cells = <Widget>[];
    for (var col = 0; col < weeks; col++) {
      cells.add(Column(children: [
        for (var row = 0; row < 7; row++)
          Padding(
            padding: const EdgeInsets.all(1.5),
            child: Builder(builder: (_) {
              final idx = col * 7 + row;
              final d = DateTime(start.year, start.month, start.day + idx);
              final future = d.isAfter(today);
              final index = indexByDay[d];
              final Color color;
              if (future) {
                color = cs.surface;
              } else if (index == null) {
                color = cs.outlineVariant.withValues(alpha: 0.35);
              } else {
                // Фиксированная шкала 0–100: alpha 0.2..1 по индексу.
                color = cs.primary
                    .withValues(alpha: 0.2 + 0.8 * (index / 100).clamp(0.0, 1.0));
              }
              return Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          ),
      ]));
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Календарь самочувствия'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Row(children: [for (final c in cells) c]),
            const SizedBox(height: 6),
            Text(
              tr('Серый — нет данных; светлее → ярче — ниже → выше индекс.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Мини-график одной шкалы: X — дата (окно 30 дней от start), Y — 1..5.
/// Линия рвётся, если между соседними записями больше 3 дней.
class _ScaleSparkPainter extends CustomPainter {
  _ScaleSparkPainter({
    required this.points,
    required this.start,
    required this.color,
    required this.grid,
  });

  final List<_ScalePoint> points;
  final DateTime start;
  final Color color;
  final Color grid;

  static const _days = 30;

  @override
  void paint(Canvas canvas, Size size) {
    const padV = 6.0;
    final h = size.height - padV * 2;
    double xOf(DateTime d) =>
        (d.difference(start).inDays + 0.5) / _days * size.width;
    double yOf(double v) => padV + (5 - v) / 4 * h;

    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = grid.withValues(alpha: 0.5);
    for (final v in [1.0, 3.0, 5.0]) {
      canvas.drawLine(
          Offset(0, yOf(v)), Offset(size.width, yOf(v)), gridPaint);
    }

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = color;
    final dotPaint = Paint()..color = color;

    final sorted = [...points]..sort((a, b) => a.day.compareTo(b.day));
    Path? path;
    DateTime? prev;
    for (final p in sorted) {
      final gap = prev == null ? null : p.day.difference(prev).inDays;
      if (path == null || (gap != null && gap > 3)) {
        if (path != null) canvas.drawPath(path, linePaint);
        path = Path()..moveTo(xOf(p.day), yOf(p.value));
      } else {
        path.lineTo(xOf(p.day), yOf(p.value));
      }
      canvas.drawCircle(Offset(xOf(p.day), yOf(p.value)), 2.2, dotPaint);
      prev = p.day;
    }
    if (path != null) canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _ScaleSparkPainter old) =>
      !identical(old.points, points) ||
      old.start != start ||
      old.color != color ||
      old.grid != grid;
}

/// Линия композитного индекса 0–100 по дням (как мини-графики, разрыв > 3 дней)
/// плюс 7-дневное скользящее среднее (соединяется только по соседним дням —
/// где в окне меньше 4 полных дней, линия рвётся).
class _IndexLinePainter extends CustomPainter {
  _IndexLinePainter({
    required this.daily,
    required this.average,
    required this.start,
    required this.color,
    required this.averageColor,
    required this.grid,
  });

  final List<_ScalePoint> daily;
  final List<_ScalePoint> average;
  final DateTime start;
  final Color color;
  final Color averageColor;
  final Color grid;

  static const _days = 30;

  @override
  void paint(Canvas canvas, Size size) {
    const padV = 6.0;
    final h = size.height - padV * 2;
    double xOf(DateTime d) =>
        (d.difference(start).inDays + 0.5) / _days * size.width;
    double yOf(double v) => padV + (100 - v) / 100 * h;

    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = grid.withValues(alpha: 0.5);
    for (final v in [0.0, 50.0, 100.0]) {
      canvas.drawLine(
          Offset(0, yOf(v)), Offset(size.width, yOf(v)), gridPaint);
    }

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = color;
    final dotPaint = Paint()..color = color;

    final sorted = [...daily]..sort((a, b) => a.day.compareTo(b.day));
    Path? path;
    DateTime? prev;
    for (final p in sorted) {
      final gap = prev == null ? null : p.day.difference(prev).inDays;
      if (path == null || (gap != null && gap > 3)) {
        if (path != null) canvas.drawPath(path, linePaint);
        path = Path()..moveTo(xOf(p.day), yOf(p.value));
      } else {
        path.lineTo(xOf(p.day), yOf(p.value));
      }
      canvas.drawCircle(Offset(xOf(p.day), yOf(p.value)), 2.2, dotPaint);
      prev = p.day;
    }
    if (path != null) canvas.drawPath(path, linePaint);

    final avgPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = averageColor;
    final sortedAvg = [...average]..sort((a, b) => a.day.compareTo(b.day));
    Path? avgPath;
    DateTime? prevAvg;
    for (final p in sortedAvg) {
      final gap = prevAvg == null ? null : p.day.difference(prevAvg).inDays;
      if (avgPath == null || (gap != null && gap > 1)) {
        if (avgPath != null) canvas.drawPath(avgPath, avgPaint);
        avgPath = Path()..moveTo(xOf(p.day), yOf(p.value));
      } else {
        avgPath.lineTo(xOf(p.day), yOf(p.value));
      }
      prevAvg = p.day;
    }
    if (avgPath != null) canvas.drawPath(avgPath, avgPaint);
  }

  @override
  bool shouldRepaint(covariant _IndexLinePainter old) =>
      !identical(old.daily, daily) ||
      !identical(old.average, average) ||
      old.start != start ||
      old.color != color ||
      old.averageColor != averageColor ||
      old.grid != grid;
}

/// План Синего (фаза 2, п. 1.2): радар профиля самочувствия — две серии,
/// «сейчас» (среднее за последние 7 дней) и «предыдущие 7 дней».
/// Справочно, не диагноз: это самоотчёт пользователя.
class _WellbeingRadarCard extends StatelessWidget {
  final List<SelfReport> reports;
  final ThemeData theme;
  final ColorScheme cs;
  const _WellbeingRadarCard(
      {required this.reports, required this.theme, required this.cs});

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Средние по шкалам за период [from, to] (включительно): сначала среднее
  /// по дням с отчётами, затем по дням. Нормализация 0..1: стресс и боль
  /// инвертированы (6 − x), затем (x − 1) / 4. null, если дней с отчётами
  /// меньше minDays.
  static List<double>? _periodAverages(List<SelfReport> reports,
      DateTime from, DateTime to, int minDays) {
    final byDay = <DateTime, List<SelfReport>>{};
    for (final r in reports) {
      final d = _dayOf(r.date);
      if (d.isBefore(from) || d.isAfter(to)) continue;
      byDay.putIfAbsent(d, () => []).add(r);
    }
    if (byDay.length < minDays) return null;
    final result = <double>[];
    for (final k in SelfReport.scales) {
      var sum = 0.0;
      var n = 0;
      for (final dayReports in byDay.values) {
        var daySum = 0.0;
        var dayN = 0;
        for (final r in dayReports) {
          final v = r.values[k];
          if (v == null) continue;
          daySum += v;
          dayN++;
        }
        if (dayN == 0) continue;
        final dayAvg = daySum / dayN;
        final x =
            SelfReport.invertedScales.contains(k) ? 6 - dayAvg : dayAvg;
        sum += (x - 1) / 4;
        n++;
      }
      result.add(n == 0 ? 0 : sum / n);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final today = _dayOf(DateTime.now());
    final curFrom = DateTime(today.year, today.month, today.day - 6);
    final prevFrom = DateTime(today.year, today.month, today.day - 13);
    final prevTo = DateTime(today.year, today.month, today.day - 7);

    final current = _periodAverages(reports, curFrom, today, 3);
    final previous = _periodAverages(reports, prevFrom, prevTo, 3);
    final labels = [
      for (final k in SelfReport.scales) tr(SelfReport.scaleTitles[k] ?? k)
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Профиль самочувствия'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (current == null)
              Text(
                tr('Недостаточно данных для профиля — нужно минимум 3 дня с самочувствием.'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              )
            else ...[
              SizedBox(
                height: 240,
                width: double.infinity,
                child: CustomPaint(
                  painter: _WellbeingRadarPainter(
                    labels: labels,
                    current: current,
                    previous: previous,
                    color: cs.primary,
                    previousColor: cs.onSurfaceVariant,
                    grid: cs.outlineVariant,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 16, runSpacing: 6, children: [
                _legendItem(cs.primary, tr('сейчас (7 дней)')),
                if (previous != null)
                  _legendItem(
                      cs.onSurfaceVariant, tr('предыдущие 7 дней')),
              ]),
            ],
            const SizedBox(height: 6),
            Text(
              tr('Справочно, не диагноз. Это самоотчёт.'),
              style:
                  theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _legendItem(Color color, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label,
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant)),
        ],
      );
}

/// Радар профиля самочувствия: 7 осей (SelfReport.scales), значения 0..1
/// (стресс и боль инвертированы). Серия «сейчас» — cs.primary с заливкой,
/// «предыдущие 7 дней» — приглушённая линия cs.onSurfaceVariant.
class _WellbeingRadarPainter extends CustomPainter {
  _WellbeingRadarPainter({
    required this.labels,
    required this.current,
    required this.previous,
    required this.color,
    required this.previousColor,
    required this.grid,
  });

  final List<String> labels;
  final List<double> current;
  final List<double>? previous;
  final Color color;
  final Color previousColor;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = math.min(size.width, size.height) / 2 - 40;
    final n = labels.length;
    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = grid.withValues(alpha: 0.55);

    for (final f in [0.25, 0.5, 0.75, 1.0]) {
      canvas.drawCircle(c, r * f, gridPaint);
    }
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / n;
      canvas.drawLine(
          c, c + Offset(math.cos(a) * r, math.sin(a) * r), gridPaint);
    }

    Path seriesPath(List<double> series) {
      final path = Path();
      for (var i = 0; i < n; i++) {
        final a = -math.pi / 2 + i * 2 * math.pi / n;
        final v = series[i].clamp(0.04, 1.0).toDouble();
        final p = c + Offset(math.cos(a) * r * v, math.sin(a) * r * v);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      path.close();
      return path;
    }

    final prev = previous;
    if (prev != null && prev.length == n) {
      final path = seriesPath(prev);
      canvas.drawPath(
          path, Paint()..color = previousColor.withValues(alpha: 0.08));
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = previousColor.withValues(alpha: 0.5),
      );
    }
    final curPath = seriesPath(current);
    canvas.drawPath(curPath, Paint()..color = color.withValues(alpha: 0.2));
    canvas.drawPath(
      curPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );

    // Подписи осей по кругу.
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / n;
      final pos = c + Offset(math.cos(a) * (r + 22), math.sin(a) * (r + 18));
      final tp = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: TextStyle(
              color: previousColor.withValues(alpha: 0.85), fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _WellbeingRadarPainter old) =>
      old.labels != labels ||
      old.current != current ||
      old.previous != previous ||
      old.color != color ||
      old.previousColor != previousColor ||
      old.grid != grid;
}

/// План Синего (фаза 2, п. 1.5): сравнение с личной базовой линией —
/// «сейчас» (среднее за последние 7 дней) против «базы» (предыдущие 30 дней).
/// Стресс и боль инвертированы (6 − x): выше — лучше.
/// Справочно, не диагноз: это самоотчёт пользователя.
class _WellbeingBaselineCard extends StatelessWidget {
  final List<SelfReport> reports;
  final ThemeData theme;
  final ColorScheme cs;
  const _WellbeingBaselineCard(
      {required this.reports, required this.theme, required this.cs});

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Число дней с отчётами в окне [from, to] (включительно).
  static int _daysWithReports(
      List<SelfReport> reports, DateTime from, DateTime to) {
    final days = <DateTime>{};
    for (final r in reports) {
      final d = _dayOf(r.date);
      if (d.isBefore(from) || d.isAfter(to)) continue;
      days.add(d);
    }
    return days.length;
  }

  /// Среднее по шкале `key` по дням с отчётами в окне [from, to].
  /// Сначала усредняем внутри дня, затем по дням. null, если дней нет.
  static double? _scaleAverage(List<SelfReport> reports, String key,
      DateTime from, DateTime to) {
    final byDay = <DateTime, List<int>>{};
    for (final r in reports) {
      final d = _dayOf(r.date);
      if (d.isBefore(from) || d.isAfter(to)) continue;
      final v = r.values[key];
      if (v == null) continue;
      byDay.putIfAbsent(d, () => []).add(v);
    }
    if (byDay.isEmpty) return null;
    var sum = 0.0;
    for (final vals in byDay.values) {
      final dayAvg = vals.reduce((a, b) => a + b) / vals.length;
      sum += SelfReport.invertedScales.contains(key) ? 6 - dayAvg : dayAvg;
    }
    return sum / byDay.length;
  }

  @override
  Widget build(BuildContext context) {
    if (reports.isEmpty) return const SizedBox.shrink();

    final today = _dayOf(DateTime.now());
    final curFrom = DateTime(today.year, today.month, today.day - 6);
    final baseFrom = DateTime(today.year, today.month, today.day - 36);
    final baseTo = DateTime(today.year, today.month, today.day - 7);

    final baseDays = _daysWithReports(reports, baseFrom, baseTo);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Личная базовая линия (прошлые 30 дней)'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            if (baseDays < 7)
              Text(
                tr('Базовая линия появится после 7 дней наблюдений.'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              )
            else
              for (final k in SelfReport.scales)
                _scaleRow(k, curFrom, today, baseFrom, baseTo),
            const SizedBox(height: 6),
            Text(
              tr('Справочно, не диагноз. Это самоотчёт.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scaleRow(String key, DateTime curFrom, DateTime today,
      DateTime baseFrom, DateTime baseTo) {
    final current = _scaleAverage(reports, key, curFrom, today);
    final base = _scaleAverage(reports, key, baseFrom, baseTo);
    if (current == null || base == null) return const SizedBox.shrink();

    final delta = current - base;
    final isEqual = delta.abs() < 0.05;
    final color = isEqual
        ? cs.onSurfaceVariant
        : (delta > 0 ? cs.primary : cs.error);
    final deltaText = isEqual
        ? '='
        : '${delta > 0 ? '+' : ''}${delta.toStringAsFixed(1)}';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr(SelfReport.scaleTitles[key] ?? key),
                  style: theme.textTheme.labelMedium,
                ),
              ),
              Text(
                current.toStringAsFixed(1),
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(width: 8),
              Text(
                base.toStringAsFixed(1),
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 44,
                child: Text(
                  deltaText,
                  textAlign: TextAlign.right,
                  style: theme.textTheme.labelMedium?.copyWith(color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          _BaselineTrack(
            current: current,
            base: base,
            color: cs.primary,
            trackColor: cs.surfaceContainerHighest,
            baseColor: cs.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

/// Горизонтальная полоса шкалы 1..5: трек, кружок «сейчас» (cs.primary),
/// пунктирная вертикальная черта «базы».
class _BaselineTrack extends StatelessWidget {
  final double current;
  final double base;
  final Color color;
  final Color trackColor;
  final Color baseColor;
  const _BaselineTrack({
    required this.current,
    required this.base,
    required this.color,
    required this.trackColor,
    required this.baseColor,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 16,
      width: double.infinity,
      child: CustomPaint(
        painter: _BaselineTrackPainter(
          current: current,
          base: base,
          color: color,
          trackColor: trackColor,
          baseColor: baseColor,
        ),
      ),
    );
  }
}

class _BaselineTrackPainter extends CustomPainter {
  final double current;
  final double base;
  final Color color;
  final Color trackColor;
  final Color baseColor;
  _BaselineTrackPainter({
    required this.current,
    required this.base,
    required this.color,
    required this.trackColor,
    required this.baseColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const padH = 8.0;
    const trackHeight = 4.0;
    final y = size.height / 2;
    final trackRect = Rect.fromLTWH(
      padH,
      y - trackHeight / 2,
      size.width - padH * 2,
      trackHeight,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect, const Radius.circular(2)),
      Paint()..color = trackColor,
    );

    double xOf(double v) {
      final clamped = v.clamp(1.0, 5.0);
      return padH + (clamped - 1) / 4 * (size.width - padH * 2);
    }

    // Пунктирная вертикальная черта «базы».
    final baseX = xOf(base);
    final dashPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = baseColor;
    const dashHeight = 10.0;
    for (var dy = -dashHeight / 2; dy < dashHeight / 2; dy += 4) {
      canvas.drawLine(
        Offset(baseX, y + dy),
        Offset(baseX, y + dy + 2),
        dashPaint,
      );
    }

    // Кружок «сейчас».
    canvas.drawCircle(
      Offset(xOf(current), y),
      4,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _BaselineTrackPainter old) =>
      old.current != current ||
      old.base != base ||
      old.color != color ||
      old.trackColor != trackColor ||
      old.baseColor != baseColor;
}

/// План Синего: связи самочувствия с нагрузкой — коэффициент корреляции
/// Пирсона по дням, где есть и отчёт самочувствия, и тренировка.
/// Справочно: корреляция не означает причину, это не диагностика.
class _WellbeingCorrelationCard extends StatelessWidget {
  final List<SelfReport> reports;
  final List<FitnessWorkout> workouts;
  final ThemeData theme;
  final ColorScheme cs;
  const _WellbeingCorrelationCard({
    required this.reports,
    required this.workouts,
    required this.theme,
    required this.cs,
  });

  /// Минимум пар дней, при котором показываем коэффициент.
  static const minPairs = 14;
  /// |r| от которого связь считается заметной.
  static const noticeThreshold = 0.3;

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Коэффициент Пирсона; null, если одна из переменных константна.
  static double? _pearson(List<double> xs, List<double> ys) {
    final n = xs.length;
    if (n < 2) return null;
    var sx = 0.0;
    var sy = 0.0;
    for (var i = 0; i < n; i++) {
      sx += xs[i];
      sy += ys[i];
    }
    final mx = sx / n;
    final my = sy / n;
    var sxy = 0.0;
    var sxx = 0.0;
    var syy = 0.0;
    for (var i = 0; i < n; i++) {
      final dx = xs[i] - mx;
      final dy = ys[i] - my;
      sxy += dx * dy;
      sxx += dx * dx;
      syy += dy * dy;
    }
    if (sxx == 0 || syy == 0) return null;
    return sxy / math.sqrt(sxx * syy);
  }

  @override
  Widget build(BuildContext context) {
    // День → отчёт (последний за день wins) и суммарная нагрузка дня.
    final reportByDay = <DateTime, SelfReport>{};
    for (final r in reports) {
      reportByDay[_dayOf(r.date)] = r;
    }
    final setsByDay = <DateTime, int>{};
    final minutesByDay = <DateTime, int>{};
    for (final w in workouts) {
      final d = _dayOf(w.occurredAt);
      setsByDay.update(d, (v) => v + w.sets, ifAbsent: () => w.sets);
      final m = w.durationMin;
      if (m != null) {
        minutesByDay.update(d, (v) => v + m, ifAbsent: () => m);
      }
    }
    final loadDays = <DateTime>{...setsByDay.keys, ...minutesByDay.keys};
    final sharedDays = reportByDay.keys.where(loadDays.contains).length;

    // Пара «шкала × нагрузка» по дням, где есть и отчёт, и нагрузка.
    (String, double?, int) pair(
        String label, String scaleKey, Map<DateTime, int> loadByDay,
        {bool invert = false}) {
      final xs = <double>[];
      final ys = <double>[];
      for (final e in reportByDay.entries) {
        final load = loadByDay[e.key];
        if (load == null) continue;
        final v = e.value.values[scaleKey]!;
        xs.add((invert ? 6 - v : v).toDouble());
        ys.add(load.toDouble());
      }
      return (label, _pearson(xs, ys), xs.length);
    }

    final pairs = [
      pair(tr('Энергия × Подходы'), 'energy', setsByDay),
      pair(tr('Энергия × Минуты'), 'energy', minutesByDay),
      pair(tr('Сон × Подходы'), 'sleep', setsByDay),
      // Боль инвертирована (6 − x): «Без боли», выше — лучше.
      pair(tr('Без боли × Подходы'), 'pain', setsByDay, invert: true),
    ];
    // Показываем только пары с n >= 14 и непостоянными переменными.
    final shown = [
      for (final p in pairs)
        if (p.$2 != null && p.$3 >= minPairs) p
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Связи самочувствия с нагрузкой'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (shown.isEmpty)
              Text(
                tr('Мало данных для связей: нужно 14 дней с отчётом самочувствия и тренировкой (сейчас {n}).',
                    {'n': sharedDays}),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              )
            else
              for (final p in shown) _correlationRow(p.$1, p.$2!, p.$3),
            const SizedBox(height: 6),
            Text(
              tr('Коэффициент Пирсона по дням с отчётом и тренировкой. «Без боли» = 6 − боль, выше — лучше.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 2),
            Text(
              tr('Корреляция не означает причину. Не для диагностики. Справочно.'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _correlationRow(String label, double r, int n) {
    final noticeable = r.abs() >= noticeThreshold;
    final conclusion =
        noticeable ? tr('связь заметна') : tr('связи не видно');
    final color = noticeable ? cs.primary : cs.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: Text(label, style: theme.textTheme.labelMedium),
        ),
        SizedBox(
          width: 62,
          child: Text('r ${r.toStringAsFixed(2)}',
              textAlign: TextAlign.right,
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: cs.onSurfaceVariant)),
        ),
        SizedBox(
          width: 42,
          child: Text('n $n',
              textAlign: TextAlign.right,
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: cs.onSurfaceVariant)),
        ),
        SizedBox(
          width: 108,
          child: Text(conclusion,
              textAlign: TextAlign.right,
              style: theme.textTheme.labelMedium?.copyWith(color: color)),
        ),
      ]),
    );
  }
}
