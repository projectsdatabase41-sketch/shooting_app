import '../../../widgets/glass_route.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/app_backdrop.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show kIsWeb, visibleForTesting, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';

import '../../../finals/voice_packs.dart';
import '../../../finals/announcer.dart';
import '../../../finals/voice_texts.dart';
import '../../../voice/voice_control.dart';
import '../../../voice/voice_grammar.dart';
import '../../../services/voice_pack_store.dart';
import '../widgets/finals_caption.dart';
import '../../../finals/second_ticker.dart';
import '../../../finals/round_label.dart';
import '../../../finals/final_engine.dart';
import '../../../finals/final_run.dart';
import '../../../finals/bot.dart';
import '../../../finals/champions_service.dart';
import '../../../finals/finals_repository.dart';
import '../logic/final_comparison.dart';
import '../../../finals/plausibility.dart';
import '../../../services/chat_auth_service.dart';
import '../../../services/user_profile.dart';
import '../../../services/supabase_auth_service.dart';
import 'package:provider/provider.dart';
import '../../../i18n/i18n.dart';
import '../../../logic/scoring.dart';
import '../../../models/target_color_scheme.dart';
import '../../../models/target_face.dart';
import '../../../painters/target_painter.dart';
import '../../../state/app_data_store.dart';
import '../../../widgets/athlete_coach_chat.dart';
import '../../../widgets/glass_pill.dart';
import '../../../widgets/sius_panel.dart';
import 'package:printing/printing.dart';
import '../../../report/final_report_pdf.dart';
import '../../../logic/save_file.dart';

/// Ход финала. Личный монитор (по умолчанию): мишень спортсмена и список
/// только СВОИХ выстрелов по сериям — мишени соперников с основного экрана
/// убраны (отзыв 23.11 №2: «дать личные выстрелы списком, это личная
/// установка»). Кнопка «Табло» в шапке переключает на экран для зрителей:
/// таблица всех участников с миниатюрами мишеней (отзыв 23.11 №1: «общее
/// табло»). В горизонтальном режиме на широком экране мишень слева, список
/// выстрелов или табло справа (отзыв 23.11 №3: «горизонтальный режим
/// проработать»).
class FinalRunScreen extends StatefulWidget {
  final FinalRunController controller;
  final AppDataStore store;
  final bool custom; // «свой финал» — не публикуется

  /// Экран открыт заново для финала, снятого с паузы (отзыв 26 №3):
  /// стартовать не с «Готов», а сразу продолжать.
  final bool resumed;
  const FinalRunScreen({super.key, required this.controller, required this.store, this.custom = false, this.resumed = false});

  @override
  State<FinalRunScreen> createState() => _FinalRunScreenState();
}

class _FinalRunScreenState extends State<FinalRunScreen> {
  SecondTicker? _timer;
  final List<Offset> _sightingMarks = []; // мм, пристрелка не идёт в зачёт
  bool _saved = false;

  // Визуальная команда («Заряжай», «Старт», «Стоп»): крупный текст по центру
  // экрана ~1.4 с при смене фазы (отзыв 31 №3).
  String? _commandText;
  Timer? _commandTimer;
  bool _lastAnnouncing = false;

  // Отзыв 23.11 №1: вид «Табло» для зрителей вместо бывшей таблицы на свайпе.
  bool _board = false;

  /// Финал не стартует сам: часы пойдут после кнопки «Начать финал».
  bool _started = false;
  RunPhase? _lastPhase;
  late final bool _voice = FinalsPrefs.voice(widget.store.db);
  final _tracker = AnnounceTracker();
  final _phaseVoice = PhaseAnnouncer();

  FinalRunController get c => widget.controller;

