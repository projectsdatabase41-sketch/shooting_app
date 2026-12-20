import '../logic/announcer.dart';
import '../logic/finals_phrases.dart';
import '../../../services/chat_sync_service.dart';
import '../../../services/chat_messages_repository.dart';
import 'dart:async';
import 'dart:convert';
import '../../../widgets/glass_route.dart';
import '../../../widgets/app_backdrop.dart';
import '../../../screens/ai_settings_screen.dart';
import '../../../finals/voice_packs.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:provider/provider.dart';

import '../../../finals/bot.dart';
import '../../../finals/final_engine.dart';
import '../../../finals/final_run.dart';
import '../../../finals/finals_repository.dart';
import '../../../finals/rank_norms.dart';
import '../../../i18n/i18n.dart';
import '../../../logic/scoring.dart';
import '../../../models/target_face.dart';
import 'manual_rings_dialog.dart';
import '../../../state/app_data_store.dart';
import '../../../widgets/glass_pill.dart';
import '../../../finals/champions_service.dart';
import '../../../services/chat_auth_service.dart';
import '../../../services/ai_service.dart';
import '../../../services/ai_settings.dart';
import '../../../services/modules_settings.dart';
import '../../../finals/finals_session_service.dart';
import '../../../services/local_db_service.dart';
import '../../../services/user_profile.dart';
import '../../../screens/champions_screen.dart';
import '../../../finals/finals_board.dart';
import '../../../finals/finals_invite.dart';
import 'final_room_screens.dart';
import 'final_run_screen.dart';

/// Адрес публичной страницы просмотра финала (web/final.html в сборке
/// GitHub Pages). Ссылку получают зрители: страница read-only, без видео
/// (владелец 24.11).
const String _publicBoardBase =
    'https://projectsdatabase41-sketch.github.io/shooting_app/final.html';

/// Вкладка «Финалы»: форматы по правилам ISSF и история своих финалов.
class FinalsScreen extends StatefulWidget {
  const FinalsScreen({super.key});

  @override
  State<FinalsScreen> createState() => _FinalsScreenState();
}

class _FinalsScreenState extends State<FinalsScreen> {
  @override
  Widget build(BuildContext context) {
    final store = context.read<AppDataStore>();
    final repo = FinalsRepository(store.db);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final history = repo.list();
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Финалы'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
      ),
      body: AppBackdrop(kind: 'finals', child: ListView(
        padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + GlassHeader.height + 8, 16, 24),
        children: [
          Text(tr('Выберите финал'), style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          // Спортсмену — только финалы его вида стрельбы (по анкете); тренеру — все.
          for (final f in FinalFormat.all)
            if (store.isCoach || UserProfile.exerciseRelevant(store.db, f.faceCode, ''))
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                leading: CircleAvatar(
                  backgroundColor: cs.primary.withValues(alpha: 0.18),
                  child: Icon(Icons.emoji_events_outlined, color: cs.primary),
                ),
                title: Text(tr(f.nameKey)),
                subtitle: Text(tr('{n} финалистов · {shots} выстрела · десятые доли', {'n': f.finalists, 'shots': f.totalShots})),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FinalSetupScreen(format: f)));
                  if (mounted) setState(() {});
                },
              ),
            ),
          // Совместные финалы: провести самому (тренер) или войти по приглашению.
          const SizedBox(height: 4),
          Text(tr('Финалы с участниками'), style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          // Проводить финалы может тренер — только при включённом модуле «Я тренер».
          if (store.isCoach)
            Card(
            child: ListTile(
              leading: const Icon(Icons.groups_outlined),
              title: Text(tr('Провести финал (тренер)')),
              subtitle: Text(tr('Пригласите спортсменов и помощников, подавайте команды кнопкой «Далее»')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _hostFinal(context),
            ),
          ),
          _Invites(store: store),
          _PublicBoard(store: store),
          Card(
            child: ListTile(
              leading: const Icon(Icons.military_tech_outlined),
              title: Text(tr('Чемпионы')),
              subtitle: Text(tr('Опубликованные результаты и подпись тренера')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChampionsScreen())),
            ),
          ),
          const SizedBox(height: 12),
          Text(tr('Мои финалы'), style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          if (history.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(tr('Пока нет финалов'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            )
          else
            for (final r in history)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: (r.userPlace ?? 9) <= 3 ? const Color(0xFFD9A441) : cs.surfaceContainerHigh,
                    child: Text('${r.userPlace ?? '—'}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  title: Text(tr(FinalFormat.all.firstWhere((f) => f.id == r.formatId, orElse: () => FinalFormat.airRifle10m).nameKey)),
                  subtitle: Text('${r.finishedAt.toLocal().toString().substring(0, 16)} · ${r.userTotal.toStringAsFixed(1)}'),
                  trailing: IconButton(
                    tooltip: tr('Удалить финал'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      final ok = await showGlassDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(tr('Удалить финал?')),
                          content: Text(tr('Запись о финале будет удалена с этого устройства.')),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
                            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Удалить'))),
                          ],
                        ),
                      );
                      if (ok == true) setState(() => repo.delete(r.id));
                    },
                  ),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      // Отзыв 82e01b13: при открытии итогов из списка финалов
                      // результат не озвучиваем — это просмотр, а не финиш.
                      builder: (_) => FinalResultScreen(record: r.data, announce: false))),
                ),
              ),
        ],
      )),
    );
  }
}

/// Настройка финала: соперники, сложность, скорость; показывает, по каким
/// данным тренировок будут стрелять боты.
class FinalSetupScreen extends StatefulWidget {
  final FinalFormat format;
  const FinalSetupScreen({super.key, required this.format});

  @override
  State<FinalSetupScreen> createState() => _FinalSetupScreenState();
}

class _FinalSetupScreenState extends State<FinalSetupScreen> {
  // По умолчанию — «Авто» (отзыв владельца 24.11):
  // auto | mixed | easy | medium | hard | unpredictable | manual | champions
  String _level = 'auto';
  /// Выбранное упражнение-источник для режимов «По нормативам» / «По анализу
  /// тренировок» (только упражнения с той же мишенью).
  String? _sourceExerciseId;
  bool _custom = false; // свой финал: не публикуется
  int _cSeries = 2, _cPerSeries = 5, _cSingles = 14, _cSeriesSec = 250, _cSingleSec = 50, _cStep = 2, _cSightingSec = 300;
  // Ручной режим сложности ботов
  double _manualMinShot = 8.0, _manualMaxShot = 10.9, _manualStp = 10.0, _manualDispersion = 0.0;

