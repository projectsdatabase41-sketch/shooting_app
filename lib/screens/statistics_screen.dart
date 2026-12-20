import '../widgets/statistics_selection.dart';
import 'package:flutter/material.dart';
import '../widgets/stats_blocks.dart';
import '../widgets/ai_gate.dart';
import '../logic/ai_context.dart' show AiScope;
import 'ai_chat_screen.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../logic/shot_analytics.dart';
import '../logic/series_layout.dart';
import '../models/exercise.dart';
import '../models/shot.dart';
import '../models/target_face.dart';
import '../models/training_session.dart';
import '../state/app_data_store.dart';
import '../widgets/analytics_panel.dart';
import '../widgets/empty_state.dart';
import '../widgets/glass_pill.dart';
import '../widgets/finals_stats_card.dart';
import '../widgets/sql_metrics_card.dart';
import '../i18n/i18n.dart';

/// Вкладка "Статистика" — разбор стрельбы на четырёх срезах
/// (по запросу пользователя: «мало данных, лучше вывести по нескольким
/// графикам: общий, за все тренировки, за упражнения, за конкретную
/// тренировку, за конкретную серию»):
///
/// 1. **Все тренировки** — сводка по всей истории.
/// 2. **Упражнение** — только тренировки выбранного упражнения.
/// 3. **Тренировка** — одна тренировка.
/// 4. **Серия** — одна серия внутри выбранной тренировки.
///
/// Сами графики живут в `AnalyticsPanel` и на всех срезах одни и те же —
/// этот экран только выбирает СПИСОК ВЫСТРЕЛОВ и подписи. Тот же блок
/// открывается с экрана мишени по кнопке "График", поэтому "статистика
/// тренировки" в приложении ровно одна, а не две разные.
class StatisticsScreen extends StatefulWidget {
  /// Выбор «чьи данные» (общий для тренера-спортсмена), показывается над срезами.
  final Widget? top;
  const StatisticsScreen({super.key, this.top});

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

enum _Scope { all, exercise, session, finals }

class _StatisticsScreenState extends State<StatisticsScreen> {
  _Scope _scope = _Scope.all;
  String? _exerciseId;
  String? _sessionId;

  /// Фильтр по упражнению ВНУТРИ среза «Тренировка» — сужает список в
  /// выпадающем меню «Тренировка», чтобы не листать все тренировки
  /// подряд (решение пользователя). `null` — без фильтра, все
  /// тренировки, как было раньше.
  String? _sessionExerciseFilterId;

  /// `null` — все серии выбранной тренировки.
  int? _seriesNo;

  /// Окно по датам для срезов «Всё» и «Упражнение». `null` — без
  /// ограничения. Дни, а не «месяц/квартал»: у стрелка тренировки
  /// считаются днями, и «за 30 дней» понятнее, чем «за месяц», когда
  /// месяц начался вчера.
  int? _periodDays;

  static const List<int> _periods = [5, 15, 30, 90];

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppDataStore>();

    // В срезы берём тренировки, где есть хотя бы один выстрел: пустая
    // тренировка не даёт ни одного показателя, а в выпадающем списке
    // только мешает.
    final sessions = store.sessions.where((s) => s.shots.isNotEmpty).toList();

    final theme = Theme.of(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final header = GlassHeader(
      title: Text(tr('Статистика'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
      actions: [
        GlassCircleButton(icon: const Icon(Icons.tune), tooltip: tr('Блоки статистики'), onTap: () => showStatsBlocksSheet(context)),
      ],
    );

    if (sessions.isEmpty) {
      return Scaffold(
        extendBodyBehindAppBar: true,
        appBar: header,
        body: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: topInset + GlassHeader.height),
          children: [
            if (widget.top != null) Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), child: widget.top!),
            EmptyState(
              icon: Icons.insights_outlined,
              text: tr('Статистика появится после первых записанных выстрелов'),
            ),
          ],
        ),
      );
    }