  /// Зум мишени, переживающий поворот экрана (отзыв 0ecf7a6c).
  final ValueNotifier<double> _padScale = ValueNotifier<double>(1);

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    _lastPhase = c.phase;
    _lastAnnouncing = c.announcing;
    // Продолжение отложенного финала: таймер и команды уже идут, кнопку
    // «Готов» второй раз не показываем.
    _started = widget.resumed;
    _timer = SecondTicker(c.tick)..start();
    // Гибкая озвучка (запрос 17.11): пока идёт финал, фразы диктора
    // досоздаются в фоне — к моменту объявления результата они уже на
    // устройстве, и ждать синтеза посреди серии не приходится. Уже готовые
    // записи не пересоздаются, поэтому повторные финалы почти бесплатны.
    unawaited(VoicePacks.ensureAll(widget.store.db));
    // Отзыв 35: основной голос диктора — готовые записи; если пакет языка
    // ещё не скачан, докачиваем его в фоне перед финалом.
    if (VoicePackStore.engineOf(widget.store.db) == VoicePackStore.enginePackage) {
      unawaited(VoicePackStore.prepareForFinals());
    }
    VoiceControl.instance.register(this, {
      VoiceAction.finalReady: (i) {
        if (_started) return tr('Финал уже идёт');
        _begin();
        return tr('Начинаем');
      },
    });
  }

  void _onChange() {
    if (!mounted) return;
    if (_lastPhase != c.phase) {
      final prevPhase = _lastPhase;
      final leftTest = _lastPhase == RunPhase.test;
      final leftSighting = _lastPhase == RunPhase.sighting;
      if (leftTest || leftSighting) {
        _sightingMarks.clear();
      }
      if (leftTest) _started = c.phase != RunPhase.test;
      _lastPhase = c.phase;
      _flashCommand(_commandForTransition(prevPhase, c.phase));
    }
    // Конец комментария диктора внутри фазы loading — пора команды «Заряжай».
    if (_lastAnnouncing != c.announcing) {
      _lastAnnouncing = c.announcing;
      if (!c.announcing && c.phase == RunPhase.loading) {
        _flashCommand(tr('Заряжай'));
      }
    }
    if (c.phase == RunPhase.finished && !_saved) {
      _saved = true;
      _timer?.cancel();
      final rec = c.toRecord()..['custom'] = widget.custom;
      FinalComparison.ofRecord(widget.store.sessions, rec, exercises: widget.store.exercises).writeTo(rec);
      FinalsRepository(widget.store.db).save(rec);
      Future.microtask(() {
        if (mounted) {
          Navigator.of(context).pushReplacement(MaterialPageRoute(
              builder: (_) => FinalResultScreen(record: rec)));
        }
      });
      return;
    }
    if (_voice && _started) {
      final cmd = _phaseVoice.update(c.phase.name, secondsLeft: c.secondsLeft, announcing: c.announcing);
      if (cmd != null) FinalsAnnouncer.say(widget.store.db, cmd, refs: _phaseVoice.lastRef == null ? null : [_phaseVoice.lastRef!]);
      final text = _tracker.update(
        [for (final r in c.live) AnnounceRow(r.c.name, r.total, r.c.active, isMe: r.c.id == c.userId)],
        announcing: c.announcing,
        // После пристрелки зачётных выстрелов ещё нет — объявляем участников,
        // а не места (все с нулём).
        lineup: c.shots.isEmpty,
      );
      if (text != null) FinalsAnnouncer.say(widget.store.db, text, refs: _tracker.lastRefs);
    }
    setState(() {});
  }

  @override
  void dispose() {
    VoiceControl.instance.unregister(this);
    FinalsAnnouncer.stop();
    _timer?.cancel();
    _commandTimer?.cancel();
    _padScale.dispose();
    c.removeListener(_onChange);
    super.dispose();
  }

  /// «Готов»: только теперь идёт отсчёт — начинается пристрелка (5 минут), звучит «Пристрелка», затем команды.
  void _begin() {
    if (_started) return;
    // Тестовые выстрелы не переходят в пристрелку — стираем их при
    // приглашении (отзыв 30.11).
    _sightingMarks.clear();
    if (c.phase == RunPhase.test) c.invite();
    c.clearPreparationShots();
    setState(() => _started = true);
    _timer ??= SecondTicker(c.tick)..start();
  }

  String _banner() {
    if (c.phase == RunPhase.test) {
      return tr('Тестовые выстрелы: попробуйте интерфейс, в зачёт не идут');
    }
    if (!_started) return tr('Подготовка: время не идёт');
    switch (c.phase) {
      case RunPhase.test:
        return tr('Тестовые выстрелы');
      case RunPhase.sighting:
        return tr('Подготовка и пристрелка');
      case RunPhase.loading:
        return c.announcing ? tr('Комментарий диктора') : tr('Заряжай… старт через {n} с', {'n': c.secondsLeft});
      case RunPhase.finished:
        return tr('Финал окончен');
      case RunPhase.grace:
        return c.awaitingResult ? tr('Укажите результат выстрела') : tr('Стоп! Отметьте выстрел');
      case RunPhase.shooting:
        final l = c.roundLabel;
        if (l == 'shootoff') return tr('Перестрелка');
        if (l == 'open') return tr('С колена и лёжа: 20 выстрелов');
        return finalRoundLabel(c.format.id, l);
    }
  }

  /// Визуальная команда по смене фазы (отзыв 31 №3): «Старт» при входе в
  /// стрельбу, «Стоп» при выходе из неё, «Заряжай» перед раундом,
  /// «Пристрелка» / «Финал окончен» — по входу в фазу.
  String? _commandForTransition(RunPhase? from, RunPhase to) {
    if (to == RunPhase.shooting) return tr('Старт');
    if (from == RunPhase.shooting) return tr('Стоп');
    if (to == RunPhase.loading) return c.announcing ? null : tr('Заряжай');
    if (to == RunPhase.sighting) return tr('Пристрелка');
    if (to == RunPhase.finished) return tr('Финал окончен');
    return null;
  }

  /// Показать крупную команду по центру экрана на ~1.4 с (отзыв 31 №3).
  void _flashCommand(String? text) {
    _commandTimer?.cancel();
    if (text == null || text.isEmpty) return;
    _commandText = text;
    _commandTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _commandText = null);
    });
  }

  /// Крупная визуальная команда («Заряжай», «Старт», «Стоп») по центру
  /// экрана: fade+scale через AnimatedSwitcher. Обёрнута в IgnorePointer
  /// снаружи — баннер не перехватывает касания по мишени и кнопкам.
  Widget _commandBanner() {
    final text = _commandText;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.75, end: 1).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutBack)),
          child: child,
        ),
      ),
      child: text == null
          ? const SizedBox.shrink(key: ValueKey<String>('hide'))
          : Center(
              key: ValueKey<String>(text),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 36,
                      ),
                ),
              ),
            ),
    );
  }

  String _time() {
    if (!_started) return '';
    final s = switch (c.phase) {
      RunPhase.shooting => (c.roundLimit - c.roundSeconds).clamp(0, 9999),
      _ => c.secondsLeft.clamp(0, 9999),
    };
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  /// Общее время упражнения для панели «как SIUS»: с начала «Готов»,
  /// включая пристрелку (циферблат финала идёт и там — только команды нет).
  String _totalTime() {
    if (!_started) return '0:00';
    final sightElapsed =
        c.phase == RunPhase.sighting ? c.format.sightingSeconds - c.secondsLeft : 0;
    final s = (c.clock + sightElapsed).clamp(0, 9999);
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  /// Номер серии (с 1) по сквозному номеру выстрела [no] (с 1); 0 —
  /// выстрел сверх всех серий формата (одиночные на выбывание). Границы —
  /// те же, что в списке выстрелов ([_FinalShotList]).
  int _seriesOfShotNo(int no) {
    final limits = c.format.seriesShots;
    var s = 1;
    var acc = 0;
    while (s <= limits.length && acc + limits[s - 1] <= no - 1) {
      acc += limits[s - 1];
      s++;
    }
    return s <= limits.length ? s : 0;
  }

  /// Панель «как SIUS» с живыми данными личного монитора (владелец 24.11):
  /// список своих выстрелов, суммы серий, последний выстрел крупно, время и
  /// обратный отсчёт раунда. В пристрелке — режим «последние 5» и MPI.
  Widget _siusPanel() {
    final limits = c.format.seriesShots;
    final rows = <SiusShotRow>[];
    if (c.phase == RunPhase.sighting) {
      // Пристрелка (в зачёт не идёт): строки «P» и подсчёт последних пяти.
      for (var i = 0; i < _sightingMarks.length; i++) {
        final m = _sightingMarks[i];
        rows.add(SiusShotRow(
          number: i + 1,
          series: 1,
          score: scoreForPoint(m.dx, m.dy, c.face),
          point: m,
          sighting: true,
        ));
      }
    } else {
      // Зачётные выстрелы движка плюс отмеченные в текущем раунде — тот же
      // набор, что в списке личного монитора, чтобы цифры совпадали.
      final closed = [for (final s in c.shots) if (s.who == c.userId && !s.shootOff) s];
      var no = 0;
      for (final s in closed) {
        no = s.index + 1;
        rows.add(SiusShotRow(
          number: no,
          series: _seriesOfShotNo(no),
          score: s.score,
          point: Offset(s.x, s.y),
        ));
      }
      for (var i = 0; i < c.staged.length; i++) {
        final s = c.staged[i];
        rows.add(SiusShotRow(
          number: closed.length + i + 1,
          series: _seriesOfShotNo(closed.length + i + 1),
          score: scoreForPoint(s.x, s.y, c.face),
          point: Offset(s.x, s.y),
        ));
      }
    }
    // Подпись серии только в серийных раундах: одиночные и перестрелка вне серий.
    final seriesLabel =
        !c.inShootOff && c.roundIndex < limits.length && c.roundIndex >= 0 && c.phase != RunPhase.sighting
            ? tr('Серия {n} из {m}', {'n': c.roundIndex + 1, 'm': limits.length})
            : null;
    final countdown = _time();
    return SiusPanel(
      face: c.face,
      shots: rows,
      title: c.face.name,
      seriesLabel: seriesLabel,
      timeText: _totalTime(),
      countdownText: countdown.isEmpty ? null : countdown,
      seriesShots: limits,
      lastFiveMode: c.phase == RunPhase.sighting,
    );
  }

  bool get _canPlace =>
      c.phase == RunPhase.test ||
      c.phase == RunPhase.sighting ||
      c.userCanShoot;

  void _onShot(Offset mm) {
    if (c.phase == RunPhase.test || c.phase == RunPhase.sighting) {
      setState(() => _sightingMarks.add(mm));
    } else {
      c.submitUserShot(mm.dx, mm.dy);
    }
  }

  void _undo() {
    if (c.phase == RunPhase.test || c.phase == RunPhase.sighting) {
      if (_sightingMarks.isNotEmpty) setState(() => _sightingMarks.removeLast());
    } else {
      c.undoUserShot();
    }
  }

  List<Offset> get _myMarks =>
      (c.phase == RunPhase.test || c.phase == RunPhase.sighting)
          ? _sightingMarks
          : [for (final s in c.staged) Offset(s.x, s.y)];

  /// Чат с тренером на паузе финала (отзыв 26 №9: «чат только с тренером при
  /// нажатой паузе»). Открывается только когда финал стоит на паузе; на время
  /// чата пауза становится долгой, чтобы время не пошло через 120 с само.
  Future<void> _openCoachChat() async {
    if (!c.paused) return;
    c.holdPause();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (ctx) => Scaffold(
        extendBodyBehindAppBar: true,
        appBar: GlassHeader(
          title: Text(
            tr('Чат с тренером'),
            style: Theme.of(ctx)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        body: const AthleteCoachChat(),
      ),
    ));
  }

  /// Статистика пристрелки (отзыв 26 №9: «в пристрелке видеть свои выстрелы…
  /// статистику»). Список своих пристрелочных выстрелов со значением; любой
  /// можно удалить, касание по мишени рядом с отметкой — перетащить её.
  Future<void> _showSightingStats(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final theme = Theme.of(ctx);
        final scores = [
          for (final m in _sightingMarks) scoreForPoint(m.dx, m.dy, c.face),
        ];
        final avg = scores.isEmpty
            ? 0.0
            : scores.fold<double>(0, (a, b) => a + b) / scores.length;
        final best = scores.isEmpty ? 0.0 : scores.reduce(math.max);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(tr('Пристрелка'), style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                tr('{n} выстр. · средний {a} · лучший {b}', {
                  'n': _sightingMarks.length,
                  'a': avg.toStringAsFixed(1),
                  'b': best.toStringAsFixed(1),
                }),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 4),
              Text(
                tr('Касание по мишени рядом с отметкой — перетащить её. Корзина — удалить выстрел.'),
                style: theme.textTheme.labelSmall,
              ),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(shrinkWrap: true, children: [
                  for (var i = 0; i < _sightingMarks.length; i++)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Text('P${i + 1}'),
                      title: Text(formatScore(scores[i], c.face)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: tr('Удалить выстрел'),
                        onPressed: () {
                          if (i < _sightingMarks.length) {
                            setState(() => _sightingMarks.removeAt(i));
                            setSheet(() {});
                          }
                        },
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(tr('Закрыть')),
              ),
            ]),
          ),
        );
      }),
    );
  }

  Future<bool> _confirmLeave() async {
    // Выход — это пауза, а не бросок финала (отзыв 26 №3): время и боты
    // встают, пауза не расходует лимит ISSF, результат остаётся в памяти и
    // финал можно продолжить с экрана настроек формата.
    c.pause(counted: false, long: true);
    final leave = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Выйти из финала?')),
        content: Text(tr('Финал встанет на паузу — его можно будет продолжить с того же места '
            'кнопкой «Продолжить финал» на экране формата. Пока приложение открыто, результат не теряется.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Остаться'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Выйти'))),
        ],
      ),
    );
    if (leave != true) c.resume();
    return leave == true;
  }

  /// Покинуть экран финала, поставив его на паузу (продолжить можно позже).
  Future<void> _leave() async {
    if (await _confirmLeave()) {
      _saved = true;
      _timer?.cancel();
      if (c.phase != RunPhase.finished) {
        suspendedFinals[c.format.id] = SuspendedFinal(c, custom: widget.custom);
      }
      if (mounted) Navigator.of(context).pop();
    }
  }

  /// Отзыв 30: «назад» сохраняет финал с возможностью вернуться, а КРЕСТИК —
  /// завершает финал (закрывает без сохранения и без «Продолжить финал»).
  Future<void> _finish() async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Завершить финал?')),
        content: Text(tr(
            'Финал закроется. Незавершённый результат не сохранится, и продолжить его будет нельзя.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Остаться'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Завершить'))),
        ],
      ),
    );
    if (ok != true) return;
    suspendedFinals.remove(c.format.id);
    _saved = true;
    _timer?.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _leave();
      },
      child: Scaffold(
        extendBodyBehindAppBar: true,
        // Отзыв 23fb17fd: в горизонтали шапку убираем — она отнимает высоту
        // у мишени; управление переезжает в строку действий внизу.
        appBar: MediaQuery.orientationOf(context) == Orientation.landscape
            ? null
            : GlassHeader(
          // «Назад»: с табло — на личный монитор, оттуда — выход из финала.
          leading: IconButton(
            tooltip: tr('Назад'),
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (_board) {
                setState(() => _board = false);
              } else {
                _leave();
              }
            },
          ),
          title: Row(children: [
            Expanded(
                child: Text(_banner(),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
            Text(_time(),
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
          actions: [
            // Отзыв 23.11 №1/№2: переключатель «личный монитор / табло для зрителей»
            // вместо бывшей таблицы на свайпе.
            IconButton(
              tooltip: _board ? tr('Мой экран') : tr('Табло зрителей'),
              icon: Icon(_board ? Icons.person : Icons.tv),
              onPressed: () => setState(() => _board = !_board),
            ),
            // Удержание паузы — долгая (судьинская) пауза до «Продолжить»:
            // отзывы 7c58a3e2 и 4013c8db (в т.ч. при исчерпанном лимите).
            GestureDetector(
              onLongPress: c.paused ? null : () => c.pause(long: true),
              child: IconButton(
                tooltip: c.paused
                    ? tr('Продолжить')
                    : tr('Пауза (удержать — долгая пауза)'),
                icon: Icon(c.paused
                    ? Icons.play_arrow
                    : (c.longPaused ? Icons.pause_circle : Icons.pause)),
                onPressed: c.paused ? c.resume : c.pause,
              ),
            ),
            IconButton(
              tooltip: tr('Завершить финал'),
              icon: const Icon(Icons.close),
              onPressed: _finish,
            ),
          ],
        ),
        // Отзыв 23.11 №1/№2: личный монитор по умолчанию, табло — по кнопке в шапке.
        // В горизонтальном режиме на широком экране (отзыв 23.11 №3) мишень
        // остаётся слева, а справа — список выстрелов либо табло.
        // Плотный фон (отзыв 26.11: «фиолетовая маска финала»): тема могла
        // задать полупрозрачный цвет фона, и обои просвечивали через весь
        // экран. На финале фон непрозрачный, как в тренировке.
        body: ColoredBox(
          color: theme.colorScheme.surface,
          child: Stack(children: [
            LayoutBuilder(builder: (ctx, box) {
              final mq = MediaQuery.of(ctx);
              final wide = mq.orientation == Orientation.landscape && box.maxWidth >= 700;
              return _body(ctx, wide: wide);
            }),
            // Визуальная команда поверх экрана; IgnorePointer — не мешает
            // касаниям по мишени и кнопкам (отзыв 31 №3).
            Positioned.fill(child: IgnorePointer(child: _commandBanner())),
            // Отзыв 35: подпись того, что говорит диктор (текст на экране).
            const FinalsCaption(),
          ]),
        ),
      ),
    );
  }

  /// Одна мишень спортсмена со своими наложениями (подпись пристрелки, пауза).
  Widget _padArea(BuildContext context, {bool showZoomButtons = true}) {
    final theme = Theme.of(context);
    final sighting = c.phase == RunPhase.sighting;
    final marks = _myMarks;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
      child: Stack(children: [
        Positioned.fill(
          child: ShotPad(
            face: c.face,
            marks: marks,
            enabled: _canPlace && !c.paused,
            // Мишень прикована центром: двумя пальцами не сдвинуть, меняется
            // только масштаб (отзыв 18.11: «сделать как в тренировках»).
            lockCenter: true,
            // Лупа при удержании вела себя одинаково; PAGE больше нет, поэтому
            // свайп-блокировка не нужна — слушатель остаётся, но пустой.
            onHold: (_) {},
            onShot: _onShot,
            sighting: sighting,
            showZoomButtons: showZoomButtons,
            scaleNotifier: _padScale,
            // Отзыв 26 №9: свои выстрелы в пристрелке можно передвигать.
            editableMarks: sighting && !c.paused,
            onMoveMark: (i, mm) {
              if (c.phase != RunPhase.sighting) return;
              if (i < 0 || i >= _sightingMarks.length) return;
              setState(() => _sightingMarks[i] = mm);
            },
          ),
        ),
        // Отзыв 26 №20: плашку «Пристрелка» на мишени убрали — пристрелку
        // показывает сам жёлтый уголок (TargetPainter._paintSightingCorner,
        // увеличен в 2 раза). Раньше здесь оставалась подпись.
        if (c.paused)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black54,
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(tr('Пауза'), style: theme.textTheme.headlineMedium?.copyWith(color: Colors.white)),
                  // Остаток времени паузы и сообщение о лимитах (ISSF 2026: 2 паузы по 120 с).
                  if (c.pauseSecondsLeft != null)
                    Text(tr('До автопродолжения: {n} с', {'n': c.pauseSecondsLeft}),
                        style: theme.textTheme.titleSmall?.copyWith(color: Colors.white)),
                  if (c.pauseNotice != null)
                    Text(c.pauseNotice!, textAlign: TextAlign.center, style: theme.textTheme.titleSmall?.copyWith(color: Colors.white)),
                  // Отзыв 26 №9: пока финал на паузе — можно спросить тренера.
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    onPressed: _openCoachChat,
                    icon: const Icon(Icons.support_agent, size: 18),
                    label: Text(tr('Чат с тренером')),
                  ),
                ]),
              ),
            ),
          ),
        // Пауза отклонена (лимит пауз исчерпан): показываем, пока время идёт.
        if (!c.paused && c.pauseNotice != null)
          Positioned(
            bottom: 4,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(8)),
                child: Text(c.pauseNotice!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Colors.white)),
              ),
            ),
          ),
      ]),
    );
  }

  /// Строка статуса и кнопки («Готов», «Промах», «Назад» и т. д.).
  /// В широкой раскладке кнопки переносятся [Wrap'ом] — ширины не хватает.
  Widget _actionRow(BuildContext context, {required bool wide}) {
    final testing = c.phase == RunPhase.test;
    final sighting = c.phase == RunPhase.sighting;
    final marks = _myMarks;
    final status = Text(
      testing
          ? tr('Тестовые выстрелы: в зачёт не идут, при приглашении исчезнут')
          : sighting
          ? (_started
              ? tr('Пристрелка: выстрелы не идут в зачёт')
              : tr('Освойтесь с мишенью — выстрелы не идут в зачёт. Время и команды начнутся после «Готов»'))
          : c.userCanShoot
              ? tr('Осталось выстрелов: {n}', {'n': c.userShotsLeft})
              // Значения выстрелов переехали в список на мониторе (отзыв 23.11 №2),
              // поэтому дубль строкой больше не показываем.
              : (c.user.active ? tr('Ждите команды') : tr('Вы выбыли — боты продолжают')),
      style: Theme.of(context).textTheme.bodyMedium,
      maxLines: wide ? 2 : 3,
      overflow: TextOverflow.ellipsis,
    );
    final buttons = <Widget>[
      if (testing) FilledButton(onPressed: _begin, child: Text(tr('Приглашение'))),
      if (sighting && !_started) FilledButton(onPressed: _begin, child: Text(tr('Готов'))),
      if (sighting && _started && _sightingMarks.isNotEmpty)
        TextButton.icon(
          onPressed: () => _showSightingStats(context),
          icon: const Icon(Icons.query_stats, size: 18),
          label: Text(tr('Пристрелка: {n}', {'n': _sightingMarks.length})),
        ),
      if (sighting && _started) TextButton(onPressed: c.skipSighting, child: Text(tr('Пропустить пристрелку'))),
      if (!c.user.active && c.phase != RunPhase.finished)
        TextButton(onPressed: c.fastForward, child: Text(tr('Завершить результат'))),
      if (c.awaitingResult) FilledButton.tonal(onPressed: () => c.markMiss(c.userId), child: Text(tr('Промах'))),
      TextButton.icon(
        onPressed: marks.isEmpty ? null : _undo,
        icon: const Icon(Icons.undo),
        label: Text(tr('Назад')),
      ),
      // В горизонтали шапки нет: переключатель табло, пауза и выход живут
      // здесь, левым блоком (отзывы 23fb17fd, 66ae8063).
      if (wide) ...[
        IconButton(
          tooltip: _board ? tr('Мой экран') : tr('Табло зрителей'),
          icon: Icon(_board ? Icons.person : Icons.tv),
          onPressed: () => setState(() => _board = !_board),
        ),
        GestureDetector(
          onLongPress: c.paused ? null : () => c.pause(long: true),
          child: IconButton(
            tooltip: c.paused ? tr('Продолжить') : tr('Пауза'),
            icon: Icon(c.paused ? Icons.play_arrow : Icons.pause),
            onPressed: c.paused ? c.resume : c.pause,
          ),
        ),
        IconButton(
          tooltip: tr('Завершить финал'),
          icon: const Icon(Icons.close),
          onPressed: _finish,
        ),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
      // Wrap вместо Row: на любой ширине кнопки переезжают на новую строку,
      // а не вылезают за экран (отзыв 23.11 №3, «переполнений быть не должно»).
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          SizedBox(width: wide ? 300 : double.infinity, child: status),
          ...buttons,
        ],
      ),
    );
  }

  /// Круглые кнопки управления для горизонтали — слева, там же, где +/− зума
  /// (отзыв владельца 26.11: «кнопки что снизу … расположить слева … стиль
  /// круглых кнопок как кнопка назад»).
  Widget _wideRail(BuildContext context) {
    final testing = c.phase == RunPhase.test;
    final sighting = c.phase == RunPhase.sighting;
    final marks = _myMarks;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (testing)
          GlassCircleButton(
            icon: const BoldIcon(Icons.campaign_outlined),
            tooltip: tr('Приглашение'),
            onTap: _begin,
          ),
        if (sighting && !_started)
          GlassCircleButton(
            icon: const BoldIcon(Icons.check),
            tooltip: tr('Готов'),
            onTap: _begin,
          ),
        if (sighting && _started && _sightingMarks.isNotEmpty)
          GlassCircleButton(
            icon: const BoldIcon(Icons.query_stats),
            tooltip: tr('Статистика пристрелки'),
            onTap: () => _showSightingStats(context),
          ),
        if (sighting && _started)
          GlassCircleButton(
            icon: const BoldIcon(Icons.skip_next),
            tooltip: tr('Пропустить пристрелку'),
            onTap: c.skipSighting,
          ),
        if (!c.user.active && c.phase != RunPhase.finished)
          GlassCircleButton(
            icon: const BoldIcon(Icons.done_all),
            tooltip: tr('Завершить результат'),
            onTap: c.fastForward,
          ),
        if (c.awaitingResult)
          GlassCircleButton(
            icon: const BoldIcon(Icons.close),
            tooltip: tr('Промах'),
            onTap: () => c.markMiss(c.userId),
          ),
        GlassCircleButton(
          icon: const BoldIcon(Icons.undo),
          tooltip: tr('Назад'),
          onTap: marks.isEmpty ? null : _undo,
        ),
        const SizedBox(height: 6),
        GlassCircleButton(
          icon: BoldIcon(_board ? Icons.person : Icons.tv),
          tooltip: _board ? tr('Мой экран') : tr('Табло зрителей'),
          onTap: () => setState(() => _board = !_board),
        ),
        GlassCircleButton(
          icon: BoldIcon(c.paused ? Icons.play_arrow : Icons.pause),
          tooltip: c.paused ? tr('Продолжить') : tr('Пауза'),
          onTap: c.paused ? c.resume : c.pause,
        ),
        GlassCircleButton(
          icon: const BoldIcon(Icons.close),
          tooltip: tr('Завершить финал'),
          onTap: _finish,
        ),
      ],
    );
  }

  Widget _body(BuildContext context, {required bool wide}) {
    final theme = Theme.of(context);
    // Отзыв 25.11 (4284f0c9, ca854964): между шапкой и мишенью был большой
    // пустой отступ — тело и так начинается под статус-баром, а шапка
    // стеклянная и висит поверх содержимого. Оставляем только дыхание 8 px.
    final top = MediaQuery.paddingOf(context).top + 8;
    final side = _board ? _BoardView(c: c) : _FinalShotList(c: c);
    if (wide && _board) {
      // Табло в горизонтали — без личной мишени: все мишени участников
      // должны умещаться на экране (отзыв 04.12). Кнопки — поверх табло,
      // иначе с табло нельзя вернуться на личный монитор (отзыв 26: «на
      // список всех перешёл, а обратно не могу»).
      return Stack(children: [
        Column(children: [SizedBox(height: top), Expanded(child: side)]),
        Positioned(right: 8, bottom: 8, child: _wideRail(context)),
      ]);
    }
    if (wide) {
      // Отзыв 23.11 №3: мишень слева, список выстрелов/табло справа.
      // Отзыв 32: кнопки — отдельной колонкой МЕЖДУ мишенью и правой
      // колонкой (раньше висели поверх неё и перекрывали контент).
      return Column(children: [
        SizedBox(height: top),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 6, child: _padArea(context, showZoomButtons: false)),
            SizedBox(
              width: 48,
              child: Center(
                child: SingleChildScrollView(child: _wideRail(context)),
              ),
            ),
            Expanded(
              flex: 4,
              child: _board
                  ? side
                  : Padding(
                      // Те же отступы, что у мишени рядом.
                      padding: const EdgeInsets.fromLTRB(0, 2, 8, 2),
                      child: _siusPanel(),
                    ),
            ),
          ]),
        ),
      ]);
    }
    if (_board) {
      // Табло вместо всего экрана: это отдельный вид для зрителей (отзыв №1).
      return Column(children: [SizedBox(height: top), Expanded(child: side)]);
    }
    // Личный монитор (портрет): мишень, затем список своих выстрелов.
    return Column(children: [
      SizedBox(height: top),
      Expanded(flex: 6, child: _padArea(context)),
      _actionRow(context, wide: false),
      Expanded(flex: 4, child: side),
      // Отзыв 32: имя и фамилия — мелко в нижнем углу, а не крупно над мишенью.
      Padding(
        padding: const EdgeInsets.fromLTRB(0, 2, 10, 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: Text(
                c.user.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    ]);
  }

}

/// Мишень спортсмена. Удержание пальца показывает над пальцем окошко-лупу с
/// увеличенной мишенью и пробоиной (как при выделении текста): палец двигается —
/// пробоина смещается; отпускание сохраняет выстрел.
class ShotPad extends StatefulWidget {
  final TargetFace face;
  final List<Offset> marks;
  final bool enabled;
  final ValueChanged<bool> onHold;
  final ValueChanged<Offset> onShot;

  /// Своя схема цветов мишени (режим концентрации); по умолчанию — обычная.
  final TargetColorScheme? colors;

  /// Мишень при зуме всегда по центру (режим концентрации): сдвиг двумя пальцами отключён.
  final bool lockCenter;

  /// Идёт пристрелка: на бумаге рисуется загнутый уголок, как на бланке.
  final bool sighting;
  /// Масштаб мишени живёт снаружи: при повороте экрана дерево перестраивается
  /// (широкая/узкая раскладка), состояние виджета уничтожается, а выбранный
  /// зум должен остаться (отзыв 0ecf7a6c).
  final ValueNotifier<double>? scaleNotifier;

  /// Показывать кнопки +/− над мишенью. В горизонтали они перекрывали
  /// левую колонку с управлением (фото владельца 26.11) — там выключены,
  /// зум остаётся щипком.
  final bool showZoomButtons;

  /// Можно перетаскивать уже поставленные отметки (пристрелка в финале,
  /// отзыв 26 №9: «изменить выстрелы»). Касание рядом с отметкой захватывает
  /// её; отпускание оставляет на новом месте.
  final bool editableMarks;
  final void Function(int index, Offset mm)? onMoveMark;
  const ShotPad({required this.face, required this.marks, required this.enabled, required this.onHold, required this.onShot, this.colors, this.lockCenter = false, this.sighting = false, this.scaleNotifier, this.showZoomButtons = true, this.editableMarks = false, this.onMoveMark});

  @override
  State<ShotPad> createState() => _ShotPadState();
}

class _ShotPadState extends State<ShotPad> {
  /// Кнопки зума нужны только на настольных платформах: на телефоне есть щипок,
  /// в вебе — ползунок справа (отзывы 13).
  bool get _desktopZoom {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  @override
  void initState() {
    super.initState();
    // Зум, выбранный до поворота экрана, восстанавливается из notifier.
    _scale = widget.scaleNotifier?.value ?? 1;
  }
  /// Увеличение лупы: шаг десятой доли занимает ~4,5 пикселя (мягче, чем
  /// раньше: сильное увеличение «убегало» из-под пальца).
  double get _zoom => (4.5 * widget.face.faceRadiusMm / (_stepMm * _loupe / 2)).clamp(3.0, 24.0);
  double get _stepMm {
    final st = widget.face.decimalStepMm;
    return st > 0 ? st : 1.0;
  }
  static const double _loupe = 190; // диаметр лупы, px
  static const double _gap = 125; // от пальца до центра лупы
  Offset? _finger; // px

  /// Зум мишени: масштаб (1…6) и сдвиг центра в пикселях. Один палец — лупа и выстрел; второй палец —
  /// лупа пропадает, щипок меняет масштаб; выстрела нет, пока не отпустят все пальцы и не будет нового одиночного касания.
  double _scale = 1;
  Offset _pan = Offset.zero;
  /// Для распознавания двойного тапа (сброс зума и центрирование мишени).
  DateTime? _lastTapAt;
  Offset? _lastTapPos;
  bool _suppressShot = false;
  /// Индекс перетаскиваемой отметки (пристрелка, отзыв 26 №9).
  int? _movingMark;
  final Map<int, Offset> _pointers = {};
  bool _zoomMode = false;
  double _zStartDist = 1, _zStartScale = 1;
  Offset _zStartPan = Offset.zero, _zStartFocal = Offset.zero;
  static const double _maxScale = 6;

  double _k(Size s) => s.shortestSide / 2 / widget.face.faceRadiusMm;

  /// Для тестов: текущий масштаб.
  @visibleForTesting
  double get debugScale => _scale;

  Offset _toMm(Offset p, Size s) {
    final k = _k(s) * _scale;
    return Offset((p.dx - s.width / 2 - _pan.dx) / k, -(p.dy - s.height / 2 - _pan.dy) / k);
  }

  Offset _clampPan(Offset p, Size s) {
    final lim = (_scale - 1) * s.shortestSide / 2;
    return Offset(p.dx.clamp(-lim, lim).toDouble(), p.dy.clamp(-lim, lim).toDouble());
  }

  void _setScale(double v, Size s) {
    setState(() {
      _scale = v.clamp(1.0, _maxScale).toDouble();
      widget.scaleNotifier?.value = _scale;
      _pan = _clampPan(_pan, s);
    });
  }

  void _pointerDown(PointerDownEvent e, Size s) {
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length >= 2) {
      // Появился второй палец: лупа пропадает, включается зум.
      // Заодно забываем прошлый тап — иначе первый одиночный тап после щипка
      // мог быть принят за двойной и съесть выстрел.
      _lastTapAt = null;
      _lastTapPos = null;
      final pts = _pointers.values.take(2).toList();
      _zoomMode = true;
      _zStartDist = math.max((pts[0] - pts[1]).distance, 1);
      _zStartScale = _scale;
      _zStartPan = _pan;
      _zStartFocal = (pts[0] + pts[1]) / 2;
      if (_finger != null) setState(() => _finger = null);
      widget.onHold(true);
      return;
    }
    if (_zoomMode) return; // остался один палец после зума: лупа не включается
    _down(e.localPosition, s);
  }

  void _pointerMove(PointerMoveEvent e, Size s) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    if (_zoomMode) {
      if (_pointers.length >= 2) {
        final pts = _pointers.values.take(2).toList();
        final dist = math.max((pts[0] - pts[1]).distance, 1);
        final focal = (pts[0] + pts[1]) / 2;
        final ns = (_zStartScale * dist / _zStartDist).clamp(1.0, _maxScale).toDouble();
        // Масштаб — относительно центра мишени (она остаётся по центру), а двумя пальцами её можно
        // подвинуть: сдвиг равен перемещению середины между пальцами. Панорама НЕ умножается на
        // масштаб — именно поэтому в тренировке мишень «само центрируется», а здесь уезжала
        // (отзыв 17.11 17:50 «надо скопировать механику с тренировок»).
        setState(() {
          _scale = ns;
          _pan = widget.lockCenter ? Offset.zero : _clampPan(_zStartPan + (focal - _zStartFocal), s);
        });
      }
      return;
    }
    if (_finger != null) setState(() => _finger = e.localPosition);
    final moving = _movingMark;
    if (moving != null) {
      // Ведём выбранную пристрелочную отметку за пальцем.
      widget.onMoveMark?.call(moving, _toMm(e.localPosition, s));
    }
  }

  void _pointerUp(PointerEvent e, Size s, {required bool cancel}) {
    _pointers.remove(e.pointer);
    if (_zoomMode) {
      if (_pointers.isEmpty) {
        _zoomMode = false; // всё отпущено: выстрела нет, лупа — только на новое одиночное касание
        widget.onHold(false);
      }
      return;
    }
    if (cancel) {
      _movingMark = null;
      setState(() => _finger = null);
      widget.onHold(false);
    } else if (_movingMark != null) {
      // Отпустили перетаскиваемую пристрелочную отметку — новый выстрел не ставим.
      _movingMark = null;
      setState(() => _finger = null);
      widget.onHold(false);
    } else {
      _up(s);
    }
  }

  void _down(Offset f, Size s) {
    if (!widget.enabled) return;
    // Двойной тап — вернуть мишень в центр и сбросить зум, как в тренировке
    // (отзыв 17.11 «мишень не само центрируется»). Распознаём сами, без
    // GestureDetector: его таймеры ломают widget-тесты и конфликтуют с Listener.
    final now = DateTime.now();
    final prevAt = _lastTapAt;
    final prevPos = _lastTapPos;
    if (prevAt != null &&
        prevPos != null &&
        (_scale > 1.01 || _pan != Offset.zero) &&
        now.difference(prevAt) < const Duration(milliseconds: 400) &&
        (f - prevPos).distance < 48) {
      _lastTapAt = null;
      _lastTapPos = null;
      _suppressShot = true;
      setState(() {
        _scale = 1;
        widget.scaleNotifier?.value = 1;
        _pan = Offset.zero;
      });
      return;
    }
    _lastTapAt = now;
    _lastTapPos = f;
    // Отзыв 26 №9: в пристрелке финала можно перетаскивать уже поставленные
    // отметки. Касание в пределах пары калибров от отметки — захват и
    // перемещение (вместо постановки новой).
    if (widget.editableMarks && widget.marks.isNotEmpty) {
      final mm = _toMm(f, s);
      var best = -1;
      var bestD = double.infinity;
      for (var i = 0; i < widget.marks.length; i++) {
        final d = (widget.marks[i] - mm).distance;
        if (d < bestD) {
          bestD = d;
          best = i;
        }
      }
      if (best >= 0 && bestD <= widget.face.caliberRadiusMm * 2.2) {
        _movingMark = best;
        setState(() => _finger = f);
        widget.onHold(true);
        return;
      }
    }
    setState(() => _finger = f);
    widget.onHold(true);
  }

  void _up(Size s) {
    if (_suppressShot) {
      // Это был второй тап двойного — выстрела нет.
      _suppressShot = false;
      setState(() => _finger = null);
      widget.onHold(false);
      return;
    }
    final f = _finger;
    if (f == null) return;
    final mm = _toMm(f, s);
    setState(() => _finger = null);
    widget.onHold(false);
    widget.onShot(mm);
  }

  /// Лупа над пальцем в координатах всего экрана (рисуется в слое Overlay поверх остальных окон).
  Widget? _buildLoupe(Offset? f, Size size, {required Offset origin, required Size screen, required double safeTop}) {
    Widget? loupe;
    if (f != null) {
        final mm = _toMm(f, size);
        final score = formatScore(scoreForPoint(mm.dx, mm.dy, widget.face), widget.face);
        // Лупа ВСЕГДА над пальцем и поверх всех окон (в верхнем слое экрана), не прыгает вниз:
        // у самого верха экрана просто упирается в его край.
        final g = origin + f;
    // Отзыв 22 (п.2): лупа следует за пальцем без прижатия к краям экрана —
    // может спокойно уходить за экран.
    final cx = g.dx;
    final cy = g.dy - _gap;
        final kz = _loupe / 2 * _zoom / widget.face.faceRadiusMm;
        final pan = Offset(-mm.dx * kz, mm.dy * kz); // точка выстрела — в центре лупы
        final lc = Offset(_loupe / 2, _loupe / 2) + pan;
        loupe = Positioned(
          left: cx - _loupe / 2,
          top: cy - _loupe / 2,
          width: _loupe,
          height: _loupe,
          child: IgnorePointer(
            child: Stack(clipBehavior: Clip.none, children: [
              DecoratedBox(
                // Тень лупы — объём вместо плоской наклейки.
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 22, spreadRadius: 1, offset: const Offset(0, 10)),
                  ],
                ),
                child: DecoratedBox(
                // Рамка рисуется ПОВЕРХ (foreground): иначе она сужает область
                // и центр мишени смещается на её толщину относительно перекрестия.
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 4),
                ),
                child: ClipOval(
                  child: Stack(children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: TargetPainter(
                          face: widget.face,
                          colors: widget.colors ?? TargetColorScheme.defaultScheme,
                          visibleShots: const [],
                          selectedShot: null,
                          currentSeriesNo: 1,
                          zoom: _zoom,
                          pan: pan,
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: CustomPaint(
                        // Отзыв 28 №5: в лупе не показываем уже поставленные
                        // выстрелы — она «смотрит сквозь» них, видны только
                        // габариты мишени и перекрестие-кандидат. На мишени
                        // выстрелы остаются как обычно.
                        painter: ShotMarkerPainter(const [],
                            k: kz, center: lc, finger: Offset(_loupe / 2, _loupe / 2), holeR: 2.25 * kz, lens: true),
                      ),
                    ),
                    // Блик и виньетка стекла.
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(-0.45, -0.55),
                            radius: 1.0,
                            colors: [Colors.white.withValues(alpha: 0.28), Colors.white.withValues(alpha: 0.0), Colors.black.withValues(alpha: 0.18)],
                            stops: const [0.0, 0.55, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: -30,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
                    child: Text(score, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                ),
              ),
            ]),
          ),
        );
    }
    return loupe;
  }

  OverlayEntry? _entry;
  Size _padSize = Size.zero;

  /// Показывает/прячет слой с лупой в зависимости от того, лежит ли палец на мишени.
  void _syncOverlay() {
    if (!mounted) return;
    if (_finger != null && _entry == null) {
      _entry = OverlayEntry(builder: (ctx) {
        final box = context.findRenderObject();
        if (box is! RenderBox || !box.attached) return const SizedBox.shrink();
        final mq = MediaQuery.of(ctx);
        // Координаты — в системе самого Overlay (он может быть уже окна:
        // на десктопе/вебе колонка ограничена 1100 px и центрирована).
        final overlayBox = Overlay.of(ctx).context.findRenderObject();
        final overlayOk = overlayBox is RenderBox && overlayBox.attached;
        final origin = overlayOk
            ? overlayBox.globalToLocal(box.localToGlobal(Offset.zero))
            : box.localToGlobal(Offset.zero);
        final screen = overlayOk ? overlayBox.size : mq.size;
        final loupe = _buildLoupe(_finger, _padSize, origin: origin, screen: screen, safeTop: mq.padding.top);
        return Positioned.fill(child: IgnorePointer(child: Stack(clipBehavior: Clip.none, children: [if (loupe != null) loupe])));
      });
      Overlay.of(context, rootOverlay: true).insert(_entry!);
    } else if (_finger == null && _entry != null) {
      _entry!.remove();
      _entry = null;
    } else {
      _entry?.markNeedsBuild();
    }
  }

  @override
  void dispose() {
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (ctx, box) {
      final size = Size(box.maxWidth, box.maxHeight);
      final k = _k(size);
      final f = _finger;
      _padSize = size;
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncOverlay());
      final center = Offset(size.width / 2, size.height / 2) + _pan;
      return Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(
          // Двойной тап распознаём сами в Listenere (см. _pointerDown/_pointerUp):
          // GestureDetector оставляет таймер и ломает widget-тесты.
          child: Listener(
            onPointerDown: (e) => _pointerDown(e, size),
            onPointerMove: (e) => _pointerMove(e, size),
            onPointerUp: (e) => _pointerUp(e, size, cancel: false),
            onPointerCancel: (e) => _pointerUp(e, size, cancel: true),
            child: ClipRect(
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: TargetPainter(
                      face: widget.face,
                      colors: widget.colors ?? TargetColorScheme.defaultScheme,
                      visibleShots: const [],
                      selectedShot: null,
                      currentSeriesNo: 1,
                      zoom: _scale,
                      pan: _pan,
                      sighting: widget.sighting,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: ShotMarkerPainter(widget.marks,
                        k: k * _scale,
                        center: center,
                        finger: f,
                        holeR: math.max(3.0, 2.25 * k * _scale),
                        labels: [for (final m in widget.marks) formatScore(scoreForPoint(m.dx, m.dy, widget.face), widget.face)]),
                  ),
                ),
              ]),
            ),
          ),
        ),
        // Кнопки зума — только на настольных платформах. Отзывы 13: на
        // Android они не нужны (есть щипок), в вебе — тоже (справа ползунок).
        if (widget.showZoomButtons && _desktopZoom)
        Positioned(
          left: 2,
          bottom: 2,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            IconButton.filledTonal(
              visualDensity: VisualDensity.compact,
              tooltip: tr('Приблизить'),
              onPressed: _scale >= _maxScale ? null : () => _setScale(_scale + 1, size),
              icon: const Icon(Icons.add),
            ),
            IconButton.filledTonal(
              visualDensity: VisualDensity.compact,
              tooltip: tr('Отдалить'),
              onPressed: _scale <= 1 ? null : () => _setScale(_scale - 1, size),
              icon: const Icon(Icons.remove),
            ),
          ]),
        ),
        // В вебе справа вертикальный ползунок зума; на телефоне зум — щипком двумя пальцами.
        if (kIsWeb)
        Positioned(
          right: 0,
          top: size.height * 0.15,
          bottom: size.height * 0.15,
          width: 36,
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(trackHeight: 3, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9)),
              child: Slider(min: 1, max: _maxScale, value: _scale, onChanged: (v) => _setScale(v, size)),
            ),
          ),
        ),
      ]);
    });
  }
}