  /// Ручная сложность «кольца на мишени» (отзыв 26 №18): радиусы кольца
  /// кучности и кольца отрывов, мм от центра. null — по умолчанию от
  /// радиуса мишени (кучность 25 %, отрывы 60 %).
  double? _manualGroupR, _manualFlyerR;

  double _groupR(TargetFace face) =>
      (_manualGroupR ?? face.faceRadiusMm * 0.25).clamp(1.0, face.faceRadiusMm * 0.9).toDouble();

  double _flyerR(TargetFace face) =>
      math.max(_groupR(face) + 1, (_manualFlyerR ?? face.faceRadiusMm * 0.6).clamp(_groupR(face) + 1, face.faceRadiusMm * 0.92).toDouble());

  /// Формат: выбранный или собранный конструктором (`null` — параметры неверны).
  FinalFormat? get _fmt => _custom
      ? FinalFormat.custom(
          faceCode: widget.format.faceCode,
          series: _cSeries,
          perSeries: _cPerSeries,
          singles: _cSingles,
          seriesSeconds: _cSeriesSec,
          singleSeconds: _cSingleSec,
          step: _cStep,
          sightingSeconds: _cSightingSec,
        )
      : widget.format;
  late bool _voice = FinalsPrefs.voice(context.read<AppDataStore>().db);
  late bool _voiceAll = FinalsPrefs.voiceAll(context.read<AppDataStore>().db);

  // Семь соперников: обычные боты или чемпионы (по их статистике).
  late final List<_Opp> _opps = [for (final n in _names) _Opp(n)];

  // Нейтральные имена (отзыв 26) — общий список с сетевыми финалами и озвучкой.
  static const _names = kDefaultBotNames;

  /// Тренировки на мишени этого финала по сессиям: точки зачётных выстрелов и
  /// изготовка. Отзыв владельца 24.11: вид оружия финала задаёт саму мишень
  /// (`faceCode`), а изготовку берём из названия упражнения (`Exercise.name`:
  /// «лёжа», «стоя», «с колена», «колено»); если в названии её нет — `null`,
  /// такая тренировка подходит под любой фильтр.
  List<({List<(double, double)> pts, String? stance})> _sessionHistory(AppDataStore store) {
    final out = <({List<(double, double)> pts, String? stance})>[];
    for (final s in store.sessions) {
      if (s.targetFaceCode != widget.format.faceCode) continue;
      // Только результаты упражнений, помеченных эмблемой «учитывать в
      // расчёте ботов» (решение владельца 10.12): самодельные упражнения вроде
      // «стрельбы на одной ноге» дают заниженные результаты, и боты по ним
      // стреляли бы так же плохо.
      final ex = store.exerciseFor(s);
      if (ex == null || !ex.calcForBots) continue;
      out.add((
        pts: [for (final sh in s.countingShots) (sh.xMm, sh.yMm)],
        stance: stanceFromName(ex.name),
      ));
    }
    return out;
  }

  /// Точки тренировок с фильтром по изготовке ([stance] `null` — все);
  /// сессии без изготовки в названии подходят под любой фильтр.
  List<(double, double)> _pointsOf(
          List<({List<(double, double)> pts, String? stance})> hist, {String? stance}) =>
      [for (final s in hist) if (stance == null || s.stance == null || s.stance == stance) ...s.pts];

  /// Те же сессии, но как статистика для «непредсказуемых» ботов.
  List<ShotStats> _sessionStatsOf(
          List<({List<(double, double)> pts, String? stance})> hist, {String? stance}) =>
      [
        for (final s in hist)
          if ((stance == null || s.stance == null || s.stance == stance) && s.pts.length >= 5)
            ShotStats.fromPoints(s.pts)
      ];

  /// Подпись «области результата» для выбранного уровня (отзыв 26 №18):
  /// средний выстрел ботов в границах области и откуда якорь — анализ
  /// тренировок или нормативы разряда.
  String _resultAreaLabel(AppDataStore store, FinalFormat f) {
    final face = TargetFace.byCode(f.faceCode);
    final hist = _sessionHistory(store);
    final stance = (f.faceCode == 'rifle_10m' || f.faceCode == 'pistol_10m')
        ? stanceStanding
        : null;
    final scoped = _pointsOf(hist, stance: stance);
    final primary = scoped.length >= 20 ? scoped : _pointsOf(hist);
    final analysis = primary.length >= 20;
    final anchor = analysis
        ? _avgOf(primary, face)
        : RankNorms.averageFor(face.code, UserProfile.rankOf(store.db));
    final w = analysis ? 0.2 : 0.35;
    final (lo, hi) = switch (_level) {
      'easy' => (anchor - 2 * w, anchor - 0.4 * w),
      'hard' => (anchor + 0.4 * w, anchor + 2 * w),
      'mixed' => (anchor - 1.5 * w, anchor + 1.5 * w),
      _ => (anchor - w, anchor + w),
    };
    final maxScore = face.maxScore;
    final a = lo.clamp(0.1, maxScore - 0.05).toStringAsFixed(1);
    final b = hi.clamp(0.1, maxScore - 0.05).toStringAsFixed(1);
    return tr('Область результата ботов: средний выстрел {a}–{b} · {src}', {
      'a': a,
      'b': b,
      'src': analysis ? tr('по анализу тренировок') : tr('по нормативам разряда'),
    });
  }

  /// Средний результат спортсмена по точкам (в очках мишени).
  double _avgOf(List<(double, double)> pts, TargetFace face) {
    if (pts.isEmpty) return 0;
    final sum = pts.fold<double>(0, (a, p) => a + scoreForPoint(p.$1, p.$2, face));
    return sum / pts.length;
  }

