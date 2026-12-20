import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/demo_mode.dart';
import '../../../services/realtime_client.dart';
import 'cheers.dart';
import 'final_run.dart';

/// Канал совместного финала: «хозяин» шлёт состояние, участники — выстрелы.
abstract class FinalsChannel {
  void Function(String event, Map<String, dynamic> payload)? onMessage;
  void Function()? onClosed;
  Future<bool> join();
  bool send(String event, Map<String, dynamic> payload);
  void close();
}

/// Канал поверх Supabase Realtime (приватный Broadcast `final:<session>`),
/// тот же клиент, что у живого чата.
class RealtimeFinalsChannel implements FinalsChannel {
  RealtimeFinalsChannel({
    required String baseUrl,
    required String anonKey,
    required String sessionId,
    required String userId,
    required this.token,
    bool isPrivate = true,
  }) : _client = RealtimeChannelClient(
          baseUrl: baseUrl,
          anonKey: anonKey,
          topic: 'final:$sessionId',
          presenceKey: userId,
          private: isPrivate,
        );

  final RealtimeChannelClient _client;
  final Future<String?> Function() token;

  @override
  void Function(String event, Map<String, dynamic> payload)? onMessage;
  @override
  void Function()? onClosed;

  @override
  Future<bool> join() async {
    final t = await token();
    if (t == null) {
      DemoMode.sendError('Finals realtime join', 'нет токена мессенджера');
      return false;
    }
    _client.onBroadcast = (e, p) => onMessage?.call(e, p);
    _client.onClosed = () => onClosed?.call();
    final ok = await _client.join(t);
    // Тихо сообщаем разработчику, если подключиться к каналу не удалось (причина «ждём ведущего»).
    if (!ok) DemoMode.sendError('Finals realtime join', 'канал не открылся ');
    return ok;
  }

  @override
  bool send(String event, Map<String, dynamic> payload) =>
      _client.sendBroadcast(event, payload);

  @override
  void close() => _client.close();
}

/// Пара каналов в памяти (тесты и локальная отладка).
class MemoryFinalsChannel implements FinalsChannel {
  MemoryFinalsChannel._();
  MemoryFinalsChannel? _peer;
  bool closed = false;

  static (MemoryFinalsChannel, MemoryFinalsChannel) pair() {
    final a = MemoryFinalsChannel._(), b = MemoryFinalsChannel._();
    a._peer = b;
    b._peer = a;
    return (a, b);
  }

  @override
  void Function(String event, Map<String, dynamic> payload)? onMessage;
  @override
  void Function()? onClosed;

  @override
  Future<bool> join() async => true;

  @override
  bool send(String event, Map<String, dynamic> payload) {
    if (closed) return false;
    final peer = _peer;
    // Доставка асинхронна, как по сети; копия, чтобы не делить объекты.
    scheduleMicrotask(
        () => peer?.onMessage?.call(event, Map<String, dynamic>.from(payload)));
    return true;
  }

  @override
  void close() {
    closed = true;
    onClosed?.call();
  }
}

/// Снимок состояния финала для участников.
class FinalsSnapshot {
  final Map<String, dynamic> data;
  FinalsSnapshot(this.data);

  String get phase => data['phase'] as String;
  int get secondsLeft => data['left'] as int;
  String get round => data['round'] as String;
  int get roundSeconds => data['rs'] as int;
  int get roundLimit => data['rl'] as int;
  bool get paused => data['paused'] == true;

  /// Сколько зачётных выстрелов уже записано (0 — первая пауза после
  /// пристрелки). `null` — снимок старого ведущего, поля нет.
  int? get shotsPlayed => data['ns'] as int?;
  int get shotsPerShooter => data['spp'] as int;
  String get face => data['face'] as String;
  String get format => data['fmt'] as String;

  /// Связь тиров: тир → [на связи, всего].
  Map<String, List<int>> get siteStatus => {
        for (final e in ((data['sites'] as Map?) ?? const {}).entries)
          '${e.key}': [for (final v in (e.value as List)) (v as num).toInt()],
      };
  int get siteCount => siteStatus.length;
  List<Map<String, dynamic>> get rows =>
      (data['rows'] as List).cast<Map<String, dynamic>>();