/// Личный монитор: список СВОИХ выстрелов списком (отзыв 23.11 №2 — мишени
/// соперников с основного экрана убраны): «№ · значение» со стрелкой
/// направления, заголовок «Серия N» с суммой и «Итого» в конце — как на
/// экране тренировки. Перестрелочные выстрелы не показываются: в зачёт они
/// не идут.
class _FinalShotList extends StatelessWidget {
  final FinalRunController c;
  const _FinalShotList({required this.c});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // Зачётные выстрелы, уже ушедшие в движок, плюс отмеченные в текущем
    // раунде (в списке видны сразу, как только поставлены).
    final closed = [for (final s in c.shots) if (s.who == c.userId && !s.shootOff) s];
    final rows = <({int no, double score, Offset pt})>[
      for (final s in closed) (no: s.index + 1, score: s.score, pt: Offset(s.x, s.y)),
      for (var i = 0; i < c.staged.length; i++)
        (
          no: closed.length + i + 1,
          score: scoreForPoint(c.staged[i].x, c.staged[i].y, c.face),
          pt: Offset(c.staged[i].x, c.staged[i].y),
        ),
    ];
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        child: Text(
          tr('Зачётных выстрелов пока нет'),
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      );
    }

    // Группировка по сериям: границы серий берём из формата финала; выстрелы
    // сверх всех серий (одиночные на выбывание) — в общую группу в конце.
    final limits = c.format.seriesShots;
    final groups = <int, List<({int no, double score, Offset pt})>>{};
    for (final r in rows) {
      var s = 0;
      var acc = 0;
      while (s < limits.length && acc + limits[s] <= r.no - 1) {
        acc += limits[s];
        s++;
      }
      groups.putIfAbsent(s < limits.length ? s + 1 : -1, () => []).add(r);
    }
    final keys = groups.keys.map((k) => (k, k < 0 ? 1 << 30 : k)).toList()..sort((a, b) => a.$2.compareTo(b.$2));

    var totalTenths = 0.0;
    var totalWhole = 0;
    final blocks = <Widget>[];
    for (final (key, _) in keys) {
      final list = groups[key]!;
      var sum = 0.0;
      var whole = 0;
      for (final r in list) {
        sum += r.score;
        whole += r.score.floor();
      }
      totalTenths += sum;
      totalWhole += whole;
      blocks.add(Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 2, left: 12, right: 12),
        child: Row(children: [
          Text(
            key < 0 ? tr('Одиночные') : tr('Серия {n}', {'n': key}),
            style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          Text(
            tr('Сумма {tenths} / {whole}', {'tenths': sum.toStringAsFixed(1), 'whole': '$whole'}),
            style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
        ]),
      ));
      for (final r in list) {
        blocks.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 12),
          child: Row(children: [
            SizedBox(width: 28, child: Text('${r.no}', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
            SizedBox(
              width: 56,
              child: Text(
                formatScore(r.score, c.face),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            // Стрелка направления от центра: та же логика, что на тренировке
            // (отзыв 23.11 №11 — ось Y вверх, положительный X вправо).
            Builder(builder: (ctx) {
              final rDist = math.sqrt(r.pt.dx * r.pt.dx + r.pt.dy * r.pt.dy);
              if (rDist < 0.15) return const SizedBox(width: 16);
              return Transform.rotate(
                angle: math.atan2(r.pt.dx, r.pt.dy), // 0 — вверх, по часовой
                child: Icon(Icons.arrow_upward_rounded, size: 14, color: cs.onSurfaceVariant),
              );
            }),
          ]),
        ));
      }
    }
    blocks.add(Padding(
      padding: const EdgeInsets.only(top: 10, left: 12, right: 12),
      child: Row(children: [
        Text(tr('Итого'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const Spacer(),
        Text(
          '${totalTenths.toStringAsFixed(1)} / $totalWhole',
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
      ]),
    ));
    return ListView(children: blocks);
  }
}

/// Табло для зрителей (отзыв 23.11 №1 «общее табло»): таблица всех участников
/// — место, имя, отметка бота, результат в десятых и целых — и рядом миниатюра
/// мишени каждого. Данные берутся из живой таблицы контроллера, поэтому
/// обновляется само после каждого выстрела (экран пересобирается в _onChange).
/// Отзыв 34 №1: при смене мест строки больше не «трясутся» (crossfade разных
/// участников по одним слотам списка) — переезжающая строка плавно уезжает
/// со старого места на новое, слегка увеличиваясь (scale 1.05) с тенью.
class _BoardView extends StatefulWidget {
  final FinalRunController c;
  const _BoardView({required this.c});

  @override
  State<_BoardView> createState() => _BoardViewState();
}

class _BoardViewState extends State<_BoardView> {
  /// Измеренные высоты строк (с отступом) по id участника — из них
  /// считается, на сколько пикселей строка отъезжала со старого места.
  final Map<String, double> _heights = {};
  /// Порядок участников на прошлой сборке (id по индексам мест).
  List<String> _order = const [];

  /// Стартовое смещение переезжающей строки: oldDy - newDy (px), т.е. на
  /// сколько она отъезжала со старого места относительно нового. Считается
  /// по строкам, которые были ДО неё в одном порядке и после него в другом.
  double _shiftPx(String id, int oldIdx, int newIdx, List<String> newOrder) {
    final oldIndex = {for (var i = 0; i < _order.length; i++) _order[i]: i};
    var d = 0.0;
    for (var j = 0; j < newOrder.length; j++) {
      final other = newOrder[j];
      if (other == id) continue;
      final wasBefore =
          oldIndex.containsKey(other) && oldIndex[other]! < oldIdx;
      final isBefore = j < newIdx;
      if (wasBefore != isBefore) {
        d += (_heights[other] ?? 64) * (wasBefore ? 1 : -1);
      }
    }
    return d;
  }

  @override
  Widget build(BuildContext context) {
    // Запрос 30.11: на информационном табло места — по среднему результату.
    final rows = [...widget.c.live]..sort((a, b) => b.avg.compareTo(a.avg));
    final order = [for (final r in rows) r.c.id];
    final oldIndex = {for (var i = 0; i < _order.length; i++) _order[i]: i};
    final slots = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      final id = rows[i].c.id;
      final o = oldIndex[id];
      final moving = o != null && o != i;
      slots.add(_BoardRowSlot(
        key: ValueKey<String>(id),
        moving: moving,
        shift: moving ? _shiftPx(id, o, i, order) : 0,
        onHeight: (h) => _heights[id] = h,
        child: _BoardRow(c: widget.c, row: rows[i], index: i),
      ));
    }
    _order = order;
    return Column(children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          children: slots,
        ),
      ),
      _BoardTargets(c: widget.c),
    ]);
  }
}