  /// Статистика ботов «под среднего спортсмена»: те же СТП и разброс, но
  /// множитель калиброван так, чтобы средний результат бота был равен
  /// среднему спортсмена, а не случайно 3–5 очков (отзыв владельца 24.11).
  ShotStats _calibratedStats(List<(double, double)> pts, TargetFace face) =>
      BotShooter.calibrated(ShotStats.fromPoints(pts), _avgOf(pts, face), face);

  /// Статистика бота по разряду из профиля и нормативной таблице
  /// (`rank_norms.dart`, отзыв владельца 24.11): применяется, когда
  /// тренировок на этой мишени/изготовке ещё мало.
  ShotStats _normStats(LocalDbService db, TargetFace face) {
    final rank = UserProfile.rankOf(db);
    return BotShooter.forAverage(
      RankNorms.averageFor(face.code, rank),
      RankNorms.spreadFor(face.code, rank),
      face,
    );
  }

  /// Статистика одной изготовки 3P (отзыв владельца 24.11). Если по этой
  /// изготовке набрано ≥20 зачётных выстрелов — бот стреляет по самой
  /// изготовке; иначе — общая статистика с поправкой [stanceCorrection].
  /// Поправки подтверждены владельцем по порядку (лёжа лучше, стоя хуже)
  /// и собраны здесь, чтобы легко править.
  static const stanceCorrection = {
    stanceProne: 0.75, // лёжа — заметно кучнее и ближе к центру
    stanceKneeling: 1.0, // с колена — как общая статистика
    stanceStanding: 1.3, // стоя — самый большой разброс и увод СТП
  };

  ShotStats _stanceStats({
    required List<(double, double)> stancePts,
    required ShotStats overall,
    required double corr,
    required bool calibrated,
    required TargetFace face,
  }) {
    if (stancePts.length >= 20) {
      return calibrated ? _calibratedStats(stancePts, face) : ShotStats.fromPoints(stancePts);
    }
    // Мало данных по изготовке — общая статистика с поправкой: направление
    // СТП сохраняется, разброс и увод от центра масштабируются.
    return ShotStats(overall.mx * corr, overall.my * corr, overall.sx * corr, overall.sy * corr, overall.n);
  }

  /// Статистика по умолчанию, пока своих тренировок мало.
  ShotStats get _fallback => switch (widget.format.faceCode) {
        'pistol_10m' => const ShotStats(0, 0, 9.0, 9.0, 0),
        'rifle_50m' => const ShotStats(0, 0, 6.0, 6.0, 0),
        _ => const ShotStats(0, 0, 3.5, 3.5, 0),
      };

  /// Имя и фамилия из профиля; без них — ник мессенджера или «Вы».
  String _myName(AppDataStore store) {
    final first = UserProfile.firstNameOf(store.db), last = UserProfile.lastNameOf(store.db);
    final full = '$first $last'.trim();
    if (full.isNotEmpty) return full;
    final nick = ChatAuthService(store.db).nickname;
    return nick.isNotEmpty ? nick : tr('Вы');
  }