  Map<String, dynamic>? row(String id) {
    for (final r in rows) {
      if (r['id'] == id) return r;
    }
    return null;
  }

  static FinalsSnapshot of(FinalRunController c) {
    final live = c.live;
    final lastShot = <String, RunShot>{};
    final pts = <String, List<List<double>>>{};
    for (final s in c.shots) {
      if (!s.shootOff) {
        lastShot[s.who] = s;
        (pts[s.who] ??= []).add([s.x, s.y]);
      }
    }
    return FinalsSnapshot({
      'phase': c.phase.name,
      'left': c.secondsLeft,
      'round': c.roundLabel,
      'rs': c.roundSeconds,
      'rl': c.roundLimit,
      'paused': c.paused,
      'spp': c.shotsPerShooter,
      'face': c.face.code,
      'fmt': c.format.id,
      'vm': c.voiceAll ? 'all' : 'chief',
      'hs': c.hostSilent,
      'ch': c.chiefHint,
      'pub': c.isPublic,
      'rid': c.roundId,
      'ns': c.shots.length,
      'sites': c.siteStatus,
      'pb': c.pausedBy,
      // Сообщение о лимите пауз (ISSF 2026: не больше двух, не дольше 120 с) —
      // показывается у всех во время паузы.
      if (c.pauseNotice != null) 'pn': c.pauseNotice,
      'aw': c.missingIds,
      // В конце финала участникам уходят все выстрелы с координатами — из них у каждого собирается протокол.
      if (c.phase == RunPhase.finished)
        'shots': [for (final s in c.shots) s.toJson()],
      'rows': [
        for (final r in live)
          {
            'id': r.c.id,
            'name': r.c.name,
            // Стартовый номер (жеребьёвка после пристрелки, ISSF 2026 / владелец 24.11).
            if (c.startNumbers[r.c.id] != null) 'no': c.startNumbers[r.c.id],
            if (c.sites[r.c.id] != null) 'site': c.sites[r.c.id],
            'human': c.humans.contains(r.c.id),
            'active': r.c.active,
            'place': r.c.place,
            'total': r.total,
            'avg': r.avg,
            'shots': r.shots,
            if (lastShot[r.c.id] != null)
              'last': [lastShot[r.c.id]!.x, lastShot[r.c.id]!.y],
            if (pts[r.c.id] != null) 'pts': pts[r.c.id],
            if (c.humans.contains(r.c.id))
              'staged': [
                for (final st in c.stagedOf(r.c.id)) [st.x, st.y]
              ],
            if (c.humans.contains(r.c.id)) 'can': c.canShootFor(r.c.id),
            // Отзыв владельца 24.11: чем занят бот — отдых/прицеливание,
            // перезарядка. Поле необязательное, гости прошлых версий его
            // просто игнорируют, протокол не ломается.
            if (!c.humans.contains(r.c.id)) 'botst': c.botStageOf(r.c.id),
          }
      ],
    });
  }
}

/// «Хозяин» финала: считает его у себя и раздаёт состояние; выстрелы
/// участников применяет, проверив права (роль автора → за кого можно).
class FinalsHost {
  FinalsHost({
    required this.controller,
    required this.channel,
    required this.allowed,
    this.canControl,
    this.onHello,
    this.isFull,
    this.canPause,
    this.onSeen,
    this.cheerName,
    this.onCheer,
    this.onChat,
  }) {
    channel.onMessage = _onMessage;
    controller.addListener(_scheduleBroadcast);
  }

  final FinalRunController controller;
  final FinalsChannel channel;

  /// Права: для автора ([author], id пользователя) — за кого он может стрелять;
  /// `null` — за любого (тренер, хозяин).
  final Set<String>? Function(String author) allowed;

  /// Кто может подавать команды («Далее»). По умолчанию никто, кроме хозяина
  /// на его же телефоне (он жмёт кнопку напрямую).
  final bool Function(String author)? canControl;