/// Строка табло с анимацией переезда (отзыв 34 №1): когда участник меняет
/// место, его строка (ключ — id участника, поэтому состояние живёт с ним)
/// плавно уезжает со старого места на новое — slide по вертикали на время
/// ~0.4 с, с лёгким увеличением (scale 1.05) и тенью на время полёта.
class _BoardRowSlot extends StatefulWidget {
  /// Индекс строки изменился относительно прошлой сборки.
  final bool moving;
  /// Стартовое смещение по вертикали (px): на сколько строка отъезжала
  /// со старого места; анимация сдвигает её из этого смещения в ноль.
  final double shift;
  /// Сообщить измеренную высоту строки (с отступом) — для расчёта сдвигов.
  final ValueChanged<double> onHeight;
  final Widget child;
  const _BoardRowSlot({
    super.key,
    required this.moving,
    required this.shift,
    required this.onHeight,
    required this.child,
  });

  @override
  State<_BoardRowSlot> createState() => _BoardRowSlotState();
}

class _BoardRowSlotState extends State<_BoardRowSlot>
    with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 380);
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: _duration);
  late final Animation<double> _t = CurvedAnimation(
      parent: _ctrl, curve: Curves.easeInOutCubic);

  /// Сдвиг, с которого начался текущий полёт (запоминается, чтобы не
  /// дёргать строку при пересборках экрана во время анимации).
  double _shift = 0;

  @override
  void initState() {
    super.initState();
    _reportHeight();
  }

  @override
  void didUpdateWidget(covariant _BoardRowSlot old) {
    super.didUpdateWidget(old);
    if (widget.moving && (widget.shift != old.shift || !old.moving)) {
      _shift = widget.shift;
      _ctrl.forward(from: 0);
    }
    _reportHeight();
  }

  /// Высота строки нужна родителю, чтобы посчитать, на сколько пикселей
  /// строка отъезжала со старого места при следующей перестановке.
  void _reportHeight() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ro = context.findRenderObject();
      if (ro is RenderBox && ro.hasSize) widget.onHeight(ro.size.height);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder: (context, child) {
        final t = _t.value;
        final flying = _shift != 0 && t < 1;
        return Transform.translate(
          offset: Offset(0, _shift * (1 - t)),
          child: Transform.scale(
            scale: flying ? 1.05 - 0.05 * t : 1,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  if (flying)
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35 * (1 - t)),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                ],
              ),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// Лента мишеней табло: у кого есть пробоины — мишень, имя и сумма.