  void _start(AppDataStore store) {
    final fmt = _fmt;
    if (fmt == null) return;

    // Проверка: если нет истории тренировок и не выбран ручной режим — показываем предупреждение.
    // «Авто» (отзыв владельца 24.11) без истории не предупреждает: боты стреляют
    // по разряду из профиля и нормативной таблице.
    final hist = _sessionHistory(store);
    final enough = _pointsOf(hist).length >= 20;
    if (!enough &&
                    _level != 'manual' &&
                    _level != 'champions' &&
                    _level != 'auto' &&
                    _level != 'norms') {
      showGlassDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Нет помеченных упражнений')),
          content: Text(tr('На этой мишени меньше 20 зачётных выстрелов в упражнениях, '
              'помеченных эмблемой «учитывать в расчёте ботов». Сила ботов будет взята '
              'из разряда и нормативов. Эмблема ставится у упражнения во вкладке «Упражнения». Продолжить?')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Продолжить'))),
          ],
        ),
      ).then((confirmed) {
        if (confirmed == true) _doStart(store, enough, hist);
      });
      return;
    }
    _doStart(store, enough, hist);
  }

  void _doStart(
    AppDataStore store,
    bool enough,
    List<({List<(double, double)> pts, String? stance})> hist,
  ) {
    final fmt = _fmt!;
    // Недостающие записи диктора для участников готовим в фоне (если они уже есть — ничего не делается).
    VoicePacks.ensureNames(store.db, [_myName(store), for (final o in _opps) o.name]);
    final face = TargetFace.byCode(widget.format.faceCode);
    final auto = _level == 'auto';
    final byNorms = _level == 'norms';
    final byTraining = _level == 'training';
    final rng = math.Random();

    // Источник уровня ботов (отзыв владельца 24.11): по умолчанию «Авто».
    // Вид оружия и изготовка уже в самой истории: мишень = вид оружия,
    // изготовка — из названия упражнения; финал 10 м стреляется стоя.
    final scopeStance = switch (fmt.faceCode) {
      'rifle_10m' || 'pistol_10m' => stanceStanding,
      _ => null,
    };
    final scopedPts = _pointsOf(hist, stance: scopeStance);
    final allPts = _pointsOf(hist);
    // Данные конкретной изготовки ценнее общих: фильтруем по изготовке финала,
    // если по ней достаточно выстрелов.
    final primary = scopedPts.length >= 20 ? scopedPts : allPts;
    final primaryStats = byNorms
        ? _normStats(store.db, face)
        : primary.length >= 20
            ? (auto
                ? _calibratedStats(primary, face)
                : ShotStats.fromPoints(primary))
            : (byTraining
                ? _fallback
                : (auto ? _normStats(store.db, face) : _fallback));

    // Отзыв 26 №18: сложность — это «область результата» (средний выстрел,
    // который показывают боты), а не абстрактный множитель.
    // 1) Нормативы разряда задают базовую область, если анализа тренировок
    //    ещё нет (мало выстрелов на этой мишени/изготовке).
    // 2) Анализ тренировок (≥20 зачётных выстрелов) сужает область вокруг
    //    среднего результата спортсмена.
    // 3) Уровни: лёгкие / нормальные / сложные — сдвиг и ширина области
    //    относительно якоря; «Разные» — равномерно по всей области.
    // 4) Ручная — отключает области (кольца на мишени, см. manual_rings_dialog).
    final myAvg = primary.length >= 20 ? _avgOf(primary, face) : 0.0;
    final analysis = primary.length >= 20;
    final anchor = analysis
        ? myAvg
        : RankNorms.averageFor(face.code, UserProfile.rankOf(store.db));
    final w = analysis ? 0.2 : 0.35;
    List<double>? targets;
    switch (_level) {
      case 'easy':
        targets = [for (var i = 0; i < 7; i++) anchor - 2 * w + 1.6 * w * i / 6];
      case 'medium':
        targets = [for (var i = 0; i < 7; i++) anchor - w + 2 * w * i / 6];
      case 'hard':
        targets = [for (var i = 0; i < 7; i++) anchor + 0.4 * w + 1.6 * w * i / 6];
      case 'mixed':
        targets = [for (var i = 0; i < 7; i++) anchor - 1.5 * w + 3 * w * i / 6];
      default:
        targets = null; // auto / ручная — без переопределения области
    }

    // 3P: у каждой изготовки свой уровень (отзыв владельца 24.11).
    final Map<String, ShotStats> byStance = fmt.faceCode == 'rifle_50m'
        ? {
            for (final e in stanceCorrection.entries)
              e.key: _stanceStats(
                stancePts: _pointsOf(hist, stance: e.key),
                overall: primaryStats,
                corr: e.value,
                calibrated: auto,
                face: face,
              ),
          }
        : const {};

    final competitors = [
      FinalCompetitor('me', _myName(store), isUser: true),
      for (var i = 0; i < 7; i++) FinalCompetitor('b$i', '${_opps[i].name} (Bot)'),
    ];
    final controller = FinalRunController(
      startWithTest: true,
      format: fmt,
      face: face,
      engine: FinalEngine(fmt, competitors),
      userId: 'me',
      bots: {
        for (var i = 0; i < 7; i++)
          'b$i': _makeBot(
            i,
            primaryStats,
            targets == null ? null : targets[i],
            face,
            math.Random(rng.nextInt(1 << 30)),
            _sessionStatsOf(hist, stance: scopeStance),
            byStance,
          ),
      },
      rng: rng,
    );
    PhaseAnnouncer.custom = FinalsPhrases.load(store.db);
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => FinalRunScreen(controller: controller, store: store, custom: _custom),
    ));
  }

  /// Создаёт бота с учётом отзыва 26 №18. [targetAvg] — точка в «области
  /// результата» (средний выстрел бота) для уровней лёгкие/нормальные/
  /// сложные/разные; `null` — «Авто»/ручная (статистика уже подобрана).
  /// Статистика калибруется под нужный средний выстрел (`BotShooter.calibrated`),
  /// поэтому множители сложности не применяются — бот стреляет в заданной области.
  BotShooter _makeBot(
    int i,
    ShotStats primaryStats,
    double? targetAvg,
    TargetFace face,
    math.Random rng,
    List<ShotStats> sessions,
    Map<String, ShotStats> byStance,
  ) {
    final champ = _opps[i].stats;
    if (champ != null) {
      return _createBotShooter(champ, BotDifficulty.medium, face, rng, null, sessions, byStance);
    }
    if (_level == 'manual') {
      return _createBotShooter(primaryStats, BotDifficulty.manual, face, rng, null, sessions, byStance);
    }
    if (targetAvg != null) {
      final st = BotShooter.calibrated(
          primaryStats, targetAvg.clamp(0.1, face.maxScore - 0.05).toDouble(), face);
      return BotShooter(st, BotDifficulty.auto, face, rng,
          sessions: sessions, byStance: byStance);
    }
    // «Авто»: статистика уже подобрана под спортсмена (анализ тренировок)
    // или под разряд/норматив — бот стреляет по ней.
    return BotShooter(primaryStats, BotDifficulty.auto, face, rng,
        sessions: sessions, byStance: byStance);
  }

  BotShooter _createBotShooter(
    ShotStats stats,
    BotDifficulty diff,
    TargetFace face,
    math.Random rng,
    BotDifficulty? autoOverride,
    List<ShotStats> sessions,
    Map<String, ShotStats> byStance,
  ) {
    if (_level == 'manual') {
      return BotShooter(stats, BotDifficulty.manual, face, rng,
        sessions: sessions,
        manualMinShot: _manualMinShot,
        manualMaxShot: _manualMaxShot,
        manualStp: _manualStp,
        manualDispersionDeg: _manualDispersion,
        // Отзыв 26 №18: ручная сложность — два кольца на мишени.
        manualGroupRadiusMm: _groupR(face),
        manualFlyerRadiusMm: _flyerR(face),
      );
    }
    return BotShooter(stats, autoOverride ?? diff, face, rng,
        sessions: sessions, byStance: byStance);
  }

  /// ИИ подбирает параметры ручной сложности по истории тренировок на этой
  /// мишени (отзыв 16.11: «возможность создать уровень сложности с помощью ИИ»).
  Future<void> _generateAiDifficulty(AppDataStore store) async {
    final ai = AiSettings(store.db);
    if (ai.apiKey.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Добавьте ключ API в настройках ИИ'))));
      return;
    }
    final face = TargetFace.byCode(widget.format.faceCode);
    final hist = _sessionHistory(store);
    final enough = _pointsOf(hist).length >= 20;
    final stats = enough ? ShotStats.fromPoints(_pointsOf(hist)) : _fallback;

    final prompt = '''
Формат финала: ${tr(widget.format.nameKey)} (мишень ${face.name}), ${widget.format.finalists} финалистов.
${enough ? 'У спортсмена ${_pointsOf(hist).length} тренировочных выстрелов: СТП (${stats.mx.toStringAsFixed(1)}, ${stats.my.toStringAsFixed(1)}), разброс X ${stats.sx.toStringAsFixed(1)}, Y ${stats.sy.toStringAsFixed(1)}.' : 'У спортсмена мало выстрелов (${_pointsOf(hist).length}) — бери типичные значения для этой мишени.'}
Подбери сложность семи ботов: min_shot и max_shot — значение выстрела (0.0–10.9),
stp — сколько выстрелов до пика формы (1–30), dispersion_deg — направление смещения группы в градусах (-180…180).
''';

    try {
      final service = AiService(ai);
      final reply = await service.ask(
        systemPrompt: 'Ты тренер по пулевой стрельбе. Отвечай только JSON без пояснений.',
        contextBlock: prompt,
        history: const [],
        json: true,
      );
      final start = reply.text.indexOf('{');
      final end = reply.text.lastIndexOf('}');
      if (start < 0 || end <= start) throw const FormatException('no json');
      final data = jsonDecode(reply.text.substring(start, end + 1)) as Map<String, dynamic>;
      setState(() {
        _manualMinShot = (data['min_shot'] as num).toDouble().clamp(0.0, 10.9);
        _manualMaxShot = (data['max_shot'] as num).toDouble().clamp(_manualMinShot, 10.9);
        _manualStp = (data['stp'] as num).toDouble().clamp(1.0, 30.0);
        _manualDispersion = (data['dispersion_deg'] as num).toDouble().clamp(-180.0, 180.0);
        // Ответ ИИ (значения выстрелов) переводим в кольца на мишени:
        // лучшее значение — граница кольца кучности, худшее — кольца отрывов.
        double radiusOf(double score) {
          final ring = score.floor().clamp(0, 10);
          final decimal = ((score - ring) * 10).round().clamp(0, 9);
          return radiusForScore(ring, decimal, face);
        }
        final gr = radiusOf(_manualMaxShot).clamp(1.0, face.faceRadiusMm * 0.9).toDouble();
        final fr = radiusOf(_manualMinShot).clamp(gr + 1, face.faceRadiusMm * 0.92).toDouble();
        _manualGroupR = gr;
        _manualFlyerR = math.max(gr + 1, fr);
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Параметры загружены от ИИ'))));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Ошибка ИИ: {e}', {'e': e.toString()}))));
    }
  }

  /// Выбор чемпиона из таблицы и замена им одного из участников.
  Future<void> _addChampion(AppDataStore store) async {
    final list = await ChampionsService(ChatAuthService(store.db)).champions(widget.format.id);
    if (!mounted) return;
    if (list.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('В таблице пока нет чемпионов'))));
      return;
    }
    final champ = await showGlassSheet<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => ListView(children: [
        for (final r in list)
          ListTile(
            title: Text('${r['display_name']}'),
            trailing: Text((r['total'] as num).toStringAsFixed(1)),
            onTap: () => Navigator.pop(ctx, r),
          ),
      ]),
    );
    if (champ == null || !mounted) return;
    // Восьмой участник не помещается: предлагаем убрать лишнего.
    final slot = await showGlassDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Максимум 8 участников')),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(shrinkWrap: true, children: [
            Text(tr('Выберите, кого убрать, чтобы добавить {n}', {'n': champ['display_name']})),
            for (var i = 0; i < _opps.length; i++)
              ListTile(
                dense: true,
                title: Text(_opps[i].name),
                subtitle: Text(_opps[i].stats == null ? tr('Бот') : tr('Чемпион')),
                trailing: const Icon(Icons.delete_outline),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Отмена')))],
      ),
    );
    if (slot == null) return;
    final st = champ['stats'] as Map<String, dynamic>;
    double n(String k) => (st[k] as num).toDouble();
    final oldChampName = _opps[slot].name;
    setState(() => _opps[slot] = _Opp('${champ['display_name']}',
        stats: ShotStats(n('mx'), n('my'), n('sx'), n('sy'), (st['n'] as num).toInt())));
    if (mounted) VoicePacks.onOpponentRenamed(context.read<AppDataStore>().db, oldName: oldChampName, newName: '${champ['display_name']}');
  }

  Widget _stepper(String label, int value, int min, int max, void Function(int) set, {int step = 1}) => Row(children: [
        Expanded(child: Text(label)),
        IconButton(
          icon: const Icon(Icons.remove_circle_outline),
          onPressed: value - step < min ? null : () => setState(() => set(value - step)),
        ),
        SizedBox(width: 40, child: Text('$value', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
        IconButton(
          icon: const Icon(Icons.add_circle_outline),
          onPressed: value + step > max ? null : () => setState(() => set(value + step)),
        ),
      ]);

  /// Переименование соперника (удержание на строке).
  Future<void> _rename(int i) async {
    final ctl = TextEditingController(text: _opps[i].name);
    final name = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Имя соперника')),
        content: TextField(controller: ctl, autofocus: true, textCapitalization: TextCapitalization.words),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: Text(tr('Сохранить'))),
        ],
      ),
    );
    ctl.dispose();
    if (name == null || name.isEmpty) return;
    final old = _opps[i].name;
    setState(() => _opps[i] = _Opp(name, stats: _opps[i].stats));
    // Имя бота изменено: старые записи диктора удаляются, фразы с новым именем озвучиваются заново.
    if (mounted) VoicePacks.onOpponentRenamed(context.read<AppDataStore>().db, oldName: old, newName: name);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<AppDataStore>();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final f = widget.format;
    final hist = _sessionHistory(store);
    final enough = _pointsOf(hist).length >= 20;
    Widget chips<T>(List<(T, String)> items, T value, ValueChanged<T> onPick) => Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final it in items)
              ChoiceChip(label: Text(it.$2), selected: it.$1 == value, onSelected: (_) => setState(() => onPick(it.$1))),
          ],
        );
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr(f.nameKey), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
        // Отзыв 19: «ИИ подбор сложности» спрятан в меню из трёх точек —
        // кнопка занимала целую строку в форме ручной сложности.
        actions: [
          PopupMenuButton<String>(
            tooltip: tr('Ещё'),
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              if (v == 'ai') {
                if (_level != 'manual') {
                  setState(() => _level = 'manual');
                }
                _generateAiDifficulty(store);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'ai',
                child: Row(children: [
                  const Icon(Icons.auto_awesome, size: 18),
                  const SizedBox(width: 8),
                  Text(tr('ИИ подбор сложности')),
                ]),
              ),
            ],
          ),
        ],
      ),
      body: AppBackdrop(kind: 'finals', child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + GlassHeader.height + 8, 16, 16),
              children: [
                // Отзыв 26 №3: незавершённый финал, с которого вышли, можно
                // продолжить с того же места (пока приложение открыто).
                if (suspendedFinals[f.id] != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                          tr('Незавершённый финал: {n} выстр. — можно продолжить с того же места', {
                            'n': suspendedFinals[f.id]!.controller.shots.length,
                          }),
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: cs.onPrimaryContainer),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () {
                          final s = suspendedFinals.remove(f.id);
                          if (s == null) return;
                          s.controller.resume();
                          Navigator.of(context).pushReplacement(MaterialPageRoute(
                            builder: (_) => FinalRunScreen(
                                controller: s.controller,
                                store: store,
                                custom: s.custom,
                                resumed: true),
                          ));
                        },
                        child: Text(tr('Продолжить финал')),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 18),
                ],
                // 1. Правила.
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(18)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(f.id == 'rifle_3p_50m' ? tr('По правилам ISSF (п. 6.17.3)') : tr('По правилам ISSF (п. 6.17.2)'), style: theme.textTheme.titleSmall),
                    const SizedBox(height: 6),
                    Text(
                      f.id == 'rifle_3p_50m'
                          ? tr('ISSF 2026: подготовка и пристрелка 5 минут. Открытая фаза 22 минуты — 10 выстрелов с колена, смена положения с пристрелкой, 10 лёжа, смена на стоя (переходы спортсмен выбирает сам, без команд). Затем 2 серии стоя по 5 выстрелов (по 250 с). После 30-го выстрела выбывают двое, дальше 5 одиночных по 50 с: после каждого выбывает самый слабый. Десятые доли, всего 35 выстрелов.')
                          : tr('Подготовка и пристрелка 5 минут, затем две серии по 5 выстрелов (по 250 с) и 14 одиночных выстрелов (по 50 с). Десятые доли. После 12-го выстрела и далее после каждых двух выбывает самый слабый; при ничьей — перестрелка.'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ]),
                ),
                const SizedBox(height: 18),
                // 2. Соперники.
                Text(tr('Соперники (7 ботов)'), style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                // «Авто» — по умолчанию (отзыв владельца 24.11):
                // тренировки спортсмена, а без истории — разряд и нормативы.
                // Отзыв 26: «анализ тренировок происходит всегда, это не
                // отдельный уровень сложности», «непредсказуемый уровень
                // убрать», «чемпионы как уровень сложности убрать (кнопку)»
                // — остались только сами уровни силы ботов и ручной режим.
                chips<String>([
                  ('auto', tr('Авто')),
                  ('mixed', tr('Разные')),
                  ('easy', tr('Лёгкие')),
                  ('medium', tr('Средние')),
                  ('hard', tr('Сложные')),
                  ('manual', tr('Ручная')),
                ], _level, (v) => _level = v),
                const SizedBox(height: 6),
                if (!enough && _level != 'manual' && _level != 'champions' && _level != 'auto')
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cs.errorContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.warning_amber_rounded, color: cs.onErrorContainer, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('Мало ваших тренировок на этой мишени — сила ботов подобрана условно, результат будет приблизительным'),
                            style: TextStyle(color: cs.onErrorContainer, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_level == 'training' || _level == 'norms') ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: _sourceExerciseId,
                    decoration: InputDecoration(
                      labelText: tr('Упражнение-источник'),
                      helperText: tr('Показываются упражнения с той же мишенью'),
                    ),
                    items: [
                      for (final ex in store.exercises
                          .where((e) =>
                              e.targetFaceCode == widget.format.faceCode))
                        DropdownMenuItem(
                            value: ex.id, child: Text(ex.shownName)),
                    ],
                    onChanged: (v) => setState(() => _sourceExerciseId = v),
                  ),
                ],
                const SizedBox(height: 6),
                if (_level == 'manual') ...[
                  // Отзыв 26 №18: ручная сложность — мишень с двумя кольцами
                  // (кучности и отрывов), а не числовые поля.
                  Builder(builder: (ctx) {
                    final face = TargetFace.byCode(widget.format.faceCode);
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        tr('Кольцо кучности: {a} мм · кольцо отрывов: {b} мм', {
                          'a': _groupR(face).toStringAsFixed(1),
                          'b': _flyerR(face).toStringAsFixed(1),
                        }),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.track_changes),
                        label: Text(tr('Настроить кольца на мишени')),
                        onPressed: () async {
                          final res = await showManualRingsDialog(ctx,
                              face: face,
                              groupMm: _groupR(face),
                              flyerMm: _flyerR(face));
                          if (res == null || !mounted) return;
                          setState(() {
                            _manualGroupR = res.$1;
                            _manualFlyerR = res.$2;
                          });
                        },
                      ),
                    ]);
                  }),
                  const SizedBox(height: 6),
                ],
                Text(switch (_level) {
                  'auto' => tr('Авто: по умолчанию. Боты стреляют по вашим тренировкам на этой мишени и изготовке, средний результат бота равен вашему среднему. Если тренировок мало — по разряду из профиля и нормативам.'),
                  'easy' => tr('Лёгкие: область результата ниже вашей — все боты стреляют слабее вашего среднего.'),
                  'medium' => tr('Нормальные: область результата вокруг вашего среднего — боты от чуть слабее до чуть сильнее вас.'),
                  'hard' => tr('Сложные: область результата выше вашей — все боты стреляют сильнее вашего среднего.'),
                  'unpredictable' => tr('Непредсказуемые: в каждом финале у бота случайный «день» — то лучше, то хуже вас, с колебаниями по ходу.'),
                  'manual' => tr('Ручная: на мишени два кольца — кучности (кучные выстрелы ботов) и отрывов (докуда может уйти отрыв). Направление выстрела случайное; чем больше кольцо отрывов, тем дальше и чаще отрывы.'),
                  _ => tr('Боты разной силы: от чуть слабее вас до чуть сильнее.'),
                }, style: theme.textTheme.bodySmall),
                if (_level == 'easy' ||
                    _level == 'medium' ||
                    _level == 'hard' ||
                    _level == 'mixed') ...[
                  const SizedBox(height: 4),
                  Text(
                    _resultAreaLabel(store, f),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.primary, fontWeight: FontWeight.w600),
                  ),
                ],
                const SizedBox(height: 18),
                // Участники.
                Text(tr('Участники'), style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                for (var i = 0; i < _opps.length; i++)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(_opps[i].stats == null ? Icons.smart_toy_outlined : Icons.emoji_events_outlined, size: 20),
                    title: Text('${_opps[i].name} (Bot)'),
                    onLongPress: () => _rename(i),
                    trailing: _opps[i].stats == null
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            tooltip: tr('Вернуть простого бота'),
                            onPressed: () => setState(() => _opps[i] = _Opp(_names[i])),
                          ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(tr('Удержите соперника, чтобы изменить имя'), style: theme.textTheme.bodySmall),
                ),
                OutlinedButton.icon(
                  onPressed: () => _addChampion(store),
                  icon: const Icon(Icons.add),
                  label: Text(tr('Добавить чемпиона')),
                ),
                const SizedBox(height: 18),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Свой формат финала')),
                  subtitle: Text(tr('Свои серии и время; такой результат не попадает в рейтинг. Публикация обычного финала — в конце, на экране итогов')),
                  value: _custom,
                  onChanged: (v) => setState(() => _custom = v),
                ),
                if (_custom) ...[
                  _stepper(tr('Серий'), _cSeries, 0, 4, (v) => _cSeries = v),
                  _stepper(tr('Выстрелов в серии'), _cPerSeries, 1, 10, (v) => _cPerSeries = v),
                  _stepper(tr('Одиночных выстрелов'), _cSingles, 0, 40, (v) => _cSingles = v),
                  _stepper(tr('Секунд на серию'), _cSeriesSec, 30, 600, (v) => _cSeriesSec = v, step: 10),
                  _stepper(tr('Секунд на выстрел'), _cSingleSec, 10, 120, (v) => _cSingleSec = v, step: 5),
                  _stepper(tr('Секунд на пристрелку'), _cSightingSec, 30, 600, (v) => _cSightingSec = v, step: 10),
                  _stepper(tr('Выбывание после каждых N выстрелов'), _cStep, 1, 5, (v) => _cStep = v),
                  if (_fmt == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(tr('Мало выстрелов: нужно минимум {n}, чтобы выбыли шестеро из восьми', {'n': 6 * _cStep + 1}),
                          style: TextStyle(color: cs.error)),
                    ),
                ],
                const SizedBox(height: 18),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Озвучка рейтингов')),
                  subtitle: Text(tr('Диктор голосом телефона после каждой серии и выстрела')),
                  value: _voice,
                  onChanged: (v) {
                    setState(() => _voice = v);
                    FinalsPrefs.setVoice(store.db, v);
                  },
                ),
                if (_voice)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Озвучка у всех участников')),
                    subtitle: Text(tr('Выключено: говорит только ведущий (если он стреляет — главный из жюри)')),
                    value: _voiceAll,
                    onChanged: (v) {
                      setState(() => _voiceAll = v);
                      FinalsPrefs.setVoiceAll(store.db, v);
                    },
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Модуль озвучки финалов')),
                  subtitle: Text(tr('Включает голосовые пакеты и озвучку в финалах')),
                  value: ModulesSettings.isOn(store.db, AppModule.voice),
                  onChanged: (v) {
                    ModulesSettings.set(store.db, AppModule.voice, v);
                    setState(() {});
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.record_voice_over_outlined),
                  title: Text(tr('Озвучка финалов')),
                  subtitle: Text(tr('Ключ, модель и голос — в настройках ИИ, раздел «Озвучивание»')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const AiSettingsScreen(initialTab: AiSettingsTab.voice))),
                ),
                // 4. Откуда данные ботов.
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: (enough ? cs.primary : cs.error).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(enough ? Icons.insights_outlined : Icons.info_outline, color: enough ? cs.primary : cs.error),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        enough
                            ? tr('Боты стреляют по вашим тренировкам на этой мишени и изготовке (режим «Авто»): {n} выстрелов — средняя точка попадания, направление смещения, разброс; средний результат бота равен вашему среднему. В расчёт идут только упражнения с эмблемой (вкладка «Упражнения»).', {'n': _pointsOf(hist).length})
                            : tr('На этой мишени мало выстрелов в упражнениях, помеченных эмблемой ({n}). В режиме «Авто» боты возьмут средний результат по разряду из вашего профиля и нормативам; после 20 выстрелов — по вашим. Эмблема «учитывать в расчёте ботов» ставится у упражнения.', {'n': _pointsOf(hist).length}),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ]),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  onPressed: _fmt == null ? null : () => _start(store),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(tr('Начать финал')),
                ),
              ),
            ),
          ),
        ],
      )),
    );
  }
}