  bool _pending = false;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  /// Не чаще раза в 150 мс; последнее состояние всегда уходит.
  /// Не чаще раза в [minInterval]: при сотне зрителей ведущий шлёт реже, чтобы не упереться в лимит сообщений.
  Duration minInterval = const Duration(milliseconds: 150);

  void _scheduleBroadcast() {
    if (_pending) return;
    _pending = true;
    final wait = minInterval - DateTime.now().difference(_last);
    Timer(wait.isNegative ? Duration.zero : wait, () {
      _pending = false;
      broadcast();
    });
  }

  void broadcast() {
    _last = DateTime.now();
    channel.send('state', FinalsSnapshot.of(controller).data);
  }

  /// Проверка приглашения при подключении гостя ([author] — его токен); `false` — отказ.
  final bool Function(String author, String name)? onHello;

  /// Устройство подало признак жизни (любое сообщение или `ping`) — для статуса связи тиров.
  final void Function(String author)? onSeen;

  /// Кто может остановить время (спортсмен при неисправности, судья).
  final bool Function(String author)? canPause;

  /// Мест для зрителей нет (сообщается в отказе).
  final bool Function()? isFull;

  /// Финал завершён: гости узнают об этом, их приглашения перестают работать.
  void end() => channel.send('ended', const {});

  /// Имя участника по токену (`null` — токена нет, кричалка не принимается).
  final String? Function(String author)? cheerName;

  /// Кричалка принята (показать и у ведущего).
  final void Function(String name, String kind)? onCheer;
  final Map<String, DateTime> _lastCheer = {};

  /// Сообщение общего чата зрителей принято (показать всем).
  final void Function(String name, String text)? onChat;
  final Map<String, DateTime> _lastChat = {};

  void _onMessage(String event, Map<String, dynamic> p) {
    final author = '${p['author']}';
    if (author.isNotEmpty && author != 'null') onSeen?.call(author);
    if (event == 'ping') return;
    if (event == 'pause') {
      // Пауза — по ISSF 2026: спортсмен (неисправность) или судья ([canPause]);
      // лимит числа и длительности проверяет контроллер ([FinalRunController.pause]).
      if (canPause?.call(author) == true && !controller.paused) {
        controller.pausedBy = cheerName?.call(author);
        controller.pause();
      }
      return;
    }
    if (event == 'resume') {
      if (canControl?.call(author) == true) controller.resume();
      return;
    }
    if (event == 'cheer') {
      final name = cheerName?.call(author);
      final kind = '${p['k']}';
      if (name == null || !CheerFeed.kinds.containsKey(kind)) return;
      final now = DateTime.now();
      final last = _lastCheer[author];
      if (last != null &&
          now.difference(last) < const Duration(milliseconds: 1500))
        return; // не чаще раза в 1,5 с
      _lastCheer[author] = now;
      final shown = name.length > 24 ? name.substring(0, 24) : name;
      channel.send('cheer', {'name': shown, 'k': kind});
      onCheer?.call(shown, kind);
      return;
    }
    if (event == 'chat') {
      // Общий чат зрителей: только от того, кто в финале, не чаще раза в
      // 1,5 с и не длиннее AudienceFeed.maxText.
      final name = cheerName?.call(author);
      if (name == null) return;
      final text = AudienceFeed.clean('${p['t']}');
      if (text == null) return;
      final now = DateTime.now();
      final last = _lastChat[author];
      if (last != null && now.difference(last) < AudienceFeed.minGap) return;
      _lastChat[author] = now;
      final shown = name.length > 24 ? name.substring(0, 24) : name;
      channel.send('chat', {'name': shown, 't': text});
      onChat?.call(shown, text);
      return;
    }
    if (event == 'hello') {
      if (onHello?.call(author, '${p['name'] ?? ''}') == false) {
        channel.send(
            'denied', {'to': author, if (isFull?.call() == true) 'full': true});
        return;
      }
      broadcast(); // подключившийся сразу получает состояние
      return;
    }
    if (event == 'next') {
      if (canControl?.call(author) == true) controller.advance();
      return;
    }
    if (event == 'exclude') {
      if (canControl?.call(author) == true) controller.exclude('${p['who']}');
      return;
    }
    final who = '${p['who']}';
    final scope = allowed(author);
    if (scope != null && !scope.contains(who)) return; // чужой выстрел — игнор
    switch (event) {
      case 'shot':
        // Выстрел из прошлого раунда (долго шёл по сети) в новый не засчитываем; в своём раунде — в том числе после «Стоп».
        final rid = p['rid'];
        if (rid is int && rid != controller.roundId) return;
        controller.submitShotFor(
            who, (p['x'] as num).toDouble(), (p['y'] as num).toDouble());
      case 'undo':
        controller.undoShotFor(who);
      case 'miss':
        controller.markMiss(who);
    }
  }