class _BoardTargets extends StatelessWidget {
  final FinalRunController c;
  const _BoardTargets({required this.c});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final sighting = c.phase == RunPhase.sighting;
    final items = <(LiveRow, List<Offset>, List<Offset>)>[];
    for (final row in c.live) {
      final pts = [
        for (final s in c.shots)
          if (s.who == row.c.id && !s.shootOff) Offset(s.x, s.y)
      ];
      if (c.humans.contains(row.c.id) && row.c.active) {
        for (final st in c.stagedOf(row.c.id)) {
          pts.add(Offset(st.x, st.y));
        }
      }
      // Отзыв 30 №5: на пристрелке у ботов видны их пристрелочные пробоины
      // (не в зачёт — только метки на мини-мишени; после sighting исчезают).
      if (sighting && !c.humans.contains(row.c.id)) {
        for (final p in c.sightShots[row.c.id] ?? const <(double, double)>[]) {
          pts.add(Offset(p.$1, p.$2));
        }
      }
      // Показываем мишень у всех участников, даже пока без пробоин.
      final ghosts = [
        for (final s in c.shots)
          if (s.who == row.c.id && s.shootOff) Offset(s.x, s.y),
      ];
      items.add((row, pts, ghosts));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainer.withValues(alpha: 0.6),
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      // Сетка вместо горизонтальной ленты: мишени ботов видны в 2–3 ряда
      // и не требуют прокрутки (отзыв 04.12).
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (var i = 0; i < items.length; i++)
            Builder(builder: (ctx) {
              final (row, pts, ghosts) = items[i];
              return SizedBox(
                width: 80,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                    width: 66,
                    height: 66,
                    child: _MiniTarget(c: c, points: pts, ghosts: ghosts),
                  ),
                  const SizedBox(height: 2),
                  Text(row.c.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall),
                  Text(row.total.toStringAsFixed(1),
                      style: theme.textTheme.labelSmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ]),
              );
            }),
        ],
      ),
    );
  }
}