class _Opp {
  final String name;
  final ShotStats? stats; // null — обычный бот по вашим тренировкам
  _Opp(this.name, {this.stats});
}

extension on _FinalsScreenState {
  Future<void> _hostFinal(BuildContext context) async {
    final f = await showGlassSheet<FinalFormat>(
      context: context,
      builder: (ctx) => ListView(children: [
        for (final f in FinalFormat.all) ListTile(title: Text(tr(f.nameKey)), onTap: () => Navigator.pop(ctx, f)),
      ]),
    );
    if (f == null || !context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FinalsLobbyScreen(format: f)));
  }
}

/// Приглашения в чужие финалы и вход в идущие.
class _Invites extends StatefulWidget {
  final AppDataStore store;
  const _Invites({required this.store});

  @override
  State<_Invites> createState() => _InvitesState();
}

class _InvitesState extends State<_Invites> {
  List<FinalsInvite> _list = [];
  Timer? _listen;

  /// «Ждать приглашение»: пока экран открыт, входящие запрашиваются каждые 3 секунды,
  /// и приглашение от ведущего всплывает почти сразу (без этого — раз в десятки секунд).
  void _setListening(bool v) {
    _listen?.cancel();
    _listen = null;
    if (!v) return;
    final db = widget.store.db;
    final auth = ChatAuthService(db);
    if (!auth.isSignedIn) return;
    final sync = ChatSyncService(auth, ChatMessagesRepository(db));
    Future<void> tick() async {
      try {
        await sync.pollIncoming();
      } catch (_) {}
      if (!mounted) return;
      setState(() => _list = FinalsInviteStore.pending(db));
      await offerFinalInvites(context, widget.store);
    }

    tick();
    _listen = Timer.periodic(const Duration(seconds: 3), (_) => tick());
  }