    final selection = _resolveSelection(store, sessions);
    final finals = _scope == _Scope.finals;

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: header,
      body: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, topInset + GlassHeader.height + 8, 16, 40),
        children: [
          if (widget.top != null) ...[widget.top!, const SizedBox(height: 12)],
          _scopeSelector(),
          const SizedBox(height: 12),
          ..._scopePickers(store, sessions),
          const SizedBox(height: 4),
          SqlMetricsCard(db: store.db),
          if (!finals)
            AnalyticsPanel(
            shots: selection.shots,
            face: selection.face,
            dynamics: selection.dynamics,
            showSeries: selection.showSeries,
            mixedFacesNote: selection.mixedFacesNote,
            // Срез «Тренировка» (и серия внутри неё) — единственный, где карточка
            // «По месяцам» в обзоре бессмысленна: смотрим одну тренировку
            // (отзыв владельца 22.11).
            sessionScoped: _scope == _Scope.session,
          ),
          if (finals)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(tr('Результаты соревнований: место и сумма по каждому финалу'),
                  style: theme.textTheme.bodySmall),
            ),
          FinalsStatsCard(db: store.db),
          if (aiModuleOn(context)) ...[
            const SizedBox(height: 16),
            SizedBox(height: 460, child: AiChatScreen(scope: AiScope.general, embedded: true)),
          ],
        ],
      ),
    );
  }

  /// Отзыв 19: вместо ряда из четырёх кнопок — один выпадающий список, как
  /// остальные фильтры статистики (упражнение, тренировка, период).
  Widget _scopeSelector() {
    return DropdownButtonFormField<_Scope>(
      initialValue: _scope,
      isExpanded: true,
      decoration: InputDecoration(labelText: tr('Что смотрим')),
      items: [
        DropdownMenuItem(value: _Scope.all, child: Text(tr('Все тренировки'))),
        DropdownMenuItem(value: _Scope.exercise, child: Text(tr('Упражнение'))),
        DropdownMenuItem(value: _Scope.session, child: Text(tr('Тренировка'))),
        DropdownMenuItem(value: _Scope.finals, child: Text(tr('Финалы'))),
      ],
      onChanged: (v) => setState(() {
        _scope = v ?? _Scope.all;
        _seriesNo = null;
      }),
    );
  }
  List<Widget> _scopePickers(AppDataStore store, List<TrainingSession> sessions) {
    final df = DateFormat('dd.MM.yyyy HH:mm');

    switch (_scope) {
      case _Scope.finals:
        return [_periodSelector(), const SizedBox(height: 12)];
      case _Scope.all:
        return [_periodSelector(), const SizedBox(height: 12)];

      case _Scope.exercise:
        final ids = sessions.map((s) => s.exerciseId).toSet();
        final exercises = store.exercises.where((e) => ids.contains(e.id)).toList();
        if (exercises.isEmpty) return [_periodSelector(), const SizedBox(height: 12)];
        return [
          DropdownButtonFormField<String>(
            initialValue: _currentExerciseId(exercises),
            // isExpanded — иначе длинное название упражнения не
            // укладывается в ширину поля и Flutter рисует полосатую
            // плашку переполнения поверх макета.
            isExpanded: true,
            decoration: InputDecoration(labelText: tr('Упражнение')),
            items: [
              for (final e in exercises)
                DropdownMenuItem(value: e.id, child: Text(e.label, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _exerciseId = v),
          ),
          const SizedBox(height: 12),
          _periodSelector(),
          const SizedBox(height: 12),
        ];

      case _Scope.session:
        // Фильтр по упражнению — только чтобы сузить список ниже, не
        // самостоятельный срез (решение пользователя, пункт 11).
        final exerciseIds = sessions.map((s) => s.exerciseId).toSet();
        final exercisesForFilter = store.exercises.where((e) => exerciseIds.contains(e.id)).toList();
        final sessionsFiltered = _sessionsForExerciseFilter(sessions);
        final currentId = _currentSessionId(sessionsFiltered);
        final current = sessionsFiltered.firstWhere((s) => s.id == currentId);
        // Серии — по раскладке упражнения (описание серий + число выстрелов),
        // а не по сохранённому seriesNo: пристрелка не серия, а после правки
        // выстрелов сохранённый номер мог разойтись с раскладкой.
        final canonical = _canonicalShots(store, current);
        final seriesNos = canonical.map((s) => s.seriesNo).toSet().toList()..sort();
        return [
          if (exercisesForFilter.length > 1) ...[
            DropdownButtonFormField<String?>(
              initialValue: _sessionExerciseFilterId,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('Упражнение (фильтр)')),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(tr('Все упражнения'))),
                for (final e in exercisesForFilter)
                  DropdownMenuItem(value: e.id, child: Text(e.label, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() {
                _sessionExerciseFilterId = v;
                _sessionId = null;
                _seriesNo = null;
              }),
            ),
            const SizedBox(height: 12),
          ],
          DropdownButtonFormField<String>(
            initialValue: currentId,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr('Тренировка')),
            items: [
              for (final s in sessionsFiltered)
                DropdownMenuItem(
                  value: s.id,
                  child: Text(
                    '${store.exerciseFor(s)?.label ?? tr('Без упражнения')} · '
                    '${s.startedAt == null ? '—' : df.format(s.startedAt!)}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => setState(() {
              _sessionId = v;
              _seriesNo = null;
            }),
          ),
          const SizedBox(height: 12),
          if (seriesNos.length > 1) ...[
            DropdownButtonFormField<int>(
              initialValue: seriesNos.contains(_seriesNo) ? _seriesNo : null,
              decoration: InputDecoration(labelText: tr('Серия')),
              items: [
                DropdownMenuItem<int>(value: null, child: Text(tr('Все серии'))),
                for (final n in seriesNos) DropdownMenuItem(value: n, child: Text(tr('Серия {n}', {'n': n}))),
              ],
              onChanged: (v) => setState(() => _seriesNo = v),
            ),
            const SizedBox(height: 12),
          ],
        ];
    }
  }

  /// Кнопки периода: 5 / 15 / 30 / 90 дней и «всё».
  Widget _periodSelector() {
    return Wrap(
      spacing: 8,
      children: [
        ChoiceChip(
          label: Text(tr('Всё время')),
          selected: _periodDays == null,
          onSelected: (_) => setState(() => _periodDays = null),
        ),
        for (final d in _periods)
          ChoiceChip(
            label: Text(tr('{d} дн.', {'d': d})),
            selected: _periodDays == d,
            onSelected: (_) => setState(() => _periodDays = d),
          ),
      ],
    );
  }

  /// Отсекает тренировки старше выбранного периода.
  ///
  /// Тренировки без даты старта не выбрасываем: у них нет времени, по
  /// которому судить, а молча терять записи хуже, чем показать лишнюю.
  List<TrainingSession> _inPeriod(List<TrainingSession> sessions) {
    final days = _periodDays;
    if (days == null) return sessions;
    final from = DateTime.now().subtract(Duration(days: days));
    return sessions.where((s) => s.startedAt == null || s.startedAt!.isAfter(from)).toList();
  }

  String? _currentExerciseId(List<Exercise> available) {
    if (available.isEmpty) return null;
    final id = _exerciseId;
    if (id != null && available.any((e) => e.id == id)) return id;
    return available.first.id;
  }

  String _currentSessionId(List<TrainingSession> sessions) {
    final id = _sessionId;
    if (id != null && sessions.any((s) => s.id == id)) return id;
    return sessions.last.id;
  }

  /// Тренировки, сузженные фильтром по упражнению (см.
  /// `_sessionExerciseFilterId`) — используется и списком в выпадающем
  /// меню, и подбором текущей тренировки, чтобы оба места видели один и
  /// тот же список. Пустой результат фильтра откатывается к полному
  /// списку — потерять все тренировки разом из-за фильтра хуже, чем
  /// показать что-то не то.
  List<TrainingSession> _sessionsForExerciseFilter(List<TrainingSession> sessions) {
    final exId = _sessionExerciseFilterId;
    if (exId == null) return sessions;
    final filtered = sessions.where((s) => s.exerciseId == exId).toList();
    return filtered.isEmpty ? sessions : filtered;
  }

  /// Зачётные выстрелы тренировки с номерами серий по раскладке упражнения
  /// (описание серий + число выстрелов). Упражнение удалено — остаётся
  /// прежняя группировка по сохранённому номеру серии.
  List<Shot> _canonicalShots(AppDataStore store, TrainingSession s) {
    final ex = store.exerciseFor(s);
    return ex == null ? s.countingShots : shotsWithCountingSeries(ex, s.shots);
  }

  /// Собирает выстрелы и подписи выбранного среза.
  StatisticsSelection _resolveSelection(AppDataStore store, List<TrainingSession> sessions) {
    switch (_scope) {
      case _Scope.finals:
        // Срез финалов не строит динамику выстрелов — панель скрыта.
        return _sessionsSelection(const [],
            title: tr('Финалы'), subtitle: '');
      case _Scope.all:
        return _sessionsSelection(
          _inPeriod(sessions),
          title: tr('Динамика тренировок'),
          subtitle: tr('Сумма очков за тренировку'),
        );

      case _Scope.exercise:
        final ids = sessions.map((s) => s.exerciseId).toSet();
        final exercises = store.exercises.where((e) => ids.contains(e.id)).toList();
        final exId = _currentExerciseId(exercises);
        final filtered = sessions.where((s) => s.exerciseId == exId).toList();
        return _sessionsSelection(
          _inPeriod(filtered.isEmpty ? sessions : filtered),
          title: tr('Динамика по упражнению'),
          subtitle: tr('Сумма очков за тренировку'),
        );

      case _Scope.session:
        final sessionsFiltered = _sessionsForExerciseFilter(sessions);
        final session = sessionsFiltered.firstWhere((s) => s.id == _currentSessionId(sessionsFiltered));
        final face = TargetFace.byCode(session.targetFaceCode);
        final all = _canonicalShots(store, session);
        final shots = _seriesNo == null ? all : all.where((s) => s.seriesNo == _seriesNo).toList();
        return StatisticsSelection(
          shots: shots,
          face: face,
          showSeries: _seriesNo == null,
          dynamics: shots.isEmpty
              ? null
              : [
                  AnalyticsDynamics(
                    title: _seriesNo == null ? tr('Динамика выстрелов') : tr('Динамика серии {seriesNo}', {'seriesNo': _seriesNo}),
                    subtitle: '',
                    points: shots,
                    maxY: 10.9,
                  ),
                  // Накопленная сумма для мастера всегда уверенно
                  // ползёт вверх, и провал в ней не виден вовсе.
                  // Скользящее среднее по пяти выстрелам проседает
                  // сразу — ради этого график и нужен.
                  _movingAverage(shots),
                ],
        );
    }
  }

  /// Срез из нескольких тренировок: выстрелы всех тренировок вместе,
  /// динамика — сумма за каждую тренировку.
  StatisticsSelection _sessionsSelection(
    List<TrainingSession> sessions, {
    required String title,
    required String subtitle,
  }) {
    // В статистику идут ТОЛЬКО зачётные выстрелы: пристрелка
    // записывается и видна на мишени, но результатом не является.
    final shots = [for (final s in sessions) ...s.countingShots];
    final faceCodes = sessions.map((s) => s.targetFaceCode).toSet();
    final face = TargetFace.byCode(sessions.isEmpty ? '' : sessions.last.targetFaceCode);

    // Последние 20 тренировок — на большем числе точек подписи по оси X
    // всё равно сливаются, а прокрутка графика в текущем painter'е не
    // предусмотрена.
    final lastSessions = sessions.length <= 20 ? sessions : sessions.sublist(sessions.length - 20);
    final totals = [
      for (var i = 0; i < lastSessions.length; i++)
        Shot(
          id: 'stat_$i',
          shotNumber: i + 1,
          seriesNo: 1,
          xMm: 0,
          yMm: 0,
          score: lastSessions[i].totalScore,
          time: lastSessions[i].startedAt ?? DateTime.now(),
        ),
    ];
    final maxTotal = totals.isEmpty
        ? 0.0
        : totals.map((s) => s.score).reduce((a, b) => a > b ? a : b);

    // Подписи по X — даты тренировок. Порядковый номер под точкой
    // («1», «2»…) не говорит ничего: точка здесь не выстрел, а целая
    // тренировка, и важно, КОГДА она была.
    final labelFormat = DateFormat('dd.MM.yy');
    final dateLabels = [
      for (final t in lastSessions)
        t.startedAt == null ? '—' : labelFormat.format(t.startedAt!),
    ];

    return StatisticsSelection(
      shots: shots,
      face: face,
      showSeries: false,
      mixedFacesNote: faceCodes.length > 1
          ? tr('В срез попали разные мишени ({length}), поэтому СТП, кучность и разброс по часам не показаны: миллиметры на мишени 10 м и 50 м несопоставимы. Выберите одно упражнение или одну тренировку — там эти графики будут.', {'length': faceCodes.length})
          : null,
      dynamics: totals.isEmpty
          ? null
          : [
              AnalyticsDynamics(
                title: title,
                subtitle: subtitle,
                points: totals,
                maxY: niceMax(maxTotal),
                xLabels: dateLabels,
                verticalXLabels: true,
              ),
              ..._sessionModes(context.read<AppDataStore>(), lastSessions, dateLabels),
            ],
    );
  }

  /// Дополнительные режимы графика по тренировкам.
  ///
  /// Пользователь просил переключать по нажатию «сумма, общий результат,
  /// средний выстрел, минимальная серия и что-нибудь ещё». Сумма — это
  /// первый режим, он собран выше; здесь остальные.
  ///
  /// Все точки — синтетические `Shot`: `ScoreGraphPainter` принимает
  /// список выстрелов, а координаты ему не нужны, он рисует только
  /// `score`.
  List<AnalyticsDynamics> _sessionModes(
      AppDataStore store, List<TrainingSession> sessions, List<String> labels) {
    Shot point(int i, double value, DateTime? when) => Shot(
          id: 'mode_$i',
          shotNumber: i + 1,
          seriesNo: 1,
          xMm: 0,
          yMm: 0,
          score: value,
          time: when ?? DateTime.now(),
        );

    final averages = <Shot>[];
    final worstSeries = <Shot>[];
    final bestSeries = <Shot>[];
    // Отзыв 16: средний выстрел каждой серии по порядку (для графика серий).
    final seriesAverages = <Shot>[];

    // Тренировки без выстрелов в ряд не попадают, поэтому подписи
    // нельзя взять целиком: они бы разъехались с точками. Индекс
    // тренировки хранится в shotNumber (см. point()).
    List<String> labelsFor(List<Shot> row) => [
          for (final p in row)
            p.shotNumber - 1 < labels.length ? labels[p.shotNumber - 1] : '—',
        ];

    double avgOf(List<Shot> row) =>
        row.isEmpty ? 0 : row.fold<double>(0, (a, sh) => a + sh.score) / row.length;

    for (var i = 0; i < sessions.length; i++) {
      final s = sessions[i];
      if (s.shots.isEmpty) continue;
      final ex = store.exerciseFor(s);
      // Только зачётные выстрелы; у упражнения с описанием серий номера
      // серий берутся из раскладки «описание + число выстрелов», а не из
      // сохранённого seriesNo (пристрелка серией не считается).
      final counting = _canonicalShots(store, s);
      if (counting.isEmpty) continue;
      averages.add(point(i, avgOf(counting), s.startedAt));

      final List<List<Shot>> groups;
      if (ex != null) {
        groups = countingSeriesOf(ex, s.shots);
      } else {
        final by = <int, List<Shot>>{};
        for (final sh in s.countingShots) {
          by.putIfAbsent(sh.seriesNo, () => []).add(sh);
        }
        groups = [for (final k in by.keys.toList()..sort()) by[k]!];
      }
      if (groups.isEmpty) continue;
      for (final g in groups) {
        seriesAverages.add(point(seriesAverages.length, avgOf(g), s.startedAt));
      }
      // Сравниваем серии по СУММЕ, но рисуем средний выстрел: серии
      // бывают неполными (тренировку прервали), и неполная серия по
      // сумме всегда «худшая», хотя стреляли в ней хорошо.
      var lo = avgOf(groups.first);
      var hi = lo;
      for (final g in groups) {
        final a = avgOf(g);
        if (a < lo) lo = a;
        if (a > hi) hi = a;
      }
      worstSeries.add(point(i, lo, s.startedAt));
      bestSeries.add(point(i, hi, s.startedAt));
    }

    return [
      // Отзыв 16: вместо «результата по сериям» — средний выстрел серии по
      // всем сериям подряд. Старые серии тусклее, последняя — ярче: видно,
      // куда двигается форма.
      if (seriesAverages.isNotEmpty) ...[
        AnalyticsDynamics(
          title: tr('Средний выстрел по сериям'),
          subtitle: tr('Все серии подряд: старые тусклее, последняя ярче'),
          points: seriesAverages,
          maxY: 10.9,
          xLabels: [for (var i = 0; i < seriesAverages.length; i++) '${i + 1}'],
          labelLast: 8,
          fadeAge: true,
        ),
      ],
      if (averages.isNotEmpty)
        AnalyticsDynamics(
          title: tr('Средний выстрел'),
          subtitle: tr('Средний результат за тренировку'),
          points: averages,
          maxY: 10.9,
          xLabels: labelsFor(averages),
          verticalXLabels: true,
        ),
      if (worstSeries.isNotEmpty)
        AnalyticsDynamics(
          title: tr('Худшая серия'),
          subtitle: tr('Средний выстрел в самой слабой серии тренировки'),
          points: worstSeries,
          maxY: 10.9,
          xLabels: labelsFor(worstSeries),
          verticalXLabels: true,
        ),
      if (bestSeries.isNotEmpty)
        AnalyticsDynamics(
          title: tr('Лучшая серия'),
          subtitle: tr('Средний выстрел в лучшей серии тренировки'),
          points: bestSeries,
          maxY: 10.9,
          xLabels: labelsFor(bestSeries),
          verticalXLabels: true,
        ),
    ];
  }

  /// Скользящее среднее по окну из [_window] выстрелов.
  ///
  /// Раньше здесь была сумма нарастающим итогом. Для стрелка уровня
  /// мастера она бесполезна: линия монотонно лезет вверх, и провал в
  /// ней различить нельзя — сумма после плохого выстрела всё равно
  /// больше, чем до него. Скользящее среднее отвечает на другой вопрос:
  /// «как я стрелял ВОТ СЕЙЧАС», и один разрыв роняет его сразу и
  /// заметно.
  ///
  /// Окно в пять выстрелов — компромисс: по трём линия дёргается почти
  /// как сами выстрелы, по десяти сглаживает так, что провал
  /// размазывается на всю серию.
  static const int _window = 5;

  static AnalyticsDynamics _movingAverage(List<Shot> shots) {
    final points = <Shot>[];
    for (var i = 0; i < shots.length; i++) {
      final from = i - _window + 1 < 0 ? 0 : i - _window + 1;
      var sum = 0.0;
      for (var j = from; j <= i; j++) {
        sum += shots[j].score;
      }
      points.add(Shot(
        id: 'avg_$i',
        shotNumber: shots[i].shotNumber,
        seriesNo: shots[i].seriesNo,
        xMm: 0,
        yMm: 0,
        score: sum / (i - from + 1),
        time: shots[i].time,
      ));
    }
    return AnalyticsDynamics(
      title: tr('Средний по последним {window}', {'window': _window}),
      subtitle: tr('Скользящее среднее — провал виден сразу'),
      points: points,
      maxY: 10.9,
    );
  }
}