/// Строка табло: место, имя (+ бейдж бота), сумма «десятые / целые»,
/// миниатюра мишени — если по этому участнику есть пробоины.
class _BoardRow extends StatelessWidget {
  final FinalRunController c;
  final LiveRow row;
  final int index;
  const _BoardRow({required this.c, required this.row, required this.index});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isBot = !c.humans.contains(row.c.id);
    // Целые — сумма целых частей выстрелов (как в протоколе финала).
    final whole = row.shots.fold<int>(0, (a, b) => a + b.floor());
    return Opacity(
      opacity: row.c.active ? 1 : 0.5,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: row.c.isUser ? cs.primary.withValues(alpha: 0.16) : cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          // Место и, после жеребьёвки, стартовый номер (ISSF 2026 / владелец 24.11):
          // номер — под местом, чтобы строка не разъезжалась на узком экране.
          SizedBox(
            width: 34,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${index + 1}',
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              if (c.startNumbers[row.c.id] != null)
                Text('№${c.startNumbers[row.c.id]}',
                    style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(row.c.name,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis),
                ),
                // Отметка бота: на табло зритель должен сразу видеть, кто живой участник.
                if (isBot) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(tr('Бот'), style: theme.textTheme.labelSmall),
                  ),
                  // Чем занят бот больше не показываем (отзыв b513adc5:
                  // «перезарядка, целится и все остальные действия ботов
                  // стоит убрать, от них нет смысла») — только метка «Бот».
                ],
              ]),
              // Места идут по сумме на контрольной точке (ISSF 2026); средний
              // выстрел — только подпись.
              if (row.shots.isNotEmpty)
                Text(
                  '${tr('ср')} ${row.avg.toStringAsFixed(2)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
            ]),
          ),
          Text(
            '${row.total.toStringAsFixed(1)} / $whole',
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          // Мишени переехали вниз отдельной лентой (_BoardTargets) — отзыв 312aa887.
        ]),
      ),
    );
  }
}