  @override
  void dispose() {
    _listen?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _list = FinalsInviteStore.pending(widget.store.db);
    // Тихий опрос входящих, пока экран открыт (без кнопки-переключателя).
    if (ChatAuthService(widget.store.db).isSignedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setListening(true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Отзыв 19: переключатель «Ждать приглашение» убран — приглашение и
    // так приходит в мессенджере; опрос идёт сам, пока открыт экран финалов.
    return Column(children: [
      for (final i in _list)
        Card(
          child: ListTile(
            leading: const Icon(Icons.mail_outline),
            title: Text(tr('Приглашение в финал')),
            subtitle: Text(switch (i.role) {
              // «Финалист» — только про попадание в финал (владелец 24.11 п.5);
              // coach — тренер, у главного судьи — его подпись.
              FinalsRole.athlete => tr('Вы — финалист'),
              FinalsRole.helper => tr('Вы — помощник'),
              FinalsRole.coach => i.chief ? tr('Вы — главный судья') : tr('Вы — тренер'),
              FinalsRole.spectator => tr('Вы — зритель'),
            }),
            trailing: FilledButton(
              onPressed: () async {
                await joinFinal(context, widget.store, i);
                if (mounted) setState(() => _list = FinalsInviteStore.pending(widget.store.db));
              },
              child: Text(tr('Войти')),
            ),
          ),
        ),
    ]);
  }
}

/// Табло публичных финалов: готовятся, идут, окончены. Зритель входит одним нажатием.
class _PublicBoard extends StatefulWidget {
  final AppDataStore store;
  const _PublicBoard({required this.store});

  @override
  State<_PublicBoard> createState() => _PublicBoardState();
}

class _PublicBoardState extends State<_PublicBoard> {
  late final FinalsBoardService _svc = FinalsBoardService(ChatAuthService(widget.store.db));
  List<FinalsBoardRow> _rows = [];
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _load();
    _t = Timer.periodic(const Duration(seconds: 20), (_) => _load());
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final l = await _svc.list();
    if (mounted) setState(() => _rows = l);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_rows.isEmpty) {
      // Пустое табло раньше просто исчезало, и было непонятно, есть ли вообще
      // публичные финалы и как их смотреть (отзыв 17.11 17:54).
      return Card(
        margin: const EdgeInsets.only(top: 8, bottom: 4),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Публичные финалы'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(
              tr('Сейчас публичных финалов нет. Свой финал можно сделать публичным при создании — он появится здесь, и любой сможет смотреть его в приложении или по ссылке на страницу (кнопка «Ссылка» в карточке финала).'),
              style: theme.textTheme.bodySmall,
            ),
          ]),
        ),
      );
    }
    String formatName(FinalsBoardRow r) =>
        tr(FinalFormat.all.firstWhere((f) => f.id == r.formatId, orElse: () => FinalFormat.airRifle10m).nameKey);

    Future<void> details(FinalsBoardRow r) => showGlassDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(formatName(r)),
            content: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if (r.region.isNotEmpty) Text(r.region, style: theme.textTheme.bodySmall),
                if (r.stance.isNotEmpty || r.caliber.isNotEmpty)
                  Text([
                    if (r.stance.isNotEmpty) tr('Изготовка: {s}', {'s': r.stance}),
                    if (r.caliber.isNotEmpty) tr('Калибр: {c}', {'c': r.caliber}),
                  ].join(' · '), style: theme.textTheme.bodySmall),
                if (r.status == 'live') Text(tr('Пройдено {p}% (пристрелка не в счёт)', {'p': r.pct}), style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                // Список жюри на табло подписывается «Жюри», а не «Судья» (владелец 24.11 п.5).
                Text(tr('Жюри'), style: theme.textTheme.labelLarge),
                Text(r.jury.isEmpty ? '—' : r.jury.join(', ')),
                const SizedBox(height: 8),
                Text(tr('Участники'), style: theme.textTheme.labelLarge),
                Text(r.athletes.isEmpty ? '—' : r.athletes.join(', ')),
                if (r.status == 'finished' && r.top.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(tr('Итог'), style: theme.textTheme.labelLarge),
                  for (final t in r.top) Text('${t['place']}. ${t['name']}  ${(t['total'] as num).toStringAsFixed(1)}'),
                ],
              ]),
            ),
            actions: [
              // Ссылка на публичную страницу для зрителей (владелец 24.11:
              // смотреть финал в реальном времени без видео — web/final.html).
              // Раньше страница была, но добраться до неё из приложения было
              // нечем: ссылку негде было взять.
              TextButton.icon(
                onPressed: () {
                  final url = '$_publicBoardBase?id=${r.id}';
                  Clipboard.setData(ClipboardData(text: url));
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('Ссылка для зрителей скопирована'))),
                  );
                },
                icon: const Icon(Icons.link, size: 18),
                label: Text(tr('Ссылка')),
              ),
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Закрыть'))),
              if (r.status != 'finished')
                FilledButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    joinPublicFinal(context, widget.store, r);
                  },
                  child: Text(tr('Смотреть')),
                ),
            ],
          ),
        );

    Widget group(String title, String status) {
      final list = [for (final r in _rows) if (r.status == status) r];
      if (list.isEmpty) return const SizedBox.shrink();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 8, bottom: 4), child: Text(title, style: theme.textTheme.labelLarge)),
        for (final r in list)
          Card(
            child: ListTile(
              leading: Icon(switch (status) {
                'live' => Icons.sensors,
                'finished' => Icons.emoji_events_outlined,
                _ => Icons.hourglass_empty,
              }),
              title: Text(formatName(r)),
              subtitle: Text([
                r.region.isNotEmpty ? r.region : r.hostName,
                if (r.stance.isNotEmpty) r.stance,
                if (r.caliber.isNotEmpty) r.caliber,
                if (status == 'live') tr('пройдено {p}%', {'p': r.pct}),
              ].join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => details(r),
            ),
          ),
      ]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 8),
      Text(tr('Публичные финалы'), style: theme.textTheme.titleSmall),
      group(tr('Готовятся'), 'preparing'),
      group(tr('Идут'), 'live'),
      group(tr('Окончены'), 'finished'),
    ]);
  }
}