  void dispose() {
    controller.removeListener(_scheduleBroadcast);
    channel.close();
  }
}

/// Участник финала (спортсмен, тренер, помощник): получает состояние и шлёт
/// выстрелы хозяину.
class FinalsGuest extends ChangeNotifier {
  FinalsGuest({required this.channel, required this.userId, this.name = ''}) {
    channel.onMessage = (e, p) {
      if (e == 'state') {
        snapshot = FinalsSnapshot(p);
        notifyListeners();
      } else if (e == 'cheer') {
        onCheer?.call('${p['name']}', '${p['k']}');
      } else if (e == 'chat') {
        onChat?.call('${p['name']}', '${p['t']}');
      } else if (e == 'ended') {
        ended = true;
        notifyListeners();
      } else if (e == 'denied' && p['to'] == userId) {
        denied = true;
        deniedFull = p['full'] == true;
        notifyListeners();
      }
    };
  }

  final FinalsChannel channel;
  final String userId;
  final String name;
  FinalsSnapshot? snapshot;

  /// Чужая кричалка (показать на экране).
  void Function(String name, String kind)? onCheer;

  /// Чужое сообщение общего чата (показать в ленте).
  void Function(String name, String text)? onChat;

  /// Ведущий завершил финал / не признал приглашение.
  bool ended = false;
  bool denied = false;
  bool deniedFull = false;

  /// Запросить текущее состояние (после входа в канал).
  void hello() =>
      channel.send('hello', {'author': userId, 'who': '', 'name': name});

  bool shoot(String who, double x, double y) => channel.send('shot', {
        'author': userId,
        'who': who,
        'x': x,
        'y': y,
        if (snapshot?.data['rid'] != null) 'rid': snapshot!.data['rid']
      });

  /// Остановить время (по правилам — при неисправности); продолжает судья.
  bool pause() => channel.send('pause', {'author': userId});

  Timer? _ping;

  /// Раз в 5 секунд сообщает ведущему, что устройство на связи (статус тира у главного судьи).
  void startPing() {
    _ping?.cancel();
    _ping = Timer.periodic(const Duration(seconds: 5),
        (_) => channel.send('ping', {'author': userId}));
  }

  bool resume() => channel.send('resume', {'author': userId});

  bool cheer(String kind) =>
      channel.send('cheer', {'author': userId, 'k': kind});

  /// Сообщение в общий чат зрителей. Пустое и слишком длинное отсекается здесь
  /// же, чтобы не гонять по сети заведомо непригодное.
  bool chat(String text) {
    final t = AudienceFeed.clean(text);
    if (t == null) return false;
    return channel.send('chat', {'author': userId, 't': t});
  }

  /// Команда тренера «Далее» (заряжай / старт / стоп).
  bool next() => channel.send('next', {'author': userId, 'who': ''});

  /// «Промах»: выстрел не сделан — записать ноль.
  bool miss(String who) => channel.send('miss', {'author': userId, 'who': who});

  /// Исключить финалиста (только судья/ведущий).
  bool exclude(String who) =>
      channel.send('exclude', {'author': userId, 'who': who});
  bool undo(String who) => channel.send('undo', {'author': userId, 'who': who});

  @override
  void dispose() {
    _ping?.cancel();
    channel.close();
    super.dispose();
  }
}