/// Миниатюра мишени участника для табло: масштаб подбирается так, чтобы все
/// пробоины уместись видимыми (как было на карточках соперников).
class _MiniTarget extends StatelessWidget {
  final FinalRunController c;
  final List<Offset> points; // мм
  final List<Offset> ghosts; // перестрелочные, бледно
  const _MiniTarget({required this.c, required this.points, this.ghosts = const []});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (ctx, box) {
      var far = 0.0;
      for (final p in points) {
        far = math.max(far, math.sqrt(p.dx * p.dx + p.dy * p.dy));
      }
      // Мишень приближается к центру, пока пробоины умещаются; сильный промах
      // уменьшает зум, чтобы пробоина осталась видна.
      // Автозум: приближаем мишень к кучности, но не теряем крайние пробоины
      // (запрос 30.11 — «мишени ботов с автозумом для лучшей видимости»).
      // Отзыв 26: дальняя пробоина — в 10% от края рамки: зум до 0.9 радиуса
      // бланка на самый дальний выстрел (было 0.62 и потолок 4×; из-за
      // потолка хорошая кучность не приближалась). Потолок 12×, чтобы
      // совсем кучная серия не превращалась в одну точку на весь экран.
      final zoom = (c.face.faceRadiusMm * 0.9 / math.max(far, 1.0))
          .clamp(1.0, 12.0)
          .toDouble();
      final k = box.biggest.shortestSide / 2 * zoom / c.face.faceRadiusMm;
      return ClipRect(
        child: Stack(children: [
          Positioned.fill(
            child: CustomPaint(
              painter: TargetPainter(
                face: c.face,
                colors: TargetColorScheme.defaultScheme,
                visibleShots: const [],
                selectedShot: null,
                currentSeriesNo: 1,
                zoom: zoom,
                denseLabels: true,
                sighting: c.phase == RunPhase.sighting,
                // Отзыв 30: на маленьких мишенях ботов уголок пристрелки
                // заслонял мишень — делаем его ~12–18 px (10–20% окна).
                sightingFoldFraction: 0.15,
                sightingFoldMinPx: 6,
                sightingFoldMaxPx: 18,
              ),
            ),
          ),
          Positioned.fill(
            child: CustomPaint(
              painter: ShotMarkerPainter(
                points.isEmpty ? const [] : [points.last],
                ghosts: [...ghosts, for (final p in points.take(math.max(0, points.length - 1))) p],
                k: k,
                center: Offset(box.maxWidth / 2, box.maxHeight / 2),
              ),
            ),
          ),
        ]),
      );
    });
  }
}

class ShotMarkerPainter extends CustomPainter {
  final List<Offset> placed; // мм
  final double k; // px на мм
  final Offset center;
  final Offset? finger; // px: где сейчас пробоина-кандидат
  final double holeR; // радиус кандидата, px
  /// Подписи к пробоинам (значение выстрела), по порядку [placed].
  final List<String>? labels;

  /// Внутри лупы: тонкое перекрестие и кольцо вместо красной точки.
  final bool lens;

  /// Прошлые выстрелы (бледно, чтобы отличать от последнего).
  final List<Offset> ghosts;
  ShotMarkerPainter(this.placed,
      {required this.k, required this.center, this.finger, this.holeR = 4, this.labels, this.lens = false, this.ghosts = const []});

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.max(3.0, k * 2.25); // калибр 4,5 мм: растёт вместе с мишенью, без потолка
    final fill = Paint()..color = Colors.orange.withValues(alpha: 0.85);
    final edge = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final pale = Paint()..color = Colors.orange.withValues(alpha: 0.28);
    final paleEdge = Paint()
      ..color = Colors.black.withValues(alpha: 0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final g in ghosts) {
      final o = Offset(center.dx + g.dx * k, center.dy - g.dy * k);
      canvas.drawCircle(o, r, pale);
      canvas.drawCircle(o, r, paleEdge);
    }
    for (var i = 0; i < placed.length; i++) {
      final p = placed[i];
      final o = Offset(center.dx + p.dx * k, center.dy - p.dy * k);
      canvas.drawCircle(o, r, fill);
      canvas.drawCircle(o, r, edge);
      final lb = labels;
      if (lb != null && i < lb.length) {
        final tp = TextPainter(
          text: TextSpan(
              text: lb[i],
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800, shadows: [Shadow(blurRadius: 3), Shadow(blurRadius: 3)])),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(o.dx + r + 2, o.dy - tp.height / 2));
      }
    }
    final f = finger;
    if (f != null && lens) {
      // Кольцо точно по размеру пробоины (в масштабе лупы) и маленький кружок в центре
      // (диаметр 10% от диаметра пробоины) — для точного прицеливания.
      final rr = math.max(3.0, holeR);
      final dotR = math.max(1.2, rr * 0.1);
      final white = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      final dark = Paint()
        ..color = Colors.black.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2;
      for (final p in [dark, white]) {
        canvas.drawCircle(f, rr, p);
      }
      canvas.drawCircle(f, dotR + 0.9, Paint()..color = Colors.black.withValues(alpha: 0.7));
      canvas.drawCircle(f, dotR, Paint()..color = Colors.white);
    } else if (f != null) {
      final rr = holeR < 3 ? 3.0 : holeR;
      canvas.drawCircle(f, rr, Paint()..color = Colors.red.withValues(alpha: 0.8));
      canvas.drawCircle(f, rr, edge);
      final cross = Paint()
        ..color = Colors.red
        ..strokeWidth = 1;
      canvas.drawLine(f - Offset(rr + 6, 0), f + Offset(rr + 6, 0), cross);
      canvas.drawLine(f - Offset(0, rr + 6), f + Offset(0, rr + 6), cross);
    }
  }

  @override
  bool shouldRepaint(ShotMarkerPainter old) => true;
}

/// Итог финала: места, суммы, выстрелы человека.
class FinalResultScreen extends StatelessWidget {
  final Map<String, dynamic> record;

  /// Только просмотр протокола (чемпион из таблицы): без публикации и без
  /// статистики по выстрелам.
  final bool readOnly;
  final String? title;

  /// Озвучивать ли итог при открытии. Из списка финалов — нет (отзыв
  /// 82e01b13), после самого финала — да.
  final bool announce;
  const FinalResultScreen({
    super.key,
    required this.record,
    this.readOnly = false,
    this.title,
    this.announce = true,
  });

  /// Протокол финала: по каждому участнику суммы серий, одиночные выстрелы
  /// и итог (как в ведомости финалистов).
  Widget _protocol(BuildContext context, List<Map<String, dynamic>> st) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fmt = FinalFormat.all.firstWhere((f) => f.id == record['format'], orElse: () => FinalFormat.airRifle10m);
    final shots = (record['shots'] as List).cast<Map<String, dynamic>>();
    List<double> of(String id) => [
          for (final x in shots)
            if (x['who'] == id && x['so'] != true) (x['s'] as num).toDouble()
        ];
    String f1(double v) => v.toStringAsFixed(1);
    final seriesCols = fmt.seriesShots.length;
    final cols = <String>[
      '#',
      tr('Участник'),
      for (var i = 0; i < seriesCols; i++) (i == 0 && fmt.hasOpenStage) ? tr('Откр.') : 'C${i + 1 - (fmt.hasOpenStage ? 1 : 0)}',
      for (var i = 0; i < fmt.singleShots; i++) '${fmt.seriesShots.fold<int>(0, (a, b) => a + b) + i + 1}',
      'Σ',
    ];
    final rows = <DataRow>[];
    for (final p in st) {
      final v = of('${p['id']}');
      var at = 0;
      final cells = <DataCell>[
        DataCell(Text('${p['place'] ?? '—'}', style: const TextStyle(fontWeight: FontWeight.w800))),
        DataCell(Text('${p['name']}')),
      ];
      for (final n in fmt.seriesShots) {
        final part = v.skip(at).take(n).toList();
        cells.add(DataCell(Text(part.length == n ? f1(part.fold(0.0, (a, b) => a + b)) : '—')));
        at += n;
      }
      for (var i = 0; i < fmt.singleShots; i++) {
        cells.add(DataCell(Text(at + i < v.length ? f1(v[at + i]) : '')));
      }
      cells.add(DataCell(Text(f1((p['total'] as num).toDouble()), style: const TextStyle(fontWeight: FontWeight.w800))));
      rows.add(DataRow(color: p['user'] == true ? WidgetStatePropertyAll(cs.primary.withValues(alpha: 0.16)) : null, cells: cells));
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      // Отзыв 41805e2d: таблицу итогов можно приблизить — на телефоне
      // мелкие десятые иначе не разобрать. Двойное касание/щипок, до 4×.
      child: InteractiveViewer(
        maxScale: 4,
        minScale: 1,
        boundaryMargin: const EdgeInsets.all(24),
        child: DataTable(
          columnSpacing: 14,
          headingRowHeight: 36,
          dataRowMinHeight: 34,
          dataRowMaxHeight: 34,
          columns: [for (final c in cols) DataColumn(label: Text(c, style: theme.textTheme.labelMedium))],
          rows: rows,
        ),
      ),
    );
  }

  /// Итог финала для озвучки: места и результаты, как у диктора.
  static String _resultSpeech(List<Map<String, dynamic>> st) {
    const places = ['Первое', 'Второе', 'Третье', 'Четвёртое', 'Пятое', 'Шестое', 'Седьмое', 'Восьмое'];
    final rows = [for (final p in st) if (p['place'] is int) p]..sort((a, b) => (a['place'] as int).compareTo(b['place'] as int));
    final parts = <String>['Финал окончен.'];
    for (final p in rows.take(8)) {
      final i = (p['place'] as int) - 1;
      if (i < 0 || i >= places.length) continue;
      final me = p['user'] == true ? ' Это вы.' : '';
      parts.add('${places[i]} место — ${VoiceTexts.spokenName('${p['name']}')}, ${(p['total'] as num).toStringAsFixed(1).replaceAll('.', ',')}.$me');
    }
    return parts.join(' ');
  }

  Future<void> _publish(BuildContext context) async {
    final store = context.read<AppDataStore>();
    final msg = ScaffoldMessenger.of(context);
    void say(String t) => msg.showSnackBar(SnackBar(content: Text(t)));
    final auth = ChatAuthService(store.db);
    if (!auth.isSignedIn) return say(tr('Войдите в мессенджер — публикация идёт через него'));
    final face = record['face'] as String;
    final shots = (record['shots'] as List).cast<Map<String, dynamic>>();
    final myId = (record['standings'] as List).cast<Map<String, dynamic>>().firstWhere((e) => e['user'] == true)['id'];
    final mine = [for (final s in shots) if (s['who'] == myId && s['so'] != true) s];
    final cmp = FinalComparison.ofRecord(store.sessions, record, exercises: store.exercises);
    if (cmp.suspicious) {
      return say(tr('Результат намного выше ваших тренировок — публикация невозможна без подтверждения тренера на месте'));
    }
    final st = ShotStats.fromPoints([for (final s in mine) ((s['x'] as num).toDouble(), (s['y'] as num).toDouble())]);
    final stats = {'mx': st.mx, 'my': st.my, 'sx': st.sx, 'sy': st.sy, 'n': st.n, 'face': face};
    final profile = '${UserProfile.firstNameOf(store.db)} ${UserProfile.lastNameOf(store.db)}'.trim();
    final name = profile.isNotEmpty ? profile : auth.nickname;

    // Достаточно своих тренировок на этой мишени и результат им не противоречит —
    // подтверждение тренера не нужно.
    final selfOk = cmp.trainingShots >= ChampionsService.minTrainingShotsForSelf && cmp.verdict == Plausibility.ok;
    String? coachId;
    if (!selfOk) {
      final coaches = await SupabaseAuthService(store.db).fetchLinkedCoaches();
      if (!context.mounted) return;
      if (coaches.isEmpty) {
        return say(tr('Для публикации нужен связанный тренер (или не менее {n} выстрелов в ваших тренировках на этой мишени)',
            {'n': ChampionsService.minTrainingShotsForSelf}));
      }
      coachId = coaches.first.chatUserId;
    }
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Публикация')),
        content: Text(selfOk
            ? tr('Ваше имя, результат и статистика стрельбы станут видны другим сразу: по вашим тренировкам подтверждение тренера не требуется. Продолжить?')
            : tr('Ваше имя, результат и статистика стрельбы станут видны другим после подписи тренера. Продолжить?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Опубликовать'))),
        ],
      ),
    );
    if (ok != true) return;
    final err = await ChampionsService(auth).publish(record,
        name: name,
        coachId: coachId,
        selfVerified: selfOk,
        stats: stats,
        protocolShots: [for (final s in mine) (s['s'] as num).toDouble()]);
    say(err ?? (selfOk ? tr('Опубликовано') : tr('Отправлено тренеру на подпись')));
  }

  /// Ведомость финала в PDF (отзыв 26.12.2026): на телефоне — системный
  /// «Поделиться», в браузере — download файла.
  Future<void> _pdf(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final rec = FinalRecord(
        'preview',
        record['format'] as String? ?? '',
        DateTime.tryParse('${record['finishedAt']}') ?? DateTime.now(),
        null,
        0,
        record,
      );
      final bytes = await buildFinalReportPdf(record: rec, title: title);
      if (kIsWeb) {
        final ok = await saveBytes(bytes, 'nexus-final-report.pdf');
        messenger.showSnackBar(
            SnackBar(content: Text(ok ? tr('PDF сохранён') : tr('PDF не сохранён'))));
      } else {
        await Printing.sharePdf(bytes: bytes, filename: 'nexus-final-report.pdf');
      }
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text(tr('PDF не создан: {e}', {'e': '$e'}))));
    }
  }

  /// Короткая таблица после финала: тройка призёров (отзыв 13). Полная
  /// ведомость открывается ниже по кнопке.
  Widget _podium(BuildContext context, List<Map<String, dynamic>> st) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final rows = [
      for (final p in st)
        if (p['place'] is int) p
    ]..sort((a, b) => (a['place'] as int).compareTo(b['place'] as int));
    if (rows.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Итог'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          for (final p in rows.take(3))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                SizedBox(
                  width: 26,
                  child: Text('${p['place']}',
                      style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: AppTheme.accentFor(cs))),
                ),
                Expanded(
                  child: Text('${p['name']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: p['user'] == true
                              ? FontWeight.w800
                              : FontWeight.w500)),
                ),
                Text('${(p['total'] as num).toStringAsFixed(1)}',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
              ]),
            ),
        ]),
      ),
    );
  }
  /// Что сравнивали с тренировками. Показываем список тренировок, а не только
  /// слово «выше тренировок»: иначе человеку нечего проверить.
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final st = (record['standings'] as List).cast<Map<String, dynamic>>();
    final mine = [
      for (final s in (record['shots'] as List).cast<Map<String, dynamic>>())
        if (s['who'] == st.firstWhere((e) => e['user'] == true)['id'] && s['so'] != true) (s['s'] as num).toDouble()
    ];
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(title ?? tr('Итоги финала'),
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
        actions: [
          GlassCircleButton(
            icon: const Icon(Icons.picture_as_pdf_outlined),
            tooltip: tr('Ведомость PDF'),
            onTap: () => _pdf(context),
          ),
        ],
      ),
      body: AppBackdrop(kind: 'finals', child: ListView(
        padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + GlassHeader.height + 8, 16, 24),
        children: [
          if (!readOnly && announce) _ResultVoice(text: _resultSpeech(st)),
          // Отзыв 15: сравнение с тренировками из итогов финала убрали —
          // анализ делается скрытно для выбора сложности ботов.
          // Отзыв 13: после финала сначала короткая таблица (тройка
          // призёров), полная ведомость — по раскрытию; у чемпиона из таблицы
          // (readOnly) протокол виден сразу, как раньше.
          if (readOnly)
            _protocol(context, st)
          else ...[
            _podium(context, st),
            ExpansionTile(
              title: Text(tr('Полная ведомость'),
                  style: theme.textTheme.titleSmall),
              childrenPadding: EdgeInsets.zero,
              children: [_protocol(context, st)],
            ),
          ],
          const SizedBox(height: 12),
          if (!readOnly && mine.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              tr('Средний выстрел {a} · лучший {b} · худший {c}', {
                'a': (mine.fold(0.0, (a, b) => a + b) / mine.length).toStringAsFixed(2),
                'b': mine.reduce((a, b) => a > b ? a : b).toStringAsFixed(1),
                'c': mine.reduce((a, b) => a < b ? a : b).toStringAsFixed(1),
              }),
              style: theme.textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: 20),
          if (readOnly)
            const SizedBox.shrink()
          else if (record['custom'] == true)
            Text(tr('Свой финал: в общий рейтинг не попадает'), textAlign: TextAlign.center)
          else ...[
            // Отзыв 15: непонятно, как получить подтверждение тренера для
            // публикации. Объясняем прямо на итогах: сам публикуется только
            // правдоподобный результат, иначе нужен связанный тренер.
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                tr('Публикация: если результат сходится с вашими тренировками, '
                    'он уходит в таблицу чемпионов сам. Если нет — нужно '
                    'подтверждение тренера: свяжите тренера в мессенджере '
                    '(Чат → Тренер), иначе подтверждать некому.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            FilledButton.icon(
              onPressed: () => _publish(context),
              icon: const Icon(Icons.public),
              label: Text(tr('Опубликовать среди чемпионов')),
            ),
          ],

        ],
      )),
    );
  }
}

/// Озвучивает итог финала при открытии экрана результатов (если озвучка финалов включена).
class _ResultVoice extends StatefulWidget {
  final String text;
  const _ResultVoice({required this.text});

  @override
  State<_ResultVoice> createState() => _ResultVoiceState();
}

class _ResultVoiceState extends State<_ResultVoice> {
  @override
  void initState() {
    super.initState();
    final db = context.read<AppDataStore>().db;
    if (FinalsPrefs.voice(db)) {
      // Ждём, пока отыграет «Финал окончен» из последней команды: фраза встаёт в очередь.
      FinalsAnnouncer.speak(widget.text, queue: true);
    }
  }

  @override
  void dispose() {
    FinalsAnnouncer.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
