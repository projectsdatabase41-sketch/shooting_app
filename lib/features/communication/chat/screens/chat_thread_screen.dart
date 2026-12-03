import '../../../../core/module/module_gate.dart';
import '../../../../services/modules_settings.dart';
import '../../../../widgets/fan_menu.dart';
import '../../../../services/economy_mode.dart';
import '../../../../widgets/glass_route.dart';
import 'package:uuid/uuid.dart';
import '../../../../widgets/linked_text.dart';
import '../../../../widgets/ai_gate.dart';
import '../../../../services/chat_history_transfer.dart';
import '../../../../widgets/app_backdrop.dart';
import 'dart:ui' as ui;
import '../../../../logic/friendly_error.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../../../logic/adaptive_poller.dart';
import '../../../../logic/ai_context.dart';
import '../../../../logic/chat_media_utils.dart';
import '../../../../logic/copy_text.dart';
import '../../../../models/chat_contact.dart';
import '../../../../models/chat_message.dart';
import '../../../../services/ai_service.dart';
import '../../../../services/call_session.dart';
import '../../../../services/ai_settings.dart';
import '../../../../services/chat_auth_service.dart';
import '../../../../services/chat_messages_repository.dart';
import '../../../../services/chat_preferences.dart';
import '../../../../services/chat_presence.dart';
import '../../../../services/voice_recorder.dart';
import '../../../../widgets/circle_video.dart';
import '../../../../widgets/file_chip.dart';
import '../../../../widgets/photo_stack.dart';
import '../../../../screens/photo_gallery_screen.dart';
import '../../../../widgets/voice_bubble.dart';
import '../../../../widgets/voice_recording_indicator.dart';
import '../../../../widgets/audio_file_bubble.dart';
import '../../../../screens/audio_player_screen.dart';
import '../../../../screens/circle_recorder_screen.dart';
import '../../../../widgets/reaction_bar.dart';
import '../../../../screens/attachment_viewer.dart';
import '../../../../logic/save_to_app_folder.dart';
import '../../../../services/message_sound.dart';
import '../../../../services/web_push_token.dart';
import '../../../../services/chat_sync_service.dart';
import '../../../../services/coach_link.dart';
import '../../../../services/demo_mode.dart';
import '../../../../services/p2p_file_transfer.dart';
import '../../../../services/push_service.dart'
    show PushService, pendingCallAckContactId;
import '../../../../widgets/link_signal.dart';
import '../../../../services/chat_translation_service.dart';
import '../../../../services/group_live_session.dart';
import '../../../../services/live_chat_session.dart';
import '../../../../services/remote_config.dart';
import '../../../../state/app_data_store.dart';
import '../../../../finals/finals_invite.dart';
import '../../../../screens/final_room_screens.dart' show joinFinal, finalRoleWord;
import '../../../../widgets/ai_chart_view.dart';
import '../../../../widgets/chat_avatar.dart';
import '../../../../widgets/chat_quick_menu.dart';
import '../../../../widgets/chat_reply_bar.dart';
import '../../../../widgets/empty_state.dart';
import '../../../../widgets/glass_pill.dart';
import '../../../../screens/attachment_compose_screen.dart';
import '../../../../screens/call_screen.dart';
import 'chat_contact_panel_screen.dart';
import 'dart:typed_data' show Uint8List;
import '../../../../screens/photo_viewer_screen.dart';
import '../../../../i18n/i18n.dart';
import '../../../../widgets/messenger_bubble.dart';
import '../../../../services/secure_screen.dart';

/// Переписка с одним контактом. Открытие ветки сразу отмечает входящие
/// прочитанными локально (сервер их к этому моменту уже не хранит — см.
/// `ChatSyncService.pollIncoming`).
class ChatThreadScreen extends StatefulWidget {
  final ChatContact contact;
  final ChatAuthService auth;
  final ChatMessagesRepository repo;
  final ChatSyncService sync;
  final ChatPreferences prefs;

  /// Переписка встроена во вкладку «Тренер» на тренировке: без стрелки
  /// «назад» и кнопки «Свернуть», вместо неё в шапке — колокольчик
  /// «Вызвать тренера» (см. `AthleteCoachChat`).
  final bool embedded;

  const ChatThreadScreen({
    super.key,
    this.embedded = false,
    required this.contact,
    required this.auth,
    required this.repo,
    required this.sync,
    required this.prefs,
  });

  @override
  State<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends State<ChatThreadScreen>
    with WidgetsBindingObserver {
  late ChatContact _contact = widget.contact;
  final _input = TextEditingController();
  // Лента на scrollable_positioned_list: умеет прыгать к сообщению по
  // номеру (поиск по чату) при сообщениях разной высоты.
  final _itemCtl = ItemScrollController();
  final _itemPos = ItemPositionsListener.create();
  PollLoop? _pollLoop;
  LiveChatSession? _live;
  GroupLiveSession? _groupLive;
  List<ChatMessage> _messages = [];

  /// Кто последний в своей минуте: время показываем только у него, иначе
  /// подряд идущие сообщения повторяют одно и то же «14:32» (отзыв 19.11).
  static final Set<String> _lastInMinute = {};
  static bool showsTime(String id) => _lastInMinute.contains(id);

  void _recomputeLastInMinute() {
    _lastInMinute.clear();
    for (var i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      final next = i + 1 < _messages.length ? _messages[i + 1] : null;
      final a = m.createdAt.toLocal();
      final b = next?.createdAt.toLocal();
      if (b == null ||
          a.year != b.year ||
          a.month != b.month ||
          a.day != b.day ||
          a.hour != b.hour ||
          a.minute != b.minute) {
        _lastInMinute.add(m.id);
      }
    }
  }

  // «Стопки» фото: несколько подряд идущих фото от одного человека показываются
  // одним блоком (ведущий — последнее фото, остальные скрыты, индексы ленты те же).
  late final CoachLink _coachLink = CoachLink(
    db: context.read<AppDataStore>().db,
    auth: widget.auth,
    repo: widget.repo,
    sync: widget.sync,
  );

  /// Служебные шаги «подключение тренера» (выдать доступ / сохранить спортсмена).
  void _coachSteps() {
    _coachLink.processIncoming(context.read<AppDataStore>()).then((n) {
      if (n > 0 && mounted) _reload();
    }).catchError((_) {});
  }

  List<ChatMessage>? _groupedFor;
  final Map<String, List<ChatMessage>> _stackLeader = {};
  final Set<String> _stackHidden = {};

  void _ensureStacks() {
    if (identical(_groupedFor, _messages)) return;
    _groupedFor = _messages;
    _stackLeader.clear();
    _stackHidden.clear();
    bool plain(ChatMessage m) =>
        m.type == ChatMessageType.image &&
        m.attachmentBase64 != null &&
        (m.text == null || m.text!.isEmpty) &&
        m.replyToPreview == null;
    var run = <ChatMessage>[];
    void flush() {
      if (run.length >= 2) {
        _stackLeader[run.last.id] = List.of(run);
        for (final m in run.take(run.length - 1)) {
          _stackHidden.add(m.id);
        }
      }
      run = [];
    }

    for (final m in _messages) {
      if (!plain(m)) {
        flush();
        continue;
      }
      if (run.isNotEmpty) {
        final prev = run.last;
        final same = prev.direction == m.direction &&
            prev.senderId == m.senderId &&
            m.createdAt.difference(prev.createdAt).abs() <=
                const Duration(minutes: 5);
        if (!same) flush();
      }
      run.add(m);
    }
    flush();
  }

  Widget _stackItem(List<ChatMessage> group) {
    final last = group.last;
    final mine = last.direction == ChatMessageDirection.outgoing;
    final theme = Theme.of(context);
    final providers = [
      for (final m in group) ChatMediaUtils.imageOf(m.id, m.attachmentBase64!)
    ];
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Column(
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(children: [
              PhotoStack(
                images: providers,
                sending: mine &&
                    group.any((m) => m.status == ChatMessageStatus.sending),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => PhotoGalleryScreen(images: providers))),
              ),
              // Невидимое поле слева от фото: долгое нажатие выделяет
              // сообщение для удаления, не мешая открыть галерею (отзыв 03.12).
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 36,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onLongPress: () => _toggleSelect(last.id),
                  onTap: _selecting ? () => _toggleSelect(last.id) : null,
                ),
              ),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
              child: Text(DateFormat('HH:mm').format(last.createdAt.toLocal()),
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.hintColor)),
            ),
          ],
        ),
      ),
    );
  }

  bool _sending = false;
  bool _aiBusy = false;

  /// График от ИИ, ждущий отправки (показывается над полем ввода).
  Map<String, dynamic>? _pendingChart;
  ChatMessage? _replyingTo;

  /// Кнопка "вниз к недавним" — появляется, когда прокрутили далеко
  /// вверх по истории. Отдельный notifier, а не setState: прокрутка не
  /// должна перестраивать всю ленту.
  final _showJumpToEnd = ValueNotifier(false);

  /// Лента прижата к низу (последнее сообщение на виду).
  bool _atBottom = true;

  /// Сколько новых сообщений пришло, пока лента была прокручена вверх.
  final _newBelow = ValueNotifier<int>(0);
  int _lastCount = 0;

  /// Панель смайликов вместо системной клавиатуры.
  bool _emojiOpen = false;
  final _inputFocus = FocusNode();

  /// Высота плавающей нижней панели — лента получает такой отступ снизу,
  /// чтобы последнее сообщение не пряталось под полем ввода.
  final _barKey = GlobalKey();
  double _barHeight = 72;

  /// Множественное выделение — долгое нажатие сразу выделяет сообщение,
  /// дальше обычный тап по другим добавляет/убирает их из набора.
  /// Копировать/перевести/удалить работают на весь набор; ответить/
  /// редактировать/повторить — только когда выбрано ровно одно (один
  /// reply на сообщение в модели данных, не список).
  /// client_message_id -> (user_id -> смайлик).
  Map<String, Map<String, String>> _reactions = {};

  Future<void> _react(ChatMessage m, String emoji) async {
    final mine = _reactions[m.clientMessageId]?[widget.auth.userId];
    final next = mine == emoji ? null : emoji; // тот же смайлик — снять
    setState(() {
      final map = _reactions[m.clientMessageId] ??= {};
      if (next == null) {
        map.remove(widget.auth.userId);
      } else {
        map[widget.auth.userId] = next;
      }
    });
    await widget.sync.react(m, next);
  }

  Widget _reactionChips(ChatMessage m) {
    final map = _reactions[m.clientMessageId];
    if (map == null || map.isEmpty) return const SizedBox.shrink();
    final counts = <String, int>{};
    for (final e in map.values) {
      counts[e] = (counts[e] ?? 0) + 1;
    }
    final mine = map[widget.auth.userId];
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Wrap(
        spacing: 4,
        children: [
          for (final e in counts.entries)
            GestureDetector(
              onTap: () => _react(m, e.key),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: e.key == mine
                      ? cs.primary.withValues(alpha: 0.25)
                      : cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: e.key == mine ? cs.primary : Colors.transparent),
                ),
                child: Text(e.value > 1 ? '${e.key} ${e.value}' : e.key,
                    style: const TextStyle(fontSize: 14)),
              ),
            ),
        ],
      ),
    );
  }

  final Set<String> _selected = {};
  bool get _selecting => _selected.isNotEmpty;
  void _toggleSelect(String id) => setState(() {
        if (!_selected.remove(id)) _selected.add(id);
      });

  /// Переводы по id сообщения — только в памяти экрана, не сохраняются:
  /// дешевле перевести заново, чем городить локальное хранилище ради
  /// текста, который и так живёт на устройстве получателя.
  final Map<String, String> _translations = {};
  final Set<String> _translating = {};

  /// Сообщения, перевод которых упал с ошибкой — текст ошибки, чтобы
  /// показать по тапу на красный значок. Без этого списка автоперевод
  /// бесконечно повторял попытку на каждый `_reload()`/опрос сервера для
  /// сообщения, которое в принципе не переводится (лишняя сетевая
  /// нагрузка при сотнях сообщений выглядела как "зависание").
  final Map<String, String> _translationErrors = {};

  /// "Маска" — показывать ли перевод ВМЕСТО оригинала (пункт из
  /// обсуждения). Явный выбор пользователя по конкретному сообщению
  /// (кнопка "Перевести" в меню — тумблер, а не одноразовое действие);
  /// пока выбора нет, действует умолчание режима: в "всегда автоматически"
  /// маска на входящих включена сама, в "по кнопке" — выключена.
  final Map<String, bool> _maskOverride = {};
  late final ChatTranslationService _translator = ChatTranslationService();

  /// Автоперевод грузит только "хвост" списка (последние сообщения),
  /// не всю историю сразу — иначе сотни сообщений сразу шлют сотни
  /// запросов к переводчику. Прокрутка к началу подгружает следующую
  /// пачку (решение пользователя).
  int _translateVisibleCount = 15;
  int _translateLoads = 0;
  bool get _autoOn => widget.prefs.autoTranslateFor(_contact.id);
  String _lastTranslationLanguage = '';

  bool _isMasked(ChatMessage m) {
    final override = _maskOverride[m.id];
    if (override != null) return override;
    return _autoOn &&
        m.direction == ChatMessageDirection.incoming &&
        _translations.containsKey(m.id);
  }

  @override
  void initState() {
    super.initState();
    SecureScreen.enable();
    _lastTranslationLanguage = widget.prefs.translationLanguage;
    PushService.incomingPing.addListener(_onPushPing);
    WidgetsBinding.instance.addObserver(this);
    widget.prefs.addListener(_onPrefsChanged);
    webSetActiveChat(_contact.id);
    _reactions = widget.repo.reactionsForContact(_contact.id);
    _saved = widget.repo.savedFor(_contact.id);
    widget.repo.markThreadSeen(_contact.id);
    widget.sync.reportRead(_contact.id);
    PushService.clearForContact(_contact.id);
    // Открыли переписку — сразу спросить «в сети», не ждать общего тика
    // с домашнего экрана; если поднимется живой канал ниже, он даст
    // мгновенный статус и без этого опроса.
    if (!_contact.isGroup) ChatPresence.tick(widget.auth, force: true);
    _reload();
    _itemPos.itemPositions.addListener(_onScroll);
    _inputFocus.addListener(() {
      if (_inputFocus.hasFocus && _emojiOpen)
        setState(() => _emojiOpen = false);
    });
    // Живой канал (WebSocket/WebRTC) — включается удалённо, по умолчанию выключен.
    _startLive();
    // Разогрев P2P: пробуем поднять прямое соединение сразу при открытии чата,
    // не дожидаясь первого сообщения/файла/звонка. Не блокирует UI.
    if (!_contact.isGroup && _live != null) {
      unawaited(_live!.warmP2P());
    }
    // Адаптивный опрос: пока собеседник пишет — каждые 2-3 секунды, в тишине
    // растёт до 15 (см. AdaptivePoller). Отправка своего сообщения возвращает
    // частый режим — ответ обычно приходит скоро.
    _pollLoop = PollLoop(
      poller: AdaptivePoller(
          min: const Duration(seconds: 2, milliseconds: 500),
          max: const Duration(seconds: 15),
          scale: () =>
              RemoteConfig.pollScale *
              // Живой канал не гарантирует доставку: сообщение, не получившее
              // ack за 3 с, уходит только в базу, и получатель найдёт его
              // лишь опросом. Раньше при онлайне опрос замедлялся вчетверо
              // (до минуты) — отсюда «сообщение приходит, когда сам напишу».
              (_live?.peerOnline == true || (_groupLive?.onlineCount ?? 0) > 1
                  ? 2
                  : 1)),
      tick: () async {
        final added = await widget.sync.pollIncoming();
        if (added > 0 && mounted) {
          _markRead();
          _reload(); // сам решает: прокрутить вниз или показать счётчик
          _coachSteps();
        }
        return added > 0;
      },
    )..start();
    _pollLoop!.poke(); // открыли диалог — сразу забираем то, что лежит в базе
    _coachSteps(); // дошли ли служебные шаги подключения тренера
  }

  /// Приложение на переднем плане. Свёрнутое НЕ должно «читать» сообщения:
  /// иначе собеседник видит «прочитано», а push пользователю не приходит
  /// (жалоба: «читал, не читая»).
  bool _foreground = true;

  void _markRead() {
    if (!_foreground) return;
    PushService.clearForContact(
        _contact.id); // убрать уведомление о сообщениях отсюда
    widget.repo.markThreadSeen(_contact.id);
    if (!_contact.isGroup) widget.sync.reportRead(_contact.id);
  }

  /// Личный чат — через общий реестр (соединение переживает выход из чата в
  /// список мессенджера, см. `LiveSessions`); группа — своё на экран.
  void _startLive() {
    if (!_contact.isGroup) {
      _live = LiveSessions.acquire(
        _contact.id,
        () => LiveSessions.createPrivate(widget.auth, widget.repo, _contact.id),
      )
        ..onIncoming = () {
          if (!mounted) return;
          MessageSound.play();
          _markRead();
          _reload();
          _coachSteps();
        }
        ..onPeerRead = () {
          if (mounted) _reload();
        };
      widget.sync.live = _live;
      // Входящий звонок по каналу переписки (P2P/Realtime) — без сервера и push.
      _live!.onCall = (p) {
        if (p['type'] != 'ring' || !mounted) return;
        final id = '${p['callId']}';
        final busy = CallSession.current;
        if (busy != null) {
          if (busy.callId != id)
            _live!.sendCall(
                {'type': 'busy', 'callId': id, 'from': widget.auth.userId});
          return;
        }
        _live!.sendCall(
            {'type': 'ringing', 'callId': id, 'from': widget.auth.userId});
        final session = CallSession.incoming(widget.auth,
            callId: id,
            peerId: _contact.id,
            peerName: _contact.nickname,
            video: p['video'] == true,
            live: _live);
        Navigator.of(context)
            .push(MaterialPageRoute(
              builder: (_) => CallScreen(
                  session: session,
                  avatarBase64: _contact.avatarBase64,
                  repo: widget.repo),
            ))
            .then((_) => _reload());
      };
      _live!.files.onOffer = _onFileOffer;
      _live!.onHistoryRequest = _onHistoryRequest;
      _live!.files.onChanged = () {
        if (mounted) setState(() {});
      };
    } else {
      _groupLive = GroupLiveSession(
        auth: widget.auth,
        repo: widget.repo,
        groupId: _contact.id,
        onIncoming: () {
          if (!mounted) return;
          MessageSound.play();
          _markRead();
          _reload();
        },
        onPresenceChanged: () {
          if (mounted) setState(() {});
        },
      );
      widget.sync.groupLive = _groupLive;
      _groupLive!.open();
    }
  }

  void _stopLive() {
    if (widget.sync.live == _live) widget.sync.live = null;
    if (_live != null) LiveSessions.release(_contact.id);
    _live = null;
    if (widget.sync.groupLive == _groupLive) widget.sync.groupLive = null;
    _groupLive?.close();
    _groupLive = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_foreground) return;
      _foreground = true;
      _startLive();
      _pollLoop?.start();
      _pollLoop?.poke();
      _markRead();
      if (mounted) _reload();
    } else if (_foreground) {
      // Свёрнули: рвём живой канал (сообщения пойдут через базу и дадут push)
      // и не опрашиваем сервер, пока не вернулись.
      _foreground = false;
      _pollLoop?.stop();
      _stopLive();
    }
  }

  @override
  void dispose() {
    SecureScreen.disable();
    for (final t in _scrollTimers) {
      t.cancel();
    }
    PushService.incomingPing.removeListener(_onPushPing);
    WidgetsBinding.instance.removeObserver(this);
    webSetActiveChat(null);
    widget.prefs.removeListener(_onPrefsChanged);
    _pollLoop?.stop();
    _stopLive();
    _flushTranslations?.cancel();
    _flashTimer?.cancel();
    _voiceTimer?.cancel();
    _voice.dispose();
    _input.dispose();
    _itemPos.itemPositions.removeListener(_onScroll);
    _searchCtl.dispose();
    _showJumpToEnd.dispose();
    _newBelow.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  /// Смена языка перевода в настройках — старые переводы сделаны на
  /// прежний язык, маска с ними бессмысленна (решение пользователя):
  /// сбрасываем кэш и переводим заново.
  void _onPrefsChanged() {
    if (!mounted) return;
    if (widget.prefs.translationLanguage != _lastTranslationLanguage) {
      _lastTranslationLanguage = widget.prefs.translationLanguage;
      setState(() {
        _translations.clear();
        _maskOverride.clear();
        _translationErrors.clear();
      });
      if (_autoOn) _autoTranslateIncoming();
    } else {
      setState(() {});
    }
  }

  void _onScroll() {
    final pos = _itemPos.itemPositions.value;
    if (pos.isEmpty) return;
    var lo = pos.first.index, hi = pos.first.index;
    for (final p in pos) {
      if (p.index < lo) lo = p.index;
      if (p.index > hi) hi = p.index;
    }
    // Лента перевёрнута (reverse): индекс 0 — самое новое сообщение внизу.
    _showJumpToEnd.value = lo > 2;
    // «Режим низа»: следуем за новыми сообщениями, пока нижнее сообщение у
    // нижнего края; сместили примерно на пол-экрана — слежение отключается.
    final first = pos.where((p) => p.index == 0).firstOrNull;
    _atBottom = lo <= 0 &&
        (first == null || first.itemLeadingEdge < 0.45 + _endAlignment);
    if (_atBottom) _newBelow.value = 0;
    if (_translateVisibleCount >= _messages.length) return;
    if (hi >= _messages.length - 4) {
      // Последние 15, листаем выше — ещё 20, дальше по 30 (решение пользователя).
      _translateVisibleCount += _translateLoads++ == 0 ? 20 : 30;
      if (_autoOn) _autoTranslateIncoming();
    }
  }

  void _onPushPing() => _pollLoop?.poke();

  void _reload() {
    // Экран могли закрыть, пока шла переписка с сетью (повтор отправки,
    // опрос): setState у закрытого экрана — это и есть Null check operator
    // на setState (отзыв 17.11 11:47, путь кончился в CircleRecorderScreen).
    if (!mounted) return;
    final before = _lastCount;
    setState(() {
      _messages = widget.repo.forContact(_contact.id, reuseFrom: _messages);
      _reactions = widget.repo.reactionsForContact(_contact.id);
      _saved = widget.repo.savedFor(_contact.id);
      _recomputeLastInMinute();
    });
    final grew = _messages.length - before;
    _lastCount = _messages.length;
    if (before > 0 && grew > 0) {
      final last = _messages.last;
      if (_atBottom || last.direction == ChatMessageDirection.outgoing) {
        // Внизу (или это моё сообщение) — остаёмся внизу, новое видно сразу.
        _scrollToEnd();
      } else if (last.direction == ChatMessageDirection.incoming) {
        // Листаю выше — не дёргаем ленту, показываем счётчик на кнопке «вниз».
        _newBelow.value += grew;
      }
    }
    if (_autoOn) _autoTranslateIncoming();
    _autoAckCall();
  }

  /// Тренер принял вызов кнопкой «Иду» прямо на уведомлении — подтверждаем
  /// последний неотвеченный входящий вызов этого контакта сами. Флаг гасится
  /// только когда вызов найден: сообщение может подтянуться опросом позже.
  void _autoAckCall() {
    if (pendingCallAckContactId != _contact.id) return;
    for (final m in _messages.reversed) {
      if (m.type == ChatMessageType.call &&
          m.direction == ChatMessageDirection.incoming &&
          m.callStatus == null) {
        pendingCallAckContactId = null;
        widget.sync.acknowledgeCall(m).then((_) {
          if (mounted) {
            setState(() => _messages =
                widget.repo.forContact(_contact.id, reuseFrom: _messages));
          }
        });
        return;
      }
    }
  }

  /// Режим "всегда автоматически" — переводит входящие в фоне, без
  /// действия пользователя. Только последние `_translateVisibleCount`
  /// (прокрутка вверх открывает следующую пачку) и только те, что ещё не
  /// пробовали и не упали с ошибкой — иначе на истории в сотни сообщений
  /// это сотни одновременных запросов и бесконечный повтор для того, что
  /// в принципе не переводится. Свои сообщения не трогает: их язык
  /// человек и так знает — он их написал.
  void _autoTranslateIncoming() {
    final from = _messages.length - _translateVisibleCount;
    for (var i = _messages.length - 1; i >= 0 && i >= from; i--) {
      final m = _messages[i];
      if (m.direction != ChatMessageDirection.incoming) continue;
      if (m.text == null || m.text!.isEmpty) continue;
      if (_translations.containsKey(m.id) ||
          _translating.contains(m.id) ||
          _translationErrors.containsKey(m.id)) {
        continue;
      }
      _translate(m, silent: true);
    }
  }

  // Автоперевод приходит пачкой: каждое сообщение раньше перерисовывало ленту
  // дважды (начало и конец) — отсюда «дёргание». Теперь результаты копятся и
  // применяются одним setState раз в ~150 мс, а пока перевод идёт, оригинал
  // остаётся на месте (без спиннера вместо текста — высота не прыгает).
  final Map<String, String> _pendingTranslations = {};
  Timer? _flushTranslations;

  void _queueTranslation(String id, String text) {
    _pendingTranslations[id] = text;
    _flushTranslations ??= Timer(const Duration(milliseconds: 150), () {
      _flushTranslations = null;
      if (!mounted) return;
      setState(() {
        _translations.addAll(_pendingTranslations);
        _translating.removeAll(_pendingTranslations.keys);
        _pendingTranslations.clear();
      });
    });
  }

  Future<void> _translate(ChatMessage m, {bool silent = false}) async {
    if (m.text == null || m.text!.isEmpty) return;
    _translationErrors.remove(m.id);
    if (silent) {
      _translating.add(m.id); // без перерисовки: для ленты ничего не меняется
    } else {
      setState(() => _translating.add(m.id));
    }
    try {
      final translated = await _translator.translateIfNeeded(
          AiService.splitChart(m.text!).$1,
          targetLanguage: widget.prefs.translationLanguage);
      if (!mounted) return;
      if (translated != null) {
        _queueTranslation(m.id, translated);
      } else {
        setState(() => _translating.remove(m.id));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _translating.remove(m.id);
        _translationErrors[m.id] = friendlyError(e);
      });
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                tr('Не удалось перевести: {e}', {'e': friendlyError(e)}))));
      }
    }
  }

  List<ChatMessage>? _photosCache;
  List<ChatMessage>? _photosFor;

  /// Фото переписки (для листания в просмотре); пересчитывается только при смене списка.
  List<ChatMessage> get _photos {
    if (!identical(_photosFor, _messages)) {
      _photosFor = _messages;
      _photosCache = [
        for (final x in _messages)
          if (x.type == ChatMessageType.image && x.attachmentBase64 != null) x
      ];
    }
    return _photosCache!;
  }

  final List<Timer> _scrollTimers = [];

  /// Нижний отступ ленты (поле ввода + запас) как доля высоты экрана. Позиция «в самом
  /// низу» должна учитывать его: без alignment лента ставит сообщение к самому краю
  /// окна, а отступ уходит за экран — и последнее сообщение оказывается под полем ввода.
  double get _endAlignment {
    final h = MediaQuery.sizeOf(context).height;
    return h <= 0 ? 0 : ((_barHeight + 18) / h).clamp(0.0, 0.5);
  }

  /// Потянули ленту дальше нижнего края (как обновление свайпом, только наоборот) —
  /// сразу спрашиваем базу о новых сообщениях.
  double _pullAcc = 0;
  bool _pullFired = false;
  final _pullChecking = ValueNotifier<bool>(false);

  bool _onListScroll(ScrollNotification n) {
    if (n is OverscrollNotification &&
        n.metrics.pixels <= n.metrics.minScrollExtent &&
        n.overscroll < 0) {
      _pullAcc += -n.overscroll;
      if (!_pullFired && _pullAcc > 90) {
        _pullFired = true;
        HapticFeedback.selectionClick();
        _pollLoop?.poke();
        _pullChecking.value = true;
        Future<void>.delayed(const Duration(milliseconds: 1400), () {
          if (mounted) _pullChecking.value = false;
        });
      }
    } else if (n is ScrollEndNotification ||
        (n is ScrollUpdateNotification &&
            n.metrics.pixels > n.metrics.minScrollExtent + 1)) {
      _pullAcc = 0;
      _pullFired = false;
    }
    return false;
  }

  void _scrollToEnd() {
    _newBelow.value = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_itemCtl.isAttached) {
        _itemCtl.scrollTo(
            index: 0,
            alignment: _endAlignment,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut);
      }
    });
    // Высота нового пузыря и поля ввода могут догрузиться позже — если после
    // анимации последнее сообщение всё ещё не на месте, ставим его прыжком.
    for (final t in _scrollTimers) {
      t.cancel();
    }
    _scrollTimers.clear();
    for (final ms in const [320, 800]) {
      _scrollTimers.add(Timer(Duration(milliseconds: ms), () {
        if (!mounted || !_itemCtl.isAttached) return;
        // не у самого низа (пузырь дорос позже, подтянулось фото) — ставим прыжком
        final first =
            _itemPos.itemPositions.value.where((p) => p.index == 0).firstOrNull;
        if (first == null ||
            // Порог 24 px: раньше прыжок срабатывал на любом расхождении в
            // пиксель, и при открытии чат «подпрыгивал» из-за догрузки пузырей
            // и поля ввода (отзыв 16.11).
            (first.itemLeadingEdge - _endAlignment).abs() > 24) {
          _itemCtl.jumpTo(index: 0, alignment: _endAlignment);
        }
      }));
    }
  }

  // ---- Поиск по переписке ----
  bool _searching = false;
  String? _searchFilter; // null — всё; photo | file | audio | video
  final _searchCtl = TextEditingController();
  List<int> _hits = []; // индексы в _messages, от новых к старым
  int _hitPos = 0;

  static String _norm(String t) => t.toLowerCase().replaceAll('ё', 'е');

  void _openSearch() => setState(() => _searching = true);

  void _closeSearch() => setState(() {
        _searching = false;
        _searchFilter = null;
        _searchQuery = '';
        _searchCtl.clear();
        _hits = [];
        _hitPos = 0;
      });

  bool _matchesFilter(ChatMessage m) => switch (_searchFilter) {
        'photo' => m.type == ChatMessageType.image,
        'file' => m.type == ChatMessageType.file,
        'audio' => m.type == ChatMessageType.audio,
        'video' => m.type == ChatMessageType.video,
        _ => true,
      };

  /// Ищет слова в тексте сообщений (подписи к фото), названиях файлов и переводах; все слова запроса должны
  /// встретиться (по основам: «долг» найдёт «долги», «долгами»). Фильтр ограничивает тип: фото, файлы, голосовые, видео.
  void _runSearch(String q) {
    final needles = _norm(q.trim())
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final hits = <int>[];
    if (needles.isNotEmpty || _searchFilter != null) {
      for (var i = _messages.length - 1; i >= 0; i--) {
        final m = _messages[i];
        if (!_matchesFilter(m)) continue;
        final hay = _norm([
          if (m.text != null) AiService.splitChart(m.text!).$1,
          if (m.attachmentName != null) m.attachmentName!,
          if (_translations[m.id] != null) _translations[m.id]!,
        ].join(' '));
        if (needles.every(hay.contains)) hits.add(i);
      }
    }
    setState(() {
      _searchQuery = q.trim();
      _hits = hits;
      _hitPos = 0;
    });
    if (hits.isNotEmpty) _jumpToHit();
  }

  void _jumpToHit() {
    if (_hits.isEmpty || !_itemCtl.isAttached) return;
    final idx = _hits[_hitPos];
    _itemCtl.scrollTo(
        index: _messages.length - 1 - idx,
        alignment: 0.3,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut);
  }

  // ---- Переход к оригиналу ответа ----
  /// Сообщение, которое сейчас подсвечено после перехода (короткая вспышка,
  /// чтобы было видно, к чему привела прокрутка).
  String? _flashId;
  Timer? _flashTimer;

  /// Тап по цитате в пузыре: прокрутить ленту к оригиналу и подсветить его.
  ///
  /// Оригинал ищется по [ChatMessage.clientMessageId] — именно он хранится в
  /// цитате (`reply_to_client_message_id`), потому что id строки у отправителя
  /// и получателя разные.
  void _goToOriginal(ChatMessage message) {
    final target = message.replyToClientMessageId;
    if (target == null || target.isEmpty) return;
    final idx = _messages.indexWhere((m) => m.clientMessageId == target);
    if (idx < 0) {
      // Оригинал мог быть удалён или ещё не подгружен (история живёт локально).
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(tr('Исходное сообщение не найдено')),
          duration: const Duration(seconds: 2)));
      return;
    }
    final id = _messages[idx].id;
    if (_itemCtl.isAttached) {
      _itemCtl.scrollTo(
          index: _messages.length - 1 - idx,
          alignment: 0.35,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic);
    }
    _flashTimer?.cancel();
    setState(() => _flashId = id);
    _flashTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _flashId = null);
    });
  }

  /// Листание вариантов: [older] — к более старому совпадению.
  void _stepHit({required bool older}) {
    if (_hits.isEmpty) return;
    setState(() => _hitPos = (_hitPos + (older ? 1 : -1)) % _hits.length);
    _jumpToHit();
  }

  PreferredSizeWidget _searchHeader(BuildContext context) {
    final theme = Theme.of(context);
    return GlassHeader(
      leading: GlassCircleButton(
        icon: const BoldIcon(Icons.arrow_back),
        tooltip: tr('Закрыть поиск'),
        onTap: _closeSearch,
      ),
      titlePadding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      actions: [
        // Фильтр по типу: все → фото → файлы → голосовые → видео.
        GlassCircleButton(
          icon: Icon(switch (_searchFilter) {
            'photo' => Icons.photo_outlined,
            'file' => Icons.insert_drive_file_outlined,
            'audio' => Icons.mic_none,
            'video' => Icons.videocam_outlined,
            _ => Icons.filter_list,
          }),
          tooltip: switch (_searchFilter) {
            'photo' => tr('Только фото'),
            'file' => tr('Только файлы'),
            'audio' => tr('Только голосовые'),
            'video' => tr('Только видео'),
            _ => tr('Любые сообщения'),
          },
          onTap: () {
            const order = [null, 'photo', 'file', 'audio', 'video'];
            setState(() => _searchFilter =
                order[(order.indexOf(_searchFilter) + 1) % order.length]);
            _runSearch(_searchCtl.text);
          },
        ),
        const SizedBox(width: 6),
        GlassCircleButton(
          icon: const Icon(Icons.keyboard_arrow_up),
          tooltip: tr('Предыдущее (старее)'),
          onTap: _hits.isEmpty ? null : () => _stepHit(older: true),
        ),
        const SizedBox(width: 6),
        GlassCircleButton(
          icon: const Icon(Icons.keyboard_arrow_down),
          tooltip: tr('Следующее (новее)'),
          onTap: _hits.isEmpty ? null : () => _stepHit(older: false),
        ),
      ],
      title: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _searchCtl,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _runSearch,
              onSubmitted: (_) => _stepHit(older: true),
              decoration: InputDecoration(
                hintText: tr('Поиск по переписке'),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
              ),
            ),
          ),
          if (_searchQuery.isNotEmpty)
            Text(
              _hits.isEmpty ? tr('нет') : '${_hitPos + 1}/${_hits.length}',
              style: theme.textTheme.labelMedium,
            ),
        ],
      ),
    );
  }

  Future<void> _send() async {
    final caption = _input.text.trim();
    final chart = _pendingChart;
    // Отправка текста не должна ждать загрузки вложения — иначе второе
    // сообщение выглядит «зависшим» (отзыв 19.11).
    if (caption.isEmpty && chart == null) return;
    // График едет внутри текста блоком ```chart — тот же формат, что у
    // ассистента; получатель рисует его отдельной карточкой.
    final text = chart == null
        ? caption
        : '$caption\n```chart\n${jsonEncode(chart)}\n```'.trim();
    final replyTo = _replyingTo;
    _input.clear();
    setState(() {
      _replyingTo = null;
      _pendingChart = null;
    });
    _pollLoop?.poller.nudge(); // ждём ответ — опрашиваем чаще
    // Сообщение сохраняется локально сразу (статус «отправляется» с анимацией),
    // а сеть не ждём: ошибка отобразится на самом сообщении с кнопкой «Повторить».
    final sending = widget.sync.send(_contact.id, text, replyTo: replyTo);
    _reload();
    _scrollToEnd();
    sending.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      if (mounted) _reload();
    });
  }

  /// Кнопка ИИ у поля ввода: задание своими словами → готовое сообщение
  /// собеседнику (по данным моих тренировок), при просьбе — с графиком.
  /// Ничего не отправляет само: текст и график показываются перед отправкой.
  Future<void> _composeWithAi() async {
    final ctrl = TextEditingController();
    final instruction = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Написать с ИИ')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
          decoration: InputDecoration(
            hintText: tr('Что я должен отправить собеседнику?'),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
              child: Text(tr('Составить'))),
        ],
      ),
    );
    if (instruction == null || instruction.isEmpty || !mounted) return;
    setState(() => _aiBusy = true);
    try {
      final store = context.read<AppDataStore>();
      final ctx = AiContext(
        scope: AiScope.general,
        allSessions: store.sessions,
        exerciseNameOf: (s) =>
            store.exerciseFor(s)?.label ?? tr('без упражнения'),
      );
      final who = _contact.isGroup
          ? 'in the group "${_contact.nickname}"'
          : 'to ${_contact.nickname}';
      final reply = await AiService(AiSettings(store.db)).ask(
        systemPrompt:
            'You help a rifle/pistol shooting athlete write a message $who in the app messenger. '
            'You get a CONTEXT with their trainings and an instruction. Reply in EXACTLY two parts separated by a line '
            '---COMMENT---. PART 1 (before the separator) is ONLY the ready message text for the recipient: no greetings or '
            'pleasantries unless asked, no explanations, quotes or reasoning, in the first person, in the language of the '
            'instruction, neatly formatted (paragraphs, a short list if needed) so that it can be sent right away. '
            'PART 2 (after the separator) is your short comment for the athlete only (1-3 sentences, in the language of the '
            'instruction): what you based the message on, what you assumed or could not verify, a tip if useful. '
            'No insults or profanity, even if asked for.\n'
            'If a chart, diagram, comparison of trainings or the dynamics of the result is requested — you MUST add '
            'a ```chart block (tagged "chart") at the END of the reply strictly in the format below, using REAL data from '
            'the context; otherwise do not add a chart. "type" is one word: line, bar, pie or table.\n'
            '```chart\n'
            '{"type":"line","title":"Result by series","x":["1","2","3"],'
            '"series":[{"name":"Score","values":[98.1,99.4,97.6]}]}\n'
            '```',
        contextBlock: ctx.buildContextBlock(DateTime.now()),
        history: [(role: 'user', text: instruction)],
      );
      if (!mounted) return;
      // График ask() уже вынул из текста в reply.chart — второй разбор его не найдёт.
      final raw = reply.text.trim();
      final cut = raw.indexOf('---COMMENT---');
      final messagePart = cut < 0 ? raw : raw.substring(0, cut);
      final comment =
          cut < 0 ? '' : raw.substring(cut + '---COMMENT---'.length).trim();
      final (caption, parsed) = AiService.splitChart(messagePart.trim());
      final chart = reply.chart ?? parsed;
      await _showAiDraft(caption.trim(), comment, chart);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('ИИ не ответил: {e}', {'e': friendlyError(e)}))));
      }
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  /// Черновик от ИИ: сверху редактируемый текст для собеседника, ниже
  /// неизменяемый комментарий ИИ лично пользователю. «Вставить» кладёт текст
  /// (и график) в поле ввода — отправляет человек сам.
  Future<void> _showAiDraft(
      String message, String comment, Map<String, dynamic>? chart) async {
    final ctl = TextEditingController(text: message);
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Черновик сообщения')),
        content: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Текст для собеседника (можно править)'),
                    style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 6),
                TextField(controller: ctl, minLines: 3, maxLines: 10),
                if (chart != null) ...[
                  const SizedBox(height: 6),
                  Text(tr('К сообщению добавится график'),
                      style: Theme.of(ctx).textTheme.bodySmall),
                ],
                if (comment.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(tr('Комментарий ИИ вам'),
                      style: Theme.of(ctx).textTheme.labelMedium),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SelectableText(comment,
                        style: Theme.of(ctx).textTheme.bodySmall),
                  ),
                ],
              ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Вставить в чат'))),
        ],
      ),
    );
    final text = ctl.text.trim();
    ctl.dispose();
    if (ok == true && mounted) {
      setState(() {
        _input.text = text;
        _pendingChart = chart;
      });
    }
  }

  /// Аудио- или видеозвонок собеседнику (сервер звонков — Cloudflare).
  void _call(bool video) {
    if (CallSession.current != null) return;
    Navigator.of(context)
        .push(MaterialPageRoute(
          builder: (_) => CallScreen(
            session: CallSession.outgoing(widget.auth,
                peerId: _contact.id,
                peerName: _contact.nickname,
                video: video,
                live: _live),
            avatarBase64: _contact.avatarBase64,
            repo: widget.repo,
          ),
        ))
        .then((_) => _reload()); // запись о звонке в переписке
  }

  /// Тап по нику — панель собеседника (звонки, колокольчик, медиа).
  Future<void> _openPanel() async {
    final wasAuto = _autoOn;
    final result = await Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (_) => ChatContactPanelScreen(
          contact: _contact,
          auth: widget.auth,
          repo: widget.repo,
          sync: widget.sync,
          prefs: widget.prefs),
    ));
    if (!mounted) return;
    switch (result) {
      case 'call':
        _call(false);
      case 'video':
        _call(true);
      case 'history':
        _requestHistory();
      case 'left' || 'removed':
        Navigator.of(context).pop();
        return;
    }
    setState(() => _contact = widget.repo.contactById(_contact.id) ?? _contact);
    if (_autoOn && !wasAuto) {
      _translateVisibleCount = 15;
      _translateLoads = 0;
      _autoTranslateIncoming();
    } else if (!_autoOn && wasAuto) {
      setState(() => _maskOverride.clear());
    }
  }

  Future<void> _retry(ChatMessage m) async {
    // Файл крупнее лимита облака повторно через облако не отправить.
    if (m.attachmentLocalPath != null &&
        (m.attachmentSize ?? 0) > ChatMediaUtils.maxDriveBytes) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              tr('Файл больше 1,5 ГБ — отправьте его заново напрямую (P2P)'))));
      return;
    }
    try {
      await widget.sync.retry(m);
    } catch (e, st) {
      if (mounted) {
        DemoMode.reportError(context, tr('Ошибка отправки сообщения'),
            'ChatThreadScreen', e, st);
      }
    } finally {
      _reload();
    }
  }

  /// Собеседник (обычно тренер) жмёт "Иду" на входящем вызове.
  Future<void> _ackCall(ChatMessage m) async {
    await widget.sync.acknowledgeCall(m);
    _reload();
  }

  /// Сам звонивший передумал/справился — отменяет СВОЙ вызов.
  Future<void> _cancelCall(ChatMessage m) async {
    await widget.sync.cancelCall(m);
    _reload();
  }

  /// Строка поиска по чату (пусто — поиск не идёт); подсвечивается в тексте.
  String _searchQuery = '';

  /// Вложения, уже сохранённые в папку Nexus (кнопка «Загрузить» — один раз).
  Set<String> _saved = {};

  /// Большие вложения, которые сейчас скачиваются с сервера.
  final Set<String> _downloading = {};

  /// Нажатие на ярлык файла: открывает его внутри приложения. Файл с
  /// сервера (большой) при первом нажатии скачивается незаметно — без
  /// уведомлений, только крутится индикатор на ярлыке, — дальше только
  /// открывается.
  Future<void> _openAttachment(ChatMessage m) async {
    if (_downloading.contains(m.id)) return;
    try {
      var msg = m;
      if (kIsWeb && msg.attachmentBase64 == null && msg.driveFileId != null) {
        // Веб: папки приложения нет — большой файл скачивается в память и открывается сразу.
        setState(() => _downloading.add(m.id));
        try {
          final bytes = await widget.sync.downloadLargeBytes(m);
          if (!mounted) return;
          await AttachmentViewer.open(context,
              name: m.attachmentName ?? 'file',
              bytes: bytes,
              mime: m.attachmentMime);
        } finally {
          if (mounted) setState(() => _downloading.remove(m.id));
        }
        return;
      }
      if (msg.attachmentBase64 == null &&
          !(msg.attachmentLocalPath != null &&
              File(msg.attachmentLocalPath!).existsSync()) &&
          msg.driveFileId != null) {
        setState(() => _downloading.add(m.id));
        try {
          final dir = await getApplicationDocumentsDirectory();
          final destPath = p.join(dir.path, 'chat_downloads',
              '${m.clientMessageId}_${m.attachmentName ?? 'file'}');
          await Directory(p.dirname(destPath)).create(recursive: true);
          await widget.sync.downloadLargeAttachment(m, destPath: destPath);
        } finally {
          if (mounted) setState(() => _downloading.remove(m.id));
        }
        _reload();
        msg = widget.repo
            .forContact(_contact.id)
            .firstWhere((x) => x.id == m.id, orElse: () => m);
      }
      final lp = msg.attachmentLocalPath;
      if (lp != null &&
          File(lp).existsSync() &&
          File(lp).lengthSync() > 64 * 1024 * 1024) {
        // Большие файлы не грузим в память: отдаём системе.
        await ChatMediaUtils.shareAttachmentPath(lp, msg.attachmentMime);
        return;
      }
      final bytes = await _attachmentBytes(msg);
      if (bytes == null || !mounted) return;
      await AttachmentViewer.open(context,
          name: msg.attachmentName ?? 'file',
          bytes: bytes,
          mime: msg.attachmentMime);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                tr('Не удалось открыть файл: {e}', {'e': friendlyError(e)}))));
      }
    }
  }

  Future<Uint8List?> _attachmentBytes(ChatMessage m) async {
    if (m.attachmentBase64 != null) return base64Decode(m.attachmentBase64!);
    final path = m.attachmentLocalPath;
    if (path != null && File(path).existsSync())
      return File(path).readAsBytes();
    return null;
  }

  /// «Загрузить»: переносит вложение в папку Nexus (галерея или «Загрузки»)
  /// без вопросов и без уведомления; кнопка после этого исчезает.
  Future<void> _saveAttachment(ChatMessage m) async {
    final name = m.attachmentName ?? 'file';
    bool ok;
    final path = m.attachmentLocalPath;
    if (m.attachmentBase64 == null && path != null) {
      ok = await saveFileToAppFolder(path, name, m.attachmentMime);
    } else if (m.attachmentBase64 != null) {
      ok = await saveToAppFolder(
          base64Decode(m.attachmentBase64!), name, m.attachmentMime);
    } else {
      return;
    }
    if (!mounted) return;
    if (ok) {
      widget.repo.markSaved(m.clientMessageId);
      setState(() => _saved = widget.repo.savedFor(_contact.id));
    } else {
      _toastSaved(context, false);
    }
  }

  void _reply(ChatMessage m) => setState(() => _replyingTo = m);

  Future<void> _copySelected() async {
    final ordered = _messages.where((m) => _selected.contains(m.id));
    final text = ordered
        .map((m) => m.text ?? '')
        .where((t) => t.isNotEmpty)
        .join('\n\n');
    setState(() => _selected.clear());
    if (text.isEmpty) return;
    final ok = await copyText(text);
    if (mounted) {
      if (ok) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('Скопировано'))));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Не удалось скопировать — выделите текст вручную'))));
      }
    }
  }

  /// Кнопка «Перевести» — переключатель: перевод показывается под оригиналом;
  /// нажатие на уже включённый перевод выключает его. Выбор не сбрасывается,
  /// чтобы было видно состояние кнопки (активна — перевод включён).
  Future<void> _translateSelected() async {
    final msgs = [
      for (final m in _messages)
        if (_selected.contains(m.id) && m.text != null && m.text!.isNotEmpty) m
    ];
    if (msgs.isEmpty) return;
    if (_selectionTranslated) {
      setState(() {
        for (final m in msgs) {
          _maskOverride[m.id] = false;
        }
      });
      return;
    }
    await Future.wait([
      for (final m in msgs)
        if (!_translations.containsKey(m.id)) _translate(m),
    ]);
    if (!mounted) return;
    setState(() {
      for (final m in msgs) {
        _maskOverride[m.id] = true;
      }
    });
  }

  /// Перевод включён у всех выбранных сообщений (состояние кнопки).
  bool get _selectionTranslated {
    final msgs = [
      for (final m in _messages)
        if (_selected.contains(m.id) && m.text != null && m.text!.isNotEmpty) m
    ];
    return msgs.isNotEmpty &&
        msgs.every((m) => _isMasked(m) && _translations.containsKey(m.id));
  }

  /// Кнопки действий над выбранным: вертикальный столбик круглых кнопок справа,
  /// выезжающих сверху вниз; тень едет вместе с кнопкой и падает вверх и вправо.
  Widget _selectionActions(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final single = _singleSelectedMessage();
    final items = <({
      IconData icon,
      String tip,
      VoidCallback onTap,
      bool active,
      bool danger
    })>[
      (
        icon: Icons.copy_outlined,
        tip: tr('Копировать'),
        onTap: _copySelected,
        active: false,
        danger: false
      ),
      (
        icon: Icons.translate_outlined,
        tip: tr('Перевести'),
        onTap: _translateSelected,
        active: _selectionTranslated,
        danger: false
      ),
      if (single != null) ...[
        (
          icon: Icons.reply_outlined,
          tip: tr('Ответить'),
          onTap: _replySelected,
          active: false,
          danger: false
        ),
        if (single.direction == ChatMessageDirection.outgoing &&
            single.type == ChatMessageType.text)
          (
            icon: Icons.edit_outlined,
            tip: tr('Редактировать'),
            onTap: _editSelected,
            active: false,
            danger: false
          ),
        if (single.direction == ChatMessageDirection.outgoing &&
            single.status == ChatMessageStatus.error)
          (
            icon: Icons.refresh,
            tip: tr('Отправить ещё раз'),
            onTap: _retrySelected,
            active: false,
            danger: false
          ),
      ],
      (
        icon: Icons.delete_outline,
        tip: tr('Удалить'),
        onTap: _deleteSelected,
        active: false,
        danger: true
      ),
    ];
    return Positioned(
      right: 12,
      top: MediaQuery.paddingOf(context).top + kToolbarHeight + 12,
      child: Column(
        key: const ValueKey('selection-actions'),
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, it) in items.indexed)
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: Duration(milliseconds: 220 + i * 60),
              curve: Curves.easeOutCubic,
              builder: (_, v, child) => Opacity(
                opacity: v.clamp(0.0, 1.0),
                // Кнопка и её тень — один виджет: тень выезжает вместе с ней.
                child: Transform.translate(
                    offset: Offset(0, -28 * (1 - v)), child: child),
              ),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withValues(alpha: 0.38),
                          blurRadius: 10,
                          offset: const Offset(4, -3)),
                    ],
                  ),
                  child: GlassCircleButton(
                    tooltip: it.tip,
                    onTap: it.onTap,
                    color: it.active ? cs.primary.withValues(alpha: 0.9) : null,
                    icon: Icon(it.icon,
                        color: it.active
                            ? cs.onPrimary
                            : it.danger
                                ? cs.error
                                : null),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  ChatMessage? _singleSelectedMessage() {
    if (_selected.length != 1) return null;
    final id = _selected.single;
    for (final m in _messages) {
      if (m.id == id) return m;
    }
    return null;
  }

  void _replySelected() {
    final m = _singleSelectedMessage();
    setState(() => _selected.clear());
    if (m != null) _reply(m);
  }

  Future<void> _editSelected() async {
    final m = _singleSelectedMessage();
    setState(() => _selected.clear());
    if (m != null) await _edit(m);
  }

  Future<void> _retrySelected() async {
    final m = _singleSelectedMessage();
    setState(() => _selected.clear());
    if (m != null) await _retry(m);
  }

  /// Удалить у меня или у всех. «У всех» — только свои сообщения, которые
  /// собеседник ещё не прочитал (решение пользователя); остальные — у меня.
  Future<void> _deleteSelected() async {
    final ids = Set<String>.from(_selected);
    final chosen = _messages.where((m) => ids.contains(m.id)).toList();
    final canForAll = chosen
        .where((m) =>
            m.direction == ChatMessageDirection.outgoing && !m.readByPeer)
        .length;
    final read = chosen
        .where(
            (m) => m.direction == ChatMessageDirection.outgoing && m.readByPeer)
        .length;
    final choice = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(chosen.length == 1
            ? tr('Удалить сообщение?')
            : tr('Удалить {length} сообщ.?', {'length': chosen.length})),
        content: canForAll == 0
            ? Text(read > 0
                ? tr('Собеседник уже прочитал — удалить можно только у себя.')
                : tr('Удалится только у вас.'))
            : Text(read > 0
                ? tr('Уже прочитанные ({read}) удалятся только у вас.',
                    {'read': read})
                : tr('Можно удалить и у собеседника — он ещё не прочитал.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Отмена'))),
          TextButton(
              onPressed: () => Navigator.of(ctx).pop('me'),
              child: Text(tr('У меня'))),
          if (canForAll > 0)
            FilledButton(
                onPressed: () => Navigator.of(ctx).pop('all'),
                child: Text(tr('У всех'))),
        ],
      ),
    );
    if (choice == null) return;
    setState(() => _selected.clear());
    for (final m in chosen) {
      await _delete(m, forAll: choice == 'all');
    }
  }

  Future<void> _edit(ChatMessage m) async {
    final ctrl = TextEditingController(text: m.text);
    final newText = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Изменить сообщение')),
        content: TextField(controller: ctrl, autofocus: true, maxLines: 4),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
              child: Text(tr('Сохранить'))),
        ],
      ),
    );
    if (newText == null || newText.isEmpty || newText == m.text) return;
    await widget.sync.editMessage(m, newText);
    _reload();
  }

  Future<void> _delete(ChatMessage m, {bool forAll = false}) async {
    final mine = m.direction == ChatMessageDirection.outgoing;
    await widget.sync
        .deleteMessage(m, alsoRemote: forAll && mine && !m.readByPeer);
    _translations.remove(m.id);
    _translationErrors.remove(m.id);
    _reload();
  }

  /// Прикрепить фото или файл — запись видео/голоса пока не встроена в
  /// интерфейс (см. комментарий у `ChatSyncService.sendAttachment`).
  /// Открывает предпросмотр (`AttachmentComposeScreen`) для подписи,
  /// вместо отправки сразу по выбору файла (решение пользователя).
  /// Картинка сжимается перед отправкой (`ChatMediaUtils.compressImage`),
  /// остальные файлы уходят как есть.
  Future<void> _attach() async {
    final picks = await ChatMediaUtils.pickAttachments(context);
    if (!mounted || picks.isEmpty) return;
    if (picks.length > 1) {
      // Несколько фото: отправляем подряд без экрана подписи, чтобы не
      // открывать его N раз (отзыв 01.12).
      setState(() => _sending = true);
      var sent = 0;
      try {
        for (final p in picks) {
          final bytes = ChatMediaUtils.compressImage(p.bytes);
          if (bytes == null || bytes.length > ChatMediaUtils.maxAttachmentBytes) continue;
          await widget.sync.sendAttachment(
            contactId: _contact.id,
            bytes: bytes,
            fileName: p.name,
            mime: ChatMediaUtils.mimeFor(p.name),
            type: ChatMessageType.image,
            downloadAllowed: true,
          );
          sent++;
        }
      } catch (e, st) {
        if (mounted) {
          DemoMode.reportError(context, tr('Ошибка отправки сообщения'),
              'ChatThreadScreen', e, st);
        }
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      if (mounted && sent > 0) {
        _scrollToEnd();
        _reload();
      }
      return;
    }
    final picked = picks.first;
    final bytes = picked.bytes;
    if (bytes.length > ChatMediaUtils.maxAttachmentBytes) {
      // Большой файл: не отказываем, а отправляем через Google Диск (как «долгое нажатие» на скрепке).
      if (!mounted) return;
      if (kIsWeb) {
        await _sendLargeCloud(
            ChatLargeFilePick('', picked.name, bytes.length, bytes: bytes));
      } else {
        final dir = await getApplicationDocumentsDirectory();
        final keep = p.join(dir.path, 'chat_media',
            '${DateTime.now().millisecondsSinceEpoch}_${picked.name}');
        await Directory(p.dirname(keep)).create(recursive: true);
        await File(keep).writeAsBytes(bytes);
        await _sendLargeCloud(
            ChatLargeFilePick(keep, picked.name, bytes.length));
      }
      return;
    }

    final isImage = ChatMediaUtils.looksLikeImage(picked.name);
    final result = await Navigator.of(context)
        .push<AttachmentComposeResult>(MaterialPageRoute(
      builder: (_) => AttachmentComposeScreen(
          bytes: bytes, fileName: picked.name, isImage: isImage),
    ));
    if (result == null) return; // экран закрыли без отправки
    final finalBytes =
        result.bytes; // те же байты либо отредактированные в компоузере

    setState(() => _sending = true);
    try {
      final compressed = isImage
          ? ChatMediaUtils.compressImage(finalBytes, hd: result.hd)
          : null;
      await widget.sync.sendAttachment(
        contactId: _contact.id,
        bytes: compressed ?? finalBytes,
        fileName: picked.name,
        // Сжатие всегда перекодирует в JPEG (см. ChatMediaUtils.compressImage)
        // — mime должен это отражать, а не оставаться от исходного .png/.webp.
        mime: isImage
            ? (compressed != null
                ? 'image/jpeg'
                : ChatMediaUtils.mimeFor(picked.name))
            : 'application/octet-stream',
        type: isImage ? ChatMessageType.image : ChatMessageType.file,
        caption: result.caption.isEmpty ? null : result.caption,
        downloadAllowed:
            widget.prefs.downloadAllowedFor(isPersonal: !_contact.isGroup),
      );
      _scrollToEnd();
    } catch (e, st) {
      if (mounted) {
        DemoMode.reportError(context, tr('Ошибка отправки сообщения'),
            'ChatThreadScreen', e, st);
      }
    } finally {
      if (mounted) {
        _reload();
        setState(() => _sending = false);
      }
    }
  }

  // ---- Передача файлов напрямую (P2P) ----

  /// Следим за передачей: прогресс в пузыре, итог — в статусе/пути сообщения.
  void _watchTransfer({
    required String messageId,
    required String clientId,
    required ValueNotifier<double> progress,
    required ValueNotifier<P2pState> state,
    String? Function()? donePath,
    VoidCallback? onFail,
  }) {
    void setProgress(double? v) {
      final m = {...ChatSyncService.uploadProgress.value};
      if (v == null) {
        m.remove(clientId);
      } else {
        m[clientId] = v;
      }
      ChatSyncService.uploadProgress.value = m;
    }

    progress.addListener(() => setProgress(progress.value));
    // Страховка от вечного «отправляется»: если передача зависла (собеседник
    // ушёл, канал умер молча), через минуту помечаем ошибкой — иначе пузырь
    // и индикатор в шапке остаются «в процессе» навсегда (отзывы 18–19.11).
    Timer? watchdog;
    void stopWatchdog() {
      watchdog?.cancel();
      watchdog = null;
    }

    state.addListener(() {
      final st = state.value;
      if (st == P2pState.active || st == P2pState.offered) return;
      stopWatchdog();
      setProgress(null);
      if (st == P2pState.done) {
        final path = donePath?.call();
        if (path != null)
          widget.repo.updateAttachmentLocalPath(messageId, path);
        widget.repo.updateStatus(messageId, ChatMessageStatus.delivered);
      } else if (onFail != null) {
        // следующий уровень приоритета (облако): неудавшийся пузырь убираем,
        // чтобы не было дубля — новая отправка создаёт свой
        widget.repo.deleteMessage(messageId);
        if (mounted) onFail();
      } else {
        widget.repo.updateStatus(messageId, ChatMessageStatus.error);
      }
      if (mounted) _reload();
    });
    watchdog = Timer(const Duration(minutes: 1), () {
      final st = state.value;
      if (st == P2pState.done || st == P2pState.failed || st == P2pState.rejected) return;
      setProgress(null);
      if (onFail != null) {
        widget.repo.deleteMessage(messageId);
        if (mounted) onFail();
      } else {
        widget.repo.updateStatus(messageId, ChatMessageStatus.error);
      }
      if (mounted) _reload();
    });
    setProgress(0);
  }

  void _sendFileP2p(ChatLargeFilePick picked, {bool cloudFallback = false}) {
    final live = _live;
    if (live == null || !live.isDirect) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(
              'Прямого соединения нет: откройте переписку одновременно с собеседником'))));
      return;
    }
    final sender = live.files.sendFile(
      path: picked.path,
      name: picked.name,
      size: picked.size,
      mime: ChatMediaUtils.looksLikeImage(picked.name)
          ? ChatMediaUtils.mimeFor(picked.name)
          : 'application/octet-stream',
    );
    final msg = ChatMessage(
      id: const Uuid().v4(),
      clientMessageId: sender.id,
      contactId: _contact.id,
      direction: ChatMessageDirection.outgoing,
      status: ChatMessageStatus.sending,
      type: ChatMessageType.file,
      attachmentName: picked.name,
      attachmentMime: 'application/octet-stream',
      attachmentSize: picked.size,
      attachmentLocalPath: picked.path,
      downloadAllowed: true,
      createdAt: DateTime.now(),
    );
    widget.repo.addMessage(msg);
    _watchTransfer(
        messageId: msg.id,
        clientId: sender.id,
        progress: sender.progress,
        state: sender.state,
        onFail: cloudFallback && picked.size <= ChatMediaUtils.maxDriveBytes
            ? () => _sendLargeCloud(picked)
            : null);
    _reload();
    _scrollToEnd();
  }

  // ---- Восстановление истории у собеседника ----
  DateTime? _awaitingHistoryUntil;

  void _requestHistory() {
    final live = _live;
    final messenger = ScaffoldMessenger.of(context);
    if (live == null || !live.peerOnline) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr('Собеседник должен быть сейчас в этой переписке'))));
      return;
    }
    _awaitingHistoryUntil = DateTime.now().add(const Duration(minutes: 3));
    live.requestHistory();
    messenger.showSnackBar(SnackBar(
        content: Text(tr('Запрос отправлен. Ждём согласия собеседника…'))));
  }

  /// Собеседник просит копию переписки — отдаём только с согласием.
  Future<void> _onHistoryRequest() async {
    if (!mounted) return;
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Передать переписку?')),
        content: Text(tr(
            '{c} просит копию вашей переписки (сообщения и небольшие вложения), чтобы восстановить свою историю. Передать?',
            {'c': _contact.nickname})),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Нет'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Передать'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final sent = await _live?.sendHistory(
            ChatHistoryTransfer.encode(widget.repo.forContact(_contact.id))) ??
        false;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(sent
            ? tr('Переписка передана')
            : tr('Не удалось передать: нужно прямое соединение (P2P)'))));
  }

  Future<void> _receiveHistory(P2pReceiver r) async {
    final until = _awaitingHistoryUntil;
    if (until == null ||
        DateTime.now().isAfter(until) ||
        r.size > ChatHistoryTransfer.maxPackageBytes + 1024 * 1024) {
      return r.reject();
    }
    void done() async {
      if (r.state.value != P2pState.done) return;
      r.state.removeListener(done);
      _awaitingHistoryUntil = null;
      try {
        final path = r.path;
        if (path == null) return;
        final json = await File(path).readAsString();
        final n = ChatHistoryTransfer.import(
            widget.repo, _contact.id, json, () => const Uuid().v4());
        try {
          await File(path).delete();
        } catch (_) {}
        widget.repo.markThreadSeen(_contact.id);
        if (mounted) {
          _reload();
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(n > 0
                  ? tr('Восстановлено сообщений: {n}', {'n': n})
                  : tr('Новых сообщений в копии нет'))));
        }
      } catch (_) {}
    }

    r.state.addListener(done);
    await r.accept();
  }

  /// Фото/голос/файл из переписки, пришедшие по P2P: принимаем без вопросов и
  /// кладём в переписку как обычное вложение (тот же clientMessageId — дубль
  /// из базы не появится).
  Future<void> _receiveInlineAttachment(
      P2pReceiver r, Map<String, dynamic> meta) async {
    if (widget.repo.existsByClientId(r.id) || r.size > 8 * 1024 * 1024)
      return r.reject();
    void done() async {
      if (r.state.value != P2pState.done) return;
      r.state.removeListener(done);
      try {
        final path = r.path;
        if (path == null) return;
        final bytes = await File(path).readAsBytes();
        final type = ChatMessageType.values
                .where((t) => t.name == meta['t'])
                .firstOrNull ??
            ChatMessageType.file;
        widget.repo.addMessage(ChatMessage(
          id: const Uuid().v4(),
          clientMessageId: r.id,
          contactId: _contact.id,
          direction: ChatMessageDirection.incoming,
          status: ChatMessageStatus.delivered,
          type: type,
          text: meta['cap'] as String?,
          attachmentBase64: base64Encode(bytes),
          attachmentName: r.name,
          attachmentMime: r.mime,
          attachmentSize: bytes.length,
          downloadAllowed: meta['dl'] != false,
          replyToClientMessageId: meta['rp'] as String?,
          replyToPreview: meta['rv'] as String?,
          createdAt: DateTime.now(),
        ));
        try {
          await File(path).delete();
        } catch (_) {}
        if (mounted) {
          MessageSound.play();
          _markRead();
          _reload();
        }
      } catch (_) {}
    }

    r.state.addListener(done);
    await r.accept();
  }

  /// Собеседник предлагает файл напрямую: спрашиваем, принимать ли.
  Future<void> _onFileOffer(P2pReceiver r) async {
    if (!mounted) return r.reject();
    final meta = r.meta;
    if (meta != null && meta['att'] == 1)
      return _receiveInlineAttachment(r, meta);
    if (meta != null && meta['hist'] == 1) return _receiveHistory(r);
    final ok = await showGlassDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Файл напрямую')),
        content: Text(tr('{c} отправляет «{n}» ({s}). Принять?', {
          'c': _contact.nickname,
          'n': r.name,
          's': ChatMediaUtils.formatSize(r.size),
        })),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Отказаться'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Принять'))),
        ],
      ),
    );
    if (ok != true || !mounted) {
      r.reject();
      return;
    }
    final msg = ChatMessage(
      id: const Uuid().v4(),
      clientMessageId: r.id,
      contactId: _contact.id,
      direction: ChatMessageDirection.incoming,
      status: ChatMessageStatus.sending,
      type: ChatMessageType.file,
      attachmentName: r.name,
      attachmentMime: r.mime,
      attachmentSize: r.size,
      downloadAllowed: true,
      createdAt: DateTime.now(),
    );
    widget.repo.addMessage(msg);
    _watchTransfer(
        messageId: msg.id,
        clientId: r.id,
        progress: r.progress,
        state: r.state,
        donePath: () => r.path);
    await r.accept();
    if (r.state.value == P2pState.failed ||
        r.state.value == P2pState.rejected) {
      widget.repo.updateStatus(msg.id, ChatMessageStatus.error);
    }
    if (mounted) _reload();
  }

  /// Большой файл (видео, архив...) — минуя Storage (лимит 50 МБ), через
  /// Google Drive (см. `ChatDriveService`). Долгое нажатие на скрепку, а
  /// не отдельная видимая кнопка (пока это редкий случай) — без
  /// сжатия/предпросмотра, отправляется сразу с диска, байты в память не
  /// читаются.
  Future<void> _attachLarge() async {
    final picked = await ChatMediaUtils.pickLargeFile();
    if (!mounted || picked == null) return;
    // Приоритет: P2P (если оба на линии) → облако. В облако уходим только
    // если прямая передача не удалась — второй раз то же не отправляется.
    if (!kIsWeb && !_contact.isGroup && _live?.isDirect == true) {
      _sendFileP2p(picked, cloudFallback: true);
      return;
    }
    await _sendLargeCloud(picked);
  }

  Future<void> _sendLargeCloud(ChatLargeFilePick picked) async {
    if (kIsWeb && picked.size > ChatMediaUtils.maxWebDriveBytes) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(
              'В веб-версии файл больше {p} не отправить — отправьте его с телефона',
              {
            'p': ChatMediaUtils.formatSize(ChatMediaUtils.maxWebDriveBytes)
          }))));
      return;
    }
    if (picked.size > ChatMediaUtils.maxDriveBytes) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(
              'Файл больше 1,5 ГБ: через облако такой не отправить. Для очень больших файлов нужна прямая передача (P2P).'))));
      return;
    }

    setState(() => _sending = true);
    try {
      await widget.sync.sendLargeAttachment(
        bytes: picked.bytes,
        contactId: _contact.id,
        filePath: picked.path,
        fileName: picked.name,
        mime: ChatMediaUtils.looksLikeImage(picked.name)
            ? ChatMediaUtils.mimeFor(picked.name)
            : 'application/octet-stream',
        type: ChatMessageType.file,
        fileSize: picked.size,
        downloadAllowed:
            widget.prefs.downloadAllowedFor(isPersonal: !_contact.isGroup),
      );
      _scrollToEnd();
    } catch (e, st) {
      if (mounted) {
        DemoMode.reportError(context, tr('Ошибка отправки сообщения'),
            'ChatThreadScreen', e, st);
      }
    } finally {
      if (mounted) {
        _reload();
        setState(() => _sending = false);
      }
    }
  }

  void _toggleEmoji() {
    if (_emojiOpen) {
      _inputFocus.requestFocus(); // обратно на обычную клавиатуру
    } else {
      _inputFocus.unfocus();
      setState(() => _emojiOpen = true);
    }
  }

  /// Колокольчик в шапке встроенной переписки: вызов этого тренера
  /// (громкий push с кнопкой «Иду», см. `ChatSyncService.sendCall`).
  Future<void> _callCoach() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.sync.sendCall(_contact.id);
      messenger.showSnackBar(SnackBar(
          content: Text(tr('{p} получит вызов', {'p': _contact.nickname}))));
      _reload();
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content:
              Text(tr('Не удалось позвать: {e}', {'e': friendlyError(e)}))));
    }
  }

  /// Шапка — отдельные стеклянные плитки поверх ленты, а не полоса.
  PreferredSizeWidget _glassHeader(BuildContext context) {
    final theme = Theme.of(context);
    return GlassHeader(
      onTitleTap: _openPanel,
      leading: widget.embedded ? const SizedBox.shrink() : null,
      actions: [
        GlassCircleButton(
          icon: const Icon(Icons.search),
          tooltip: tr('Поиск по переписке'),
          onTap: _openSearch,
        ),
        const SizedBox(width: 6),
        if (widget.embedded)
          GlassCircleButton(
            icon: const BoldIcon(Icons.notifications_active_outlined),
            tooltip: tr('Вызвать тренера'),
            onTap: _callCoach,
          )
      ],
      titlePadding: const EdgeInsets.fromLTRB(4, 4, 18, 4),
      title: ValueListenableBuilder(
        valueListenable: ChatPresence.seen,
        builder: (context, _, __) {
          final online = !_contact.isGroup &&
              (_live?.peerOnline == true || ChatPresence.online(_contact.id));
          // Пока уходит запись или файл — в шапке статус отправки (кружок, голосовое, фото, файл).
          final sending = _messages.where((m) => m.direction == ChatMessageDirection.outgoing && m.status == ChatMessageStatus.sending && m.type != ChatMessageType.text).lastOrNull;
          final sendLabel = switch (sending?.type) {
            ChatMessageType.video => tr('Видео…'),
            ChatMessageType.audio => tr('Голосовое…'),
            ChatMessageType.image => tr('Фото…'),
            ChatMessageType.file => tr('Файл…'),
            _ => null,
          };
          final seen = _contact.isGroup
              ? null
              : (sendLabel ?? (online ? tr('в сети') : ChatPresence.label(_contact.id)));
          return Row(
            children: [
              ChatAvatar(
                base64: _contact.avatarBase64,
                nickname: _contact.nickname,
                radius: 20,
                background:
                    _contact.isGroup ? chatGroupColor(_contact.color) : null,
                online: online,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(_contact.nickname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600)),
                    if (_contact.isGroup)
                      Text(
                        (_groupLive?.onlineCount ?? 0) > 1
                            ? tr('Участников: {length}, в сети: {online}', {
                                'length': _contact.members.length,
                                'online': _groupLive!.onlineCount
                              })
                            : tr('Участников: {length}',
                                {'length': _contact.members.length}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      )
                    else if (seen != null)
                      // «О себе» тут не показываем — только на странице собеседника
                      // (ChatContactPanelScreen), решение пользователя.
                      Text(seen,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: online ? const Color(0xFF3DDC84) : null)),
                  ],
                ),
              ),
              if (!_contact.isGroup)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: LinkSignal(
                    mode: linkMode(
                      direct: _live?.isDirect == true,
                      live: _live?.peerOnline == true,
                    ),
                  ),
                ),
              if (widget.prefs.mutedFor(_contact.id))
                Icon(Icons.notifications_off_outlined,
                    size: 18, color: theme.hintColor),
            ],
          );
        },
      ),
    );
  }

  /// Низ — отдельные поля: стеклянная таблетка ввода и круглая кнопка отправки.
  // ---- Голосовые и кружки ----
  final _voice = VoiceRecorder();
  bool _voiceRecording = false;
  bool _recVideo = false; // кнопка записи: false - голос, true - кружок
  bool _recLocked = false; // запись закреплена свайпом вверх
  final _circleFinish = ValueNotifier<int>(0);
  int _voiceSecs = 0;
  Timer? _voiceTimer;

  /// Секунды из имени вложения: voice-42.m4a / circle-75.mp4.
  static int _secondsFromName(String? name) {
    final m = RegExp(r'-(\d+)(?:-[0-9a-f]+)?\.').firstMatch(name ?? '');
    return m == null ? 0 : int.parse(m.group(1)!);
  }

  /// Волна громкости из имени голосового (48 hex-символов) либо пусто.
  static String _waveFromName(String? name) {
    final m = RegExp(r'-\d+-([0-9a-f]{16,96})\.').firstMatch(name ?? '');
    return m?.group(1) ?? '';
  }

  Future<void> _startVoice() async {
    try {
      if (!await _voice.start()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  tr('Нет доступа к микрофону — разрешите его в настройках'))));
        }
        return;
      }
      setState(() {
        _voiceRecording = true;
        _voiceSecs = 0;
      });
      _voiceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _voiceSecs = _voice.elapsedSeconds);
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text(tr('Не удалось записать: {e}', {'e': friendlyError(e)}))));
      }
    }
  }

  Future<void> _finishVoice({required bool send}) async {
    _voiceTimer?.cancel();
    if (!send) {
      await _voice.cancel();
      if (mounted) setState(() => _voiceRecording = false);
      return;
    }
    final clip = await _voice.stop();
    if (mounted) setState(() => _voiceRecording = false);
    if (clip == null) return;
    final ext = clip.path.toLowerCase().endsWith('.webm') ? 'webm' : 'm4a';
    await _sendRecorded(
      type: ChatMessageType.audio,
      // Волна громкости едет в имени вложения: voice-<сек>-<48 hex>.m4a
      name: clip.wave.isEmpty
          ? 'voice-${clip.seconds}.$ext'
          : 'voice-${clip.seconds}-${clip.wave}.$ext',
      mime: ext == 'webm' ? 'audio/webm' : 'audio/mp4',
      bytes: kIsWeb ? await clip.readBytes() : null,
      path: kIsWeb ? null : clip.path,
    );
  }

  /// «Кружок»: полноэкранная запись видео в круге до 2 минут.
  Future<void> _recordCircle({bool hold = false}) async {
    final r = await Navigator.of(context).push<CircleResult>(MaterialPageRoute(
        builder: (_) => CircleRecorderScreen(
            autoStart: hold, finishSignal: hold ? _circleFinish : null)));
    if (r == null || !mounted) return;
    final isWebm = r.file.name.toLowerCase().endsWith('.webm');
    await _sendRecorded(
      type: ChatMessageType.video,
      name: 'circle-${r.seconds}.${isWebm ? 'webm' : 'mp4'}',
      mime: isWebm ? 'video/webm' : 'video/mp4',
      bytes: kIsWeb ? await r.file.readAsBytes() : null,
      path: kIsWeb ? null : r.file.path,
    );
  }

  /// Отправка записи: небольшую (до 8 МБ) — обычным вложением, большую — файлом
  /// через Google Drive (как большие файлы). Из базы получатель её удаляет
  /// после скачивания — тот же алгоритм, что у остальных вложений.
  Future<void> _sendRecorded({
    required ChatMessageType type,
    required String name,
    required String mime,
    Uint8List? bytes,
    String? path,
  }) async {
    // Запись уходит в фоне: кнопки не блокируем — следующий кружок можно писать сразу, свой прогресс виден на самом кружке.
    // Сообщение появляется в базе сразу, а экран обновлялся только по окончании отправки: пока уходит запись,
    // обновляем ленту, чтобы кружок с индикатором загрузки был виден сразу.
    final poll = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) _reload();
    });
    try {
      final allowed =
          widget.prefs.downloadAllowedFor(isPersonal: !_contact.isGroup);
      var data = bytes;
      var size = bytes?.length ?? 0;
      if (path != null) size = await File(path).length();
      if (size <= 8 * 1024 * 1024) {
        data ??= await File(path!).readAsBytes();
        await widget.sync.sendAttachment(
          contactId: _contact.id,
          bytes: data,
          fileName: name,
          mime: mime,
          type: type,
          downloadAllowed: allowed,
        );
      } else if (path != null) {
        // Копия в папке приложения — временную систему может очистить.
        final dir = await getApplicationDocumentsDirectory();
        final keep = p.join(dir.path, 'chat_media',
            '${DateTime.now().millisecondsSinceEpoch}_$name');
        await Directory(p.dirname(keep)).create(recursive: true);
        await File(path).copy(keep);
        await widget.sync.sendLargeAttachment(
          contactId: _contact.id,
          filePath: keep,
          fileName: name,
          mime: mime,
          type: type,
          fileSize: size,
          downloadAllowed: allowed,
        );
      } else if (size <= ChatMediaUtils.maxAttachmentBytes) {
        await widget.sync.sendAttachment(
          contactId: _contact.id,
          bytes: data!,
          fileName: name,
          mime: mime,
          type: type,
          downloadAllowed: allowed,
        );
      } else {
        throw Exception(tr(
            'Запись слишком большая: {mb} МБ при лимите {max} МБ. Сократите запись или отправьте файлом.',
            {
              'mb': (size / 1048576).toStringAsFixed(1),
              'max': (ChatMediaUtils.maxAttachmentBytes / 1048576).toStringAsFixed(0),
            }));
      }
      _scrollToEnd();
    } catch (e, st) {
      if (mounted) {
        DemoMode.reportError(context, tr('Ошибка отправки сообщения'),
            'ChatThreadScreen', e, st);
      }
    } finally {
      poll.cancel();
      if (mounted) {
        _reload();
      }
    }
  }

  /// Источник для воспроизведения голосового или кружка: файл с сервера
  /// при первом обращении скачивается незаметно.
  Future<MediaSource?> _mediaSource(ChatMessage m) async {
    try {
      var msg = m;
      if (kIsWeb && msg.attachmentBase64 == null && msg.driveFileId != null) {
        final bytes = await widget.sync.downloadLargeBytes(m);
        return MediaSource(
            bytes: bytes, mime: m.attachmentMime ?? 'application/octet-stream');
      }
      if (msg.attachmentBase64 == null &&
          !(msg.attachmentLocalPath != null &&
              File(msg.attachmentLocalPath!).existsSync()) &&
          msg.driveFileId != null) {
        final dir = await getApplicationDocumentsDirectory();
        final destPath = p.join(dir.path, 'chat_downloads',
            '${m.clientMessageId}_${m.attachmentName ?? 'file'}');
        await Directory(p.dirname(destPath)).create(recursive: true);
        await widget.sync.downloadLargeAttachment(m, destPath: destPath);
        _reload();
        msg = widget.repo
            .forContact(_contact.id)
            .firstWhere((x) => x.id == m.id, orElse: () => m);
      }
      final mime = msg.attachmentMime ?? 'application/octet-stream';
      if (msg.attachmentBase64 != null) {
        return MediaSource(
            bytes: base64Decode(msg.attachmentBase64!), mime: mime);
      }
      final path = msg.attachmentLocalPath;
      if (path != null && File(path).existsSync()) {
        return MediaSource(path: path, mime: mime);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                tr('Не удалось открыть файл: {e}', {'e': friendlyError(e)}))));
      }
    }
    return null;
  }

  /// Полноэкранный плеер для аудиофайла из переписки: мини-плеер в пузыре
  /// остаётся для быстрого прослушивания, а длинную запись удобнее вести
  /// слайдером и на скорости.
  Future<void> _openAudioFull(ChatMessage m) async {
    final src = await _mediaSource(m);
    if (!mounted) return;
    if (src == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Не удалось получить файл'))));
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AudioPlayerScreen(
              name: m.attachmentName ?? tr('Запись'),
              size: m.attachmentSize,
              load: () async => src,
            )));
  }

  /// Панель записи голосового вместо строки ввода: отмена, время, отправка.
  Widget _voiceBar(ColorScheme cs) => Row(
        children: [
          GlassCircleButton(
            size: 50,
            icon: const Icon(Icons.delete_outline),
            tooltip: tr('Отменить запись'),
            onTap: () => _finishVoice(send: false),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: GlassPill(
              radius: 25,
              // Отступ 12 (а не 14): индикатор записи выше прежней строки
              // «точка + таймер», а высота пилюли остаётся 50 — как у
              // соседних круглых кнопок, строку ввода не раздуваем.
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  // Во время записи вместо статичной точки и таймера —
                  // индикатор из промпта voice-input.tsx: вращающийся квадрат,
                  // 12 столбиков «частот» и таймер ММ:СС (Desktop\Запись
                  // голосового сообщения.txt). Тап по кнопке останавливает
                  // запись с отправкой; отмена — крестиком слева.
                  VoiceRecordingIndicator(
                    recording: _voiceRecording,
                    elapsed: Duration(seconds: _voiceSecs),
                    color: cs.primary,
                    onTap: () => _finishVoice(send: true),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    // Живой уровень голоса: столбики прыгают в такт громкости.
                    // Число столбиков считаем по доступной ширине (столбик с
                    // отступом — 5 px): рядом появился индикатор записи, и
                    // прежние фиксированные 22 на узком экране вылезали за
                    // край пилюли.
                    child: ValueListenableBuilder<double>(
                      valueListenable: _voice.level,
                      builder: (_, v, __) => LayoutBuilder(
                        builder: (_, box) {
                          final n = (box.maxWidth / 5)
                              .floor()
                              .clamp(0, 22)
                              .toInt();
                          return Row(
                            children: [
                              for (var i = 0; i < n; i++)
                                Padding(
                                  padding: const EdgeInsets.only(right: 2),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 90),
                                    width: 3,
                                    height: 4 +
                                        18 *
                                            (v *
                                                    (0.35 +
                                                        0.65 *
                                                            ((i * 7919) % 13) /
                                                            12))
                                                .clamp(0.0, 1.0),
                                    decoration: BoxDecoration(
                                      color: cs.primary.withValues(alpha: 0.85),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          GlassCircleButton(
            size: 50,
            color: cs.primary.withValues(alpha: 0.85),
            icon: Icon(Icons.send, color: cs.onPrimary),
            tooltip: tr('Отправить'),
            onTap: () => _finishVoice(send: true),
          ),
        ],
      );

  Widget _glassComposer(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      key: _barKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_pendingChart != null)
          Container(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.35),
            margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            decoration: BoxDecoration(
                color: cs.surface.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(20)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                    child: SingleChildScrollView(
                        child: AiChartView(spec: _pendingChart!))),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: tr('Убрать график'),
                  onPressed: () => setState(() => _pendingChart = null),
                ),
              ],
            ),
          ),
        if (_replyingTo != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: ChatReplyBar(
              title: _replyingTo!.direction == ChatMessageDirection.outgoing
                  ? tr('Ответ себе')
                  : tr('Ответ {p}', {
                      'p': _contact.isGroup
                          ? (_contact
                                  .member(_replyingTo!.senderId ?? '')
                                  ?.nickname ??
                              '')
                          : _contact.nickname
                    }),
              preview: ChatSyncService.previewOf(_replyingTo!),
              onCancel: () => setState(() => _replyingTo = null),
            ),
          ),
        _InputSafeArea(
          emojiOpen: _emojiOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: _voiceRecording
                ? _voiceBar(cs)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: GlassPill(
                          radius:
                              25, // постоянное — многострочный текст не раздувает скругление
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              IconButton(
                                onPressed: _toggleEmoji,
                                tooltip: _emojiOpen
                                    ? tr('Клавиатура')
                                    : tr('Смайлики'),
                                icon: Icon(_emojiOpen
                                    ? Icons.keyboard_outlined
                                    : Icons.emoji_emotions_outlined),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: _input,
                                  focusNode: _inputFocus,
                                  minLines: 1,
                                  maxLines: 5,
                                  textInputAction: TextInputAction.newline,
                                  decoration: InputDecoration(
                                    hintText: tr('Сообщение'),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                    contentPadding: const EdgeInsets.symmetric(
                                        vertical: 14),
                                  ),
                                ),
                              ),
                              // Одна кнопка вместо трёх: тап раскрывает список
                              // (HD, кружок, файл, ИИ) столбиком над кнопкой,
                              // а не дугой — так пункты ближе к пальцу
                              // (отзывы 05.11 и 16.11). Тап вне списка его
                              // закрывает (см. затемнение в fan_menu).
                              FanButton(
                                vertical: true,
                                tooltip: tr('Ещё'),
                                icon: const Icon(Icons.add_circle_outline),
                                items: [
                                  FanItem(
                                    label: VoiceRecorder.hd ? tr('Голосовые в HD') : tr('Голосовые в обычном качестве'),
                                    active: VoiceRecorder.hd,
                                    onSelect: () => setState(() => VoiceRecorder.hd = !VoiceRecorder.hd),
                                    child: const Text('HD'),
                                  ),
                                  FanItem(
                                    label: tr('Кружок: сначала настроить камеру'),
                                    onSelect: () {
                                      _recordCircle();
                                    },
                                    child: const Icon(Icons.videocam_outlined),
                                  ),
                                  FanItem(
                                    label: tr('Фото или файл'),
                                    onSelect: () {
                                      // Можно приложить следующий файл, пока
                                      // предыдущий ещё загружается: P2P ведёт
                                      // передачу по своему id (отзыв 19.11, 12:1).
                                      _attach();
                                    },
                                    child: const Icon(Icons.attach_file),
                                  ),
                                  FanItem(
                                    label: tr('Большой файл (Google Диск)'),
                                    onSelect: () {
                                      _attachLarge();
                                    },
                                    child: const Icon(Icons.upload_file),
                                  ),
                                  if (aiModuleOn(context))
                                    FanItem(
                                      label: tr('Написать с ИИ'),
                                      onSelect: () {
                                        if (!_sending && !_aiBusy) _composeWithAi();
                                      },
                                      child: _aiBusy
                                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                                          : const Icon(Icons.auto_awesome_outlined),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Пустое поле — микрофон (голосовое), есть текст — отправка.
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _input,
                        builder: (_, v, __) {
                          final empty =
                              v.text.trim().isEmpty && _pendingChart == null;
                          if (!empty || _sending) {
                            return GlassCircleButton(
                              size: 50,
                              color: cs.primary.withValues(alpha: 0.85),
                              // Текст можно отправлять и во время загрузки
                              // вложения: раньше кнопка гасла, и казалось, что
                              // второе сообщение «зависло» (отзыв 19.11, 11:20).
                              onTap: _send,
                              icon: Icon(Icons.send, color: cs.onPrimary),
                            );
                          }
                          // Тап — звук/видео; удержание: кнопка растёт вдвое, круг загрузки заполняется (до 0,7 с),
                          // затем идёт запись; отпустили — отправка; провели вверх — запись закрепляется.
                          return _RecordHold(
                            icon: Icon(_recVideo ? Icons.videocam : Icons.mic,
                                color: cs.onPrimary),
                            color: cs.primary.withValues(alpha: 0.85),
                            onTap: () => setState(() => _recVideo = !_recVideo),
                            onStart: () {
                              _recLocked = false;
                              if (_recVideo) {
                                // Кружок открывается в режиме «сначала настроить»: запись — красной кнопкой.
                                _recordCircle();
                              } else {
                                _startVoice();
                              }
                            },
                            onLock: () => setState(() => _recLocked = true),
                            onEnd: () {
                              if (_recLocked)
                                return; // закреплено: остановит сам пользователь
                              if (_recVideo) {
                                _circleFinish.value++;
                              } else if (_voiceRecording) {
                                _finishVoice(send: true);
                              }
                            },
                          );
                        },
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  void _measureBar() {
    final h = _barKey.currentContext?.size?.height;
    if (mounted && h != null && (h - _barHeight).abs() > 1) {
      setState(() => _barHeight = h);
      if (_atBottom) _scrollToEnd();
    }
  }

  // Клавиатура закрылась/открылась: поле ввода меняет высоту (отступ жестовой панели),
  // а State.build от этого не вызывается — без замера последнее сообщение остаётся под полем.
  @override
  void didChangeMetrics() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureBar());

  /// Плашка «Звонок идёт» поверх переписки: разговор можно свернуть, не
  /// сбрасывая, и вернуться к нему одним нажатием (отзыв 17.11 18:23).
  Widget _collapsedCallBanner(BuildContext context) {
    final c = CallSession.current;
    if (c == null || c.isEnded) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.secondaryContainer,
      borderRadius: BorderRadius.circular(14),
      elevation: 3,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => CallScreen(
            session: c,
            avatarBase64: _contact.avatarBase64,
            repo: widget.repo,
          ),
        )),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(children: [
            // Мини-окно с живым видео собеседника: свёрнутый звонок видно,
            // а не только читаемо (отзыв 17.11 «свернуть звонок без сброса»).
            if (c.video && c.remoteVideo)
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 48,
                  height: 64,
                  child: RTCVideoView(c.remoteRenderer,
                      objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
                ),
              )
            else
              Icon(Icons.call, size: 18, color: cs.onSecondaryContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                tr('Звонок идёт · {name}', {'name': c.peerName}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: cs.onSecondaryContainer, fontWeight: FontWeight.w600),
              ),
            ),
            IconButton(
              tooltip: tr('Завершить'),
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                await c.hangUp();
                if (context.mounted) setState(() {});
              },
              icon: const Icon(Icons.call_end, color: Color(0xFFE53935)),
            ),
            Text(tr('Вернуться'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }

  @override
  @override
  Widget build(BuildContext context) {
    // Мессенджер — отдельный модуль: при выключении экраны чата и звонков
    // показывают заглушку, данные переписки остаются на месте.
    return ModuleGuard(module: AppModule.messenger, child: _content(context));
  }

  Widget _content(BuildContext context) {
    // Высота плавающего низа меняется (ответ, график, многострочный текст) —
    // ленте нужен точный отступ, меряем после кадра.
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureBar());
    final topInset = MediaQuery.paddingOf(context).top + 60;
    return AnimatedBuilder(
      animation: widget.prefs,
      builder: (context, _) => PopScope(
        canPop: !_emojiOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _emojiOpen = false);
        },
        child: Scaffold(
          extendBodyBehindAppBar: true,
          appBar: _selecting
              ? AppBar(
                  leading: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _selected.clear())),
                  title: Text('${_selected.length}'),
                )
              : (_searching ? _searchHeader(context) : _glassHeader(context)),
          // resizeToAvoidBottomInset выключен намеренно — Scaffold сам иногда
          // не отыгрывает обратное схлопывание после закрытия клавиатуры
          // системным жестом "назад" (а не тапом), оставляя пустой отступ.
          // AnimatedPadding реагирует на MediaQuery сам, на каждой перестройке,
          // и не завязан на то, как именно клавиатуру закрыли.
          resizeToAvoidBottomInset: false,
          body: _KeyboardPad(
            child: Column(
              children: [
                Expanded(
                  // Отзыв 49e2ed6b: фон чата был полупрозрачным, и когда он
                  // открывался поверх экрана мишени, сквозь него просвечивала
                  // цветная маска обоев — мишень «накрывало» фиолетовым.
                  // Непрозрачная подложка под обоями закрывает это.
                  child: ColoredBox(
                    color: Theme.of(context).colorScheme.surface,
                    child: Container(
                    decoration: EconomyMode.on ? null : widget.prefs.wallpaperDecoration,
                    child: Stack(
                      children: [
                        if (EconomyMode.on || widget.prefs.wallpaperDecoration == null)
                          Positioned.fill(
                              child: AppBackdrop(
                                  kind: 'messenger',
                                  child: const SizedBox.shrink())),
                        // Разговор свёрнут — возвращаемся к нему из чата.
                        if (CallSession.current != null && !CallSession.current!.isEnded)
                          Positioned(
                            left: 12,
                            right: 12,
                            top: MediaQuery.paddingOf(context).top + 64,
                            child: _collapsedCallBanner(context),
                          ),
                        _messages.isEmpty
                            ? EmptyState(
                                icon: Icons.forum_outlined,
                                text: tr('Переписки пока нет'))
                            // Перевёрнутая лента: низ (новые) закреплён — при
                            // открытии клавиатуры последние сообщения остаются
                            // видны, а подгрузка картинок выше не сдвигает экран.
                            : NotificationListener<ScrollNotification>(
                                onNotification: _onListScroll,
                                child: ScrollablePositionedList.builder(
                                  itemScrollController: _itemCtl,
                                  itemPositionsListener: _itemPos,
                                  reverse: true,
                                  padding: EdgeInsets.fromLTRB(
                                      12,
                                      _selecting ? 12 : topInset,
                                      12,
                                      _barHeight +
                                          18), // запас: последнее сообщение не прячется под полем ввода
                                  itemCount: _messages.length,
                                  itemBuilder: (context, i) {
                                    _ensureStacks();
                                    final idx = _messages.length - 1 - i;
                                    final m = _messages[idx];
                                    final item = _stackHidden.contains(m.id)
                                        ? const SizedBox.shrink()
                                        : (_stackLeader[m.id] != null
                                            ? _stackItem(_stackLeader[m.id]!)
                                            : _item(m));
                                    // Первое сообщение дня — плашка с датой над ним (как в Telegram).
                                    if (idx > 0 &&
                                        _sameDay(_messages[idx - 1].createdAt,
                                            m.createdAt)) return item;
                                    return Column(children: [
                                      _dayChip(m.createdAt),
                                      item
                                    ]);
                                  },
                                )),
                        // Индикатор проверки новых сообщений (после протяжки вниз у нижнего края).
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: _barHeight + 8,
                          child: IgnorePointer(
                            child: Center(
                              child: ValueListenableBuilder<bool>(
                                valueListenable: _pullChecking,
                                builder: (_, on, __) => !on
                                    ? const SizedBox
                                        .shrink() // без скрытого индикатора: он анимируется постоянно
                                    : Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: const BoxDecoration(
                                            color: Colors.black54,
                                            shape: BoxShape.circle),
                                        child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const SizedBox(
                                                  width: 14,
                                                  height: 14,
                                                  child:
                                                      CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                          color: Colors.white)),
                                            ]),
                                      ),
                              ),
                            ),
                          ),
                        ),
                        // Лента уходит под шапку и поле ввода с мягким затемнением.
                        Positioned.fill(
                          child: EdgeShade(
                              top: _selecting ? 0 : topInset + 16,
                              bottom: _barHeight + 24),
                        ),
                        Positioned(
                          right: 12,
                          bottom: _barHeight + 12,
                          child: ValueListenableBuilder<bool>(
                            valueListenable: _showJumpToEnd,
                            builder: (_, show, __) => show
                                ? ValueListenableBuilder<int>(
                                    valueListenable: _newBelow,
                                    builder: (_, n, __) => Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        GlassCircleButton(
                                            size: 44,
                                            onTap: _scrollToEnd,
                                            icon: const Icon(
                                                Icons.arrow_downward)),
                                        if (n > 0)
                                          Positioned(
                                            top: -6,
                                            right: -4,
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .primary,
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: Text('$n',
                                                  style: TextStyle(
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .onPrimary,
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w700)),
                                            ),
                                          ),
                                      ],
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ),
                        if (_selecting) _selectionActions(context),
                        Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: _glassComposer(context)),
                      ],
                    ),
                  ),
                ),
              ),
                if (_emojiOpen)
                  EmojiPicker(
                    textEditingController: _input,
                    config: Config(
                      height: 280,
                      locale: const Locale('ru'),
                      emojiViewConfig: EmojiViewConfig(
                        backgroundColor: Theme.of(context).colorScheme.surface,
                        emojiSizeMax: 30,
                        columns: 8,
                      ),
                      categoryViewConfig: CategoryViewConfig(
                        backgroundColor: Theme.of(context).colorScheme.surface,
                        indicatorColor: Theme.of(context).colorScheme.primary,
                        iconColorSelected:
                            Theme.of(context).colorScheme.primary,
                        backspaceColor: Theme.of(context).colorScheme.primary,
                      ),
                      bottomActionBarConfig:
                          const BottomActionBarConfig(enabled: false),
                      searchViewConfig: SearchViewConfig(
                        backgroundColor: Theme.of(context).colorScheme.surface,
                        hintText: tr('Поиск'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static bool _sameDay(DateTime a, DateTime b) {
    final x = a.toLocal(), y = b.toLocal();
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }

  static const _months = [
    /*tr*/ 'января',
    /*tr*/ 'февраля',
    /*tr*/ 'марта',
    /*tr*/ 'апреля',
    /*tr*/ 'мая',
    /*tr*/ 'июня',
    /*tr*/ 'июля',
    /*tr*/ 'августа',
    /*tr*/ 'сентября',
    /*tr*/ 'октября',
    /*tr*/ 'ноября',
    /*tr*/ 'декабря',
  ];

  /// «Сегодня» / «Вчера» / «26 сентября» (другой год — «26 сентября 2025»).
  static String dayLabel(DateTime t, DateTime now) {
    final d = DateTime(t.year, t.month, t.day);
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(d).inDays;
    if (diff == 0) return tr('Сегодня');
    if (diff == 1) return tr('Вчера');
    final base = '${t.day} ${tr(_months[t.month - 1])}';
    return t.year == now.year ? base : '$base ${t.year}';
  }

  Widget _dayChip(DateTime t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: GlassPill(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            child: Text(dayLabel(t.toLocal(), DateTime.now()),
                style: Theme.of(context)
                    .textTheme
                    .labelMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
          ),
        ),
      );

  /// Карточка подключения тренера вместо сырого текста сообщения.
  Widget _coachCardItem(ChatMessage m) {
    final d = CoachLink.parse(m.text) ?? const {};
    final mine = m.direction == ChatMessageDirection.outgoing;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final st = _coachLink.state(m.clientMessageId);
    final k = '${d['k']}';
    String title;
    var lines = <String>[];
    Widget? actions;
    switch (k) {
      case 'coach_req':
        title = mine
            ? tr('Запрос тренеру отправлен')
            : tr('Запрос на добавление в спортсмены');
        final birth = '${d['birth'] ?? ''}';
        final shownBirth = birth.length >= 10
            ? '${birth.substring(8, 10)}.${birth.substring(5, 7)}.${birth.substring(0, 4)}'
            : (d['birth_year'] != null ? '${d['birth_year']}' : '');
        lines = [
          if ('${d['name'] ?? ''}'.isNotEmpty) '${d['name']}',
          if (shownBirth.isNotEmpty)
            tr('Дата рождения: {d}', {'d': shownBirth}),
          if ('${d['region'] ?? ''}'.isNotEmpty)
            tr('Регион: {r}', {'r': d['region']}),
        ];
        if (!mine) {
          if (st == null) {
            actions = Wrap(spacing: 8, runSpacing: 6, children: [
              FilledButton(
                onPressed: () async {
                  await _coachLink.answerRequest(m, accept: true);
                  if (mounted) setState(() {});
                },
                child: Text(tr('Добавить')),
              ),
              OutlinedButton(
                onPressed: () async {
                  await _coachLink.answerRequest(m, accept: false);
                  if (mounted) setState(() {});
                },
                child: Text(tr('Отказать')),
              ),
            ]);
          } else {
            lines.add(st == 'yes'
                ? tr('Вы приняли запрос — ждём доступ от спортсмена')
                : tr('Вы отказали'));
          }
        }
      case 'coach_invite':
        title = mine
            ? tr('Приглашение отправлено')
            : tr('Тренер приглашает вас подключиться');
        if ('${d['name'] ?? ''}'.isNotEmpty) lines.add('${d['name']}');
        if (!mine) {
          if (st == null) {
            lines.add(tr(
                'Он увидит ваши тренировки только после вашего согласия на следующем шаге.'));
            actions = Wrap(spacing: 8, runSpacing: 6, children: [
              FilledButton(
                onPressed: () async {
                  await _coachLink.answerInvite(m, accept: true);
                  if (mounted) setState(() {});
                },
                child: Text(tr('Принять')),
              ),
              OutlinedButton(
                onPressed: () async {
                  await _coachLink.answerInvite(m, accept: false);
                  if (mounted) setState(() {});
                },
                child: Text(tr('Отказать')),
              ),
            ]);
          } else {
            lines.add(st == 'yes'
                ? tr('Вы приняли приглашение — отправлен запрос тренеру')
                : tr('Вы отказали'));
          }
        }
      case 'coach_ok':
        title = mine ? tr('Вы приняли спортсмена') : tr('Тренер принял запрос');
        if (!mine) {
          lines.add(switch (st) {
            'done' => tr('Доступ тренеру выдан'),
            'needs_db' => tr(
                'Чтобы выдать доступ, подключите свою базу: Настройки → Данные и синхронизация'),
            'error' => tr(
                'Не удалось выдать доступ — попробуем снова при открытии переписки'),
            _ => tr('Выдаём доступ…'),
          });
        }
      case 'coach_no':
        title = mine ? tr('Вы отказали') : tr('Тренер отклонил запрос');
      case 'coach_grant':
        title = mine ? tr('Доступ тренеру выдан') : tr('Спортсмен добавлен');
        if (!mine)
          lines.add(st == 'done'
              ? tr('Он в вашем списке спортсменов')
              : tr('Сохраняем…'));
      default:
        title = tr('Сообщение');
    }
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.how_to_reg_outlined, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Flexible(child: Text(title, style: theme.textTheme.titleSmall)),
              ]),
              for (final l in lines)
                Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(l, style: theme.textTheme.bodySmall)),
              if (actions != null)
                Padding(
                    padding: const EdgeInsets.only(top: 10), child: actions),
            ]),
      ),
    );
  }

  /// Приглашение в финал: вместо длинного кода — карточка с кнопками «Подключиться» и «Отказаться».
  Widget _finalInviteItem(ChatMessage m, FinalsInvite inv) {
    final mine = m.direction == ChatMessageDirection.outgoing;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final db = context.read<AppDataStore>().db;
    final usable = !inv.expired && !FinalsInviteStore.isEnded(db, inv.token);
    final intro =
        (m.text ?? '').replaceAll(FinalsInvite.codePattern, '').trim();
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.emoji_events_outlined, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Flexible(
                    child: Text(
                        mine
                            ? tr('Приглашение в финал отправлено')
                            : tr('Приглашение в финал'),
                        style: theme.textTheme.titleSmall)),
              ]),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    tr('Вас приглашают участвовать {r}',
                        {'r': finalRoleWord(inv.role)}),
                    style: theme.textTheme.bodySmall),
              ),
              if (!usable)
                Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(tr('Приглашение больше не действует'),
                        style: theme.textTheme.bodySmall))
              else if (!mine)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Wrap(spacing: 8, runSpacing: 6, children: [
                    FilledButton(
                      onPressed: () async {
                        await joinFinal(
                            context, context.read<AppDataStore>(), inv);
                        if (mounted) setState(() {});
                      },
                      child: Text(tr('Подключиться')),
                    ),
                    OutlinedButton(
                      onPressed: () {
                        FinalsInviteStore.markEnded(db, inv.token);
                        FinalsInviteStore.purge(db);
                        _reload();
                      },
                      child: Text(tr('Отказаться')),
                    ),
                  ]),
                ),
              if (intro.isNotEmpty && mine)
                Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(tr('Получатель увидит кнопки подключения'),
                        style: theme.textTheme.labelSmall)),
            ]),
      ),
    );
  }

  Widget _item(ChatMessage m) {
    if (CoachLink.isCard(m.text)) return _coachCardItem(m);
    final finalInv = FinalsInvite.parse(m.text ?? '');
    if (finalInv != null) return _finalInviteItem(m, finalInv);
    final selected = _selected.contains(m.id);
    final mine = m.direction == ChatMessageDirection.outgoing;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Dismissible(
        key: ValueKey(m.id),
        direction:
            _selecting ? DismissDirection.none : DismissDirection.startToEnd,
        // Свайп только показывает жест "ответить" и всегда возвращает пузырь
        // на место (решение пользователя: ответ свайпом за само сообщение).
        confirmDismiss: (_) async {
          _reply(m);
          return false;
        },
        background: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Icon(Icons.reply_outlined,
              color: Theme.of(context).colorScheme.primary),
        ),
        child: GestureDetector(
          onTap: _selecting ? () => _toggleSelect(m.id) : null,
          onLongPress: () => _toggleSelect(m.id),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOut,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: selected
                  ? Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.15)
                  // После перехода к оригиналу ответа пузырь коротко светится:
                  // прокрутка без вспышки не отвечает на вопрос «а какой это был».
                  : (_flashId == m.id
                      ? Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.18)
                      : null),
              border: _flashId == m.id
                  ? Border.all(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.45))
                  : null,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment:
                  mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _Bubble(
                  message: m,
                  prefs: widget.prefs,
                  senderName: _contact.isGroup &&
                          m.direction == ChatMessageDirection.incoming
                      ? (_contact.member(m.senderId ?? '')?.nickname ?? '—')
                      : null,
                  translation: _translations[m.id],
                  masked: _isMasked(m),
                  translating: _translating.contains(m.id),
                  translationError: _translationErrors[m.id],
                  onRetry: () => _retry(m),
                  onAckCall: () => _ackCall(m),
                  onCancelCall: () => _cancelCall(m),
                  onOpenFile: () => _openAttachment(m),
                  onOpenAudio: () => _openAudioFull(m),
                  onTapReply: () => _goToOriginal(m),
                  photos: _photos,
                  onLoadMedia: () => _mediaSource(m),
                  onSave: () => _saveAttachment(m),
                  saved: _saved.contains(m.clientMessageId),
                  downloading: _downloading.contains(m.id),
                  highlight: _searchQuery,
                ),
                _reactionChips(m),
                // Выбрано одно сообщение — панель реакций прямо под ним.
                if (_selected.length == 1 && selected)
                  ReactionBar(
                    key: ValueKey('react-${m.id}'),
                    recent: widget.prefs.recentReactions,
                    mine: _reactions[m.clientMessageId]?[widget.auth.userId],
                    onPick: (e) {
                      widget.prefs.addRecentReaction(e);
                      setState(() => _selected.clear());
                      _react(m, e);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Текст с подсвеченными совпадениями со словом поиска по чату (без учёта
/// регистра и ё/е).
Widget _highlightedText(String text, TextStyle? style, String query) {
  if (query.isEmpty) return Text(text, style: style);
  String norm(String t) => t.toLowerCase().replaceAll('ё', 'е');
  final hay = norm(text), needle = norm(query);
  if (hay.length != text.length || needle.isEmpty || !hay.contains(needle)) {
    return Text(text, style: style);
  }
  final spans = <TextSpan>[];
  var from = 0;
  while (true) {
    final i = hay.indexOf(needle, from);
    if (i < 0) break;
    if (i > from) spans.add(TextSpan(text: text.substring(from, i)));
    spans.add(TextSpan(
        text: text.substring(i, i + needle.length),
        style: const TextStyle(
            backgroundColor: Color(0xAAFFC107), color: Colors.black)));
    from = i + needle.length;
  }
  if (from < text.length) spans.add(TextSpan(text: text.substring(from)));
  return Text.rich(TextSpan(style: style, children: spans));
}

/// Сохранение в папку Nexus идёт без уведомления; сообщаем только о неудаче.
void _toastSaved(BuildContext context, bool ok) {
  if (ok) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(tr('Не удалось сохранить файл'))));
}

class _Bubble extends StatelessWidget {
  final ChatMessage message;
  final ChatPreferences prefs;
  final String? translation;
  final bool masked;
  final bool translating;
  final String? translationError;
  final VoidCallback onRetry;
  final VoidCallback onAckCall;
  final VoidCallback onCancelCall;
  final VoidCallback onOpenFile;

  /// Тап по цитате ответа — перейти к оригиналу (прокрутка + подсветка).
  final VoidCallback onTapReply;

  /// Открыть аудиофайл в полноэкранном плеере (скорость, слайдер).
  final VoidCallback onOpenAudio;

  /// Все фото переписки — для листания в полноэкранном просмотре.
  final List<ChatMessage> photos;

  /// Источник для голосового/кружка (скачивает с сервера при первом обращении).
  final Future<MediaSource?> Function() onLoadMedia;

  /// Сохранить вложение в папку Nexus (кнопка «Загрузить», один раз).
  final VoidCallback onSave;

  /// Вложение уже сохранено — кнопка «Загрузить» больше не показывается.
  final bool saved;

  /// Большой файл сейчас скачивается с сервера.
  final bool downloading;

  /// Слово поиска по чату — подсвечивается в тексте.
  final String highlight;

  /// Автор входящего в группе (в личном чате — null).
  final String? senderName;
  const _Bubble({
    required this.message,
    required this.prefs,
    this.senderName,
    required this.translation,
    required this.masked,
    required this.translating,
    required this.translationError,
    required this.onRetry,
    required this.onAckCall,
    required this.onCancelCall,
    required this.onOpenFile,
    required this.onTapReply,
    required this.onOpenAudio,
    this.photos = const [],
    required this.onLoadMedia,
    required this.onSave,
    required this.saved,
    required this.downloading,
    required this.highlight,
  });

  static const double _imageMaxWidth = 260;

  /// Иконка вызова — меняется по статусу (см. класс-докстринг
  /// `ChatMessage.callStatus`), чтобы "висящий" вызов, "тренер идёт" и
  /// "отменён" были заметно разными пузырями, а не одинаковым рупором.
  static IconData _callIcon(String? status) => switch (status) {
        'acknowledged' => Icons.directions_walk,
        'cancelled' => Icons.call_missed_outlined,
        _ => Icons.campaign_outlined,
      };

  /// [mine] — это МОЙ исходный вызов (я звонил) или чужой (звонили мне).
  static String _callLabel(bool mine, String? status) => switch (status) {
        'acknowledged' => mine ? tr('Тренер идёт') : tr('Вы согласились идти'),
        'cancelled' =>
          mine ? tr('Вызов отменён') : tr('Пропущенный — помощь не нужна'),
        _ => mine ? tr('Вы позвали') : tr('Вас позвали'),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final mine = message.direction == ChatMessageDirection.outgoing;
    final isError = message.status == ChatMessageStatus.error;
    final base = isError
        ? cs.errorContainer
        : (mine ? prefs.mineBubbleColor : prefs.otherBubbleColor);
    final fg = isError
        ? cs.onErrorContainer
        : (mine ? prefs.mineTextColor : prefs.otherTextColor);
    // График (```chart) рисуется отдельной карточкой над пузырём.
    final (captionText, chart) =
        message.text == null ? ('', null) : AiService.splitChart(message.text!);
    final hasCaption = captionText.isNotEmpty;
    final radius = prefs.bubbleRadius;
    final textStyle = theme.textTheme.bodyMedium?.copyWith(
      color: fg,
      fontSize: (theme.textTheme.bodyMedium?.fontSize ?? 14) * prefs.fontScale,
    );
    final isImage = message.type == ChatMessageType.image &&
        message.attachmentBase64 != null;
    // Фото без подписи — совсем без рамки/фона (решение пользователя):
    // рамка появляется, только только когда под фото есть что оборачивать
    // (подпись или цитата ответа).
    final isBareImage =
        isImage && !hasCaption && message.replyToPreview == null;

    final decoration = BoxDecoration(
      // Лёгкий градиент вместо плоской заливки — тот самый "3D"-эффект
      // (пункт 7): верх чуть светлее, низ чуть темнее.
      gradient: bubbleGradient(base),
      boxShadow: prefs.shadowEnabled
          ? [
              BoxShadow(
                  color: Colors.black.withValues(alpha: prefs.shadowIntensity),
                  blurRadius: 10,
                  offset: const Offset(0, 4))
            ]
          : null,
    );

    // Всё, что идёт ПОСЛЕ фото (или само по себе, если фото нет) —
    // цитата ответа, подпись/текст, статус перевода. У фото с подписью
    // это отдельный блок под картинкой, у остальных типов — единственное
    // содержимое рамки.
    final captionContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (senderName != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(
              senderName!,
              style: theme.textTheme.labelMedium?.copyWith(
                color: chatSenderColor(message.senderId ?? senderName!),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        if (message.replyToPreview != null) ...[
          // Тап по цитате — переход к оригиналу (прокрутка + подсветка).
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTapReply,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: fg.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border(
                    left: BorderSide(color: fg.withValues(alpha: 0.5), width: 3)),
              ),
              child: Text(
                message.replyToPreview!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: fg.withValues(alpha: 0.85)),
              ),
            ),
          ),
        ],
        if (message.type == ChatMessageType.audio) ...[
          VoicePlayerBar(
            durationSec:
                _ChatThreadScreenState._secondsFromName(message.attachmentName),
            fg: fg,
            load: onLoadMedia,
            seed: message.clientMessageId,
            wave: _ChatThreadScreenState._waveFromName(message.attachmentName),
          ),
          const SizedBox(height: 4),
        ] else if (message.type == ChatMessageType.video) ...[
          ValueListenableBuilder<Map<String, double>>(
            valueListenable: ChatSyncService.uploadProgress,
            builder: (_, map, __) => CircleVideo(
              durationSec: _ChatThreadScreenState._secondsFromName(
                  message.attachmentName),
              load: onLoadMedia,
              poster: message.attachmentBase64 != null ||
                  message.attachmentLocalPath != null,
              // Свой кружок, пока уходит, и чужой, пока скачивается, — плавная анимация передачи.
              busy: downloading ||
                  (mine && message.status == ChatMessageStatus.sending),
              progress: map[message.clientMessageId],
            ),
          ),
          const SizedBox(height: 4),
        ] else if (!isImage && message.type == ChatMessageType.file) ...[
          // Аудиофайл — маленький плеер прямо в пузыре (отзыв 02.11.2026:
          // присланный mp3 не открывался и уходил в «неизвестный файл»).
          if (AttachmentViewer.isAudio(
              message.attachmentName ?? '', message.attachmentMime))
            AudioFileBubble(
              name: message.attachmentName ?? tr('Запись'),
              size: message.attachmentSize,
              fg: fg,
              mine: mine,
              remote: message.attachmentBase64 == null &&
                  message.attachmentLocalPath == null &&
                  message.driveFileId != null,
              busy: downloading,
              load: onLoadMedia,
              onOpenFull: onOpenAudio,
              // «Скачать» — и для своих тоже: файл уходит в «Загрузки»
              // устройства, откуда его видно другим приложениям.
              onSave: !saved &&
                      (message.attachmentBase64 != null ||
                          message.attachmentLocalPath != null)
                  ? onSave
                  : null,
              saved: saved,
            )
          else
            // Ярлык файла: расширение на кнопке, название снизу. Нажатие
            // открывает файл внутри приложения (большой файл с сервера при
            // первом нажатии скачивается незаметно). Кнопка «Загрузить»
            // (сохранить в папку Nexus) показывается один раз.
            FileChip(
              name: message.attachmentName ?? tr('Файл'),
              size: message.attachmentSize,
              fg: fg,
              remote: message.attachmentBase64 == null &&
                  message.attachmentLocalPath == null &&
                  message.driveFileId != null,
              busy: downloading,
              onSave: !mine &&
                      !saved &&
                      (message.attachmentBase64 != null ||
                          message.attachmentLocalPath != null)
                  ? onSave
                  : null,
              onTap: onOpenFile,
            ),
          // Передача напрямую (P2P): полоса прогресса под файлом.
          ValueListenableBuilder<Map<String, double>>(
            valueListenable: ChatSyncService.uploadProgress,
            builder: (_, map, __) {
              final pr = map[message.clientMessageId];
              final sendingNow =
                  mine && message.status == ChatMessageStatus.sending;
              if ((pr == null && !sendingNow) ||
                  (message.attachmentBase64 != null && !sendingNow))
                return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: pr, minHeight: 5),
                ),
              );
            },
          ),
          const SizedBox(height: 6),
        ] else if (message.type == ChatMessageType.image && !isImage) ...[
          // Сообщение-фото есть, а самого изображения нет (загрузка оборвалась).
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.broken_image_outlined, color: fg),
            const SizedBox(width: 8),
            Text(
                mine
                    ? tr('Фото не отправлено целиком')
                    : tr('Фото не загрузилось, попросите отправить ещё раз'),
                style: theme.textTheme.bodySmall?.copyWith(color: fg)),
          ]),
          const SizedBox(height: 6),
        ] else if (!isImage && message.type == ChatMessageType.call) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_callIcon(message.callStatus), color: fg),
              const SizedBox(width: 8),
              Text(
                _callLabel(mine, message.callStatus),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: fg, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          // Кнопка действия — только пока вызов ещё "висит" (никто не
          // отреагировал): собеседник может подтвердить "Иду", сам
          // звонивший — отменить, если помощь больше не нужна.
          if (message.callStatus == null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: mine
                  ? TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: fg, padding: EdgeInsets.zero),
                      onPressed: onCancelCall,
                      child: Text(tr('Отменить')),
                    )
                  : FilledButton(
                      onPressed: onAckCall,
                      child: Text(tr('Иду')),
                    ),
            ),
          ],
        ],
        // Перевод показывается ПОД оригиналом (если он отличается от него:
        // совпавший текст — тот же язык — не дублируем).
        if (hasCaption)
          // Text, не SelectableText — своё выделение перехватывало долгое
          // нажатие раньше меню действий (мешало открыть его на
          // Android). Копирование теперь только через меню.
          // Пока идёт перевод — оригинал чуть бледнее, высота не меняется.
          Opacity(
              opacity: translating ? 0.6 : 1,
              child: highlight.isEmpty && LinkedMessageText.hasLink(captionText)
                  ? LinkedMessageText(text: captionText, style: textStyle)
                  : _highlightedText(captionText, textStyle, highlight)),
        if (masked &&
            translation != null &&
            translation!.trim().isNotEmpty &&
            translation!.trim() != captionText.trim()) ...[
          const SizedBox(height: 4),
          Divider(height: 1, thickness: 0.6, color: fg.withValues(alpha: 0.25)),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 3, right: 4),
                child: Icon(Icons.translate_outlined,
                    size: 13, color: fg.withValues(alpha: 0.7)),
              ),
              Flexible(
                child: Text(translation!, style: textStyle),
              ),
            ],
          ),
        ],
      ],
    );

    // «Скачать» — только получателю (у отправителя фото и так есть);
    // «Поделиться» (переслать в другое приложение) — обоим, если разрешено.
    Widget roundAction(IconData icon, String tip, VoidCallback onTap) =>
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Material(
            color: Colors.black.withValues(alpha: 0.45),
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Tooltip(
                message: tip,
                child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(icon, color: Colors.white, size: 18)),
              ),
            ),
          ),
        );

    Widget withDownloadButton(Widget image) {
      // Сохранять и пересылать можно всегда (решение пользователя).
      final canDownload = !mine;
      const canShare = true;
      final name = message.attachmentName ?? 'photo.jpg';
      return Stack(
        children: [
          image,
          Positioned(
            right: 6,
            bottom: 6,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canShare)
                  roundAction(
                      Icons.share_outlined,
                      tr('Поделиться'),
                      () => ChatMediaUtils.shareAttachment(
                          base64Decode(message.attachmentBase64!),
                          name,
                          message.attachmentMime)),
                if (canDownload && !saved)
                  roundAction(Icons.download_outlined, tr('Скачать'), onSave),
              ],
            ),
          ),
        ],
      );
    }

    void openFullscreen() {
      // Листаем все фото переписки свайпом (от старых к новым).
      final at = photos.indexWhere((m) => m.id == message.id);
      PhotoViewerScreen.open(context,
          ChatMediaUtils.imageOf(message.id, message.attachmentBase64!),
          gallery: at < 0
              ? null
              : [
                  for (final m in photos)
                    ChatMediaUtils.imageOf(m.id, m.attachmentBase64!)
                ],
          index: at < 0 ? 0 : at);
    }

    // «Кружок» без подписи и ответа — без рамки пузыря (только сам круг).
    final isBareCircle = message.type == ChatMessageType.video &&
        !hasCaption &&
        message.replyToPreview == null;

    final Widget frame;
    if (isBareCircle) {
      frame = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: captionContent);
    } else if (isBareImage) {
      frame = ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: withDownloadButton(GestureDetector(
          onTap: openFullscreen,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _imageMaxWidth),
            child: Image(
                image: ChatMediaUtils.imageOf(
                    message.id, message.attachmentBase64!),
                fit: BoxFit.contain,
                gaplessPlayback: true),
          ),
        )),
      );
    } else if (isImage) {
      // Рамка только позади подписи, шириной ровно с фото (решение
      // пользователя) — IntrinsicWidth подгоняет колонку под самый
      // широкий элемент (фото), а stretch растягивает подпись под неё.
      frame = IntrinsicWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
              child: withDownloadButton(GestureDetector(
                onTap: openFullscreen,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _imageMaxWidth),
                  child: Image(
                      image: ChatMediaUtils.imageOf(
                          message.id, message.attachmentBase64!),
                      fit: BoxFit.cover,
                      gaplessPlayback: true),
                ),
              )),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: decoration.copyWith(
                  borderRadius:
                      BorderRadius.vertical(bottom: Radius.circular(radius))),
              child: captionContent,
            ),
          ],
        ),
      );
    } else {
      frame = Container(
        constraints: const BoxConstraints(maxWidth: 480),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration:
            decoration.copyWith(borderRadius: BorderRadius.circular(radius)),
        child: captionContent,
      );
    }

    // Уровень загрузки вложения поверх превью — вместо мгновенного
    // «залипания» на статусе «отправляется» до внезапного «отправлено»
    // (решение пользователя). Фото/файл и так уже видно из локальных
    // байт сразу же, тут только индикатор поверх него.
    final framedWithProgress = mine &&
            message.status == ChatMessageStatus.sending &&
            message.attachmentBase64 != null
        ? ValueListenableBuilder<Map<String, double>>(
            valueListenable: ChatSyncService.uploadProgress,
            builder: (context, progress, _) {
              final p = progress[message.clientMessageId];
              if (p == null) return frame;
              // Фото «проявляется»: размытие и затемнение уходят по мере загрузки;
              // плавная анимация сглаживает рывки порций, а после 100% (ждём ответ
              // сервера) значок пульсирует.
              return TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: p),
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                builder: (context, v, _) {
                  final sigma = (1 - v) * 9;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      ImageFiltered(
                        imageFilter:
                            ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                        child: frame,
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(radius),
                            child: ColoredBox(
                                color: Colors.black
                                    .withValues(alpha: 0.30 * (1 - v))),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(12)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                value: v >= 0.999 ? null : v,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text('${(v * 100).round()}%',
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 11)),
                          ]),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          )
        : frame;

    // Без Align: место в строке задаёт _item — тогда свайп ловит только пузырь.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        // Рамка — только содержимое сообщения. Дата, статус и пометка
        // "изменено" вынесены НАРУЖУ, тем же краем, что и сам пузырь
        // (решение пользователя, пункт 2 списка правок).
        if (chart != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: AiChartView(spec: chart),
          ),
        if (hasCaption ||
            chart == null ||
            message.replyToPreview != null ||
            senderName != null)
          framedWithProgress,
        const SizedBox(height: 3),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.edited) ...[
                Text(tr('изменено'),
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.hintColor)),
                const SizedBox(width: 6),
              ],
              Text(
                DateFormat('HH:mm').format(message.createdAt.toLocal()),
                // Время — только у последнего сообщения минуты (отзыв 19.11):
                // подряд идущие сообщения не повторяют одно и то же время.
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.hintColor)
                    .copyWith(
                      color: _ChatThreadScreenState.showsTime(message.id)
                          ? theme.hintColor
                          : Colors.transparent,
                    ),
              ),
              if (mine) ...[
                const SizedBox(width: 6),
                // Одна серая ✓ — дошло (на сервере или уже на устройстве, но
                // не прочитано), синие ✓✓ — прочитано. Промежуточного
                // «доставлено, но двумя галочками» нет — путает с «прочитано».
                if (!message.readByPeer &&
                    message.status == ChatMessageStatus.sending)
                  // Идёт отправка: крутится индикатор, пока нет ответа сервера.
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.6, color: theme.hintColor),
                  )
                else
                  Icon(
                    message.readByPeer
                        ? Icons.done_all
                        : _statusIcon(message.status),
                    size: 14,
                    color: message.readByPeer
                        ? const Color(0xFF34B7F1)
                        : (message.status == ChatMessageStatus.error
                            ? theme.colorScheme.error
                            : theme.hintColor),
                  ),
              ],
              if (translationError != null) ...[
                const SizedBox(width: 6),
                GestureDetector(
                  onTapDown: (d) => showChatErrorBubble(
                      context, d.globalPosition, translationError!),
                  child: const Icon(Icons.translate_outlined,
                      size: 13, color: Colors.red),
                ),
              ],
            ],
          ),
        ),
        if (mine && message.status == ChatMessageStatus.error) ...[
          const SizedBox(height: 2),
          Text(tr('Отправка прервана'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.error)),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 14),
            label: Text(tr('Повторить')),
            style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
          ),
        ],
        const SizedBox(height: 5),
      ],
    );
  }

  IconData _statusIcon(ChatMessageStatus s) => switch (s) {
        ChatMessageStatus.sending => Icons.schedule,
        ChatMessageStatus.sent => Icons.check,
        ChatMessageStatus.delivered =>
          Icons.check, // дошло, но не прочитано — одна галочка
        ChatMessageStatus.error => Icons.error_outline,
      };
}

/// Подъём содержимого над клавиатурой. Экран НЕ меняет размер при её анимации (это
/// пересобирало и перекладывало всю ленту на каждом кадре — рывки, особенно когда
/// скорость анимации клавиатуры неравномерна), а только сдвигается целиком
/// трансформацией: лента внизу закреплена, поле ввода едет вместе с клавиатурой.
/// Читает высоту клавиатуры только здесь.
class _KeyboardPad extends StatelessWidget {
  final Widget child;
  const _KeyboardPad({required this.child});

  @override
  Widget build(BuildContext context) => Transform.translate(
      offset: Offset(0, -MediaQuery.viewInsetsOf(context).bottom),
      child: child);
}

/// Нижний отступ поля ввода (жестовая панель): виден, пока клавиатура закрыта.
/// Отдельный виджет — чтобы высота клавиатуры не пересобирала весь экран.
class _InputSafeArea extends StatelessWidget {
  final bool emojiOpen;
  final Widget child;
  const _InputSafeArea({required this.emojiOpen, required this.child});

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        bottom: !emojiOpen && MediaQuery.viewInsetsOf(context).bottom == 0,
        child: child,
      );
}

/// Кнопка записи: тап, удержание с анимацией (рост в 2 раза и круг загрузки), свайп вверх — закрепить.
class _RecordHold extends StatefulWidget {
  final Widget icon;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback onStart;
  final VoidCallback onLock;
  final VoidCallback onEnd;
  const _RecordHold(
      {required this.icon,
      required this.color,
      required this.onTap,
      required this.onStart,
      required this.onLock,
      required this.onEnd});

  @override
  State<_RecordHold> createState() => _RecordHoldState();
}

class _RecordHoldState extends State<_RecordHold>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 700));
  bool _down = false, _started = false, _locked = false;
  bool _disposed = false;
  double _downY = 0;
  DateTime _downAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (_disposed) return;
      if (s == AnimationStatus.completed && _down && !_started) {
        _started = true;
        HapticFeedback.mediumImpact();
        widget.onStart();
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _down = false;
    _c.dispose();
    super.dispose();
  }

  void _up() {
    // Отзыв 02.12: экран могли закрыть прямо во время удержания — после
    // dispose нельзя дёргать reverse()/колбэки.
    if (_disposed || !_down) return;
    _down = false;
    if (_started) {
      if (!_locked) widget.onEnd();
    } else if (DateTime.now().difference(_downAt) <
        const Duration(milliseconds: 300)) {
      widget.onTap();
    }
    _started = false;
    _locked = false;
    _c.reverse();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 50,
        height: 50,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            _down = true;
            _started = false;
            _locked = false;
            _downY = e.position.dy;
            _downAt = DateTime.now();
            _c.forward();
          },
          onPointerMove: (e) {
            if (_started && !_locked && _downY - e.position.dy > 70) {
              _locked = true;
              HapticFeedback.heavyImpact();
              widget.onLock();
            }
          },
          onPointerUp: (_) => _up(),
          onPointerCancel: (_) => _up(),
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, __) {
              final scale = 1 + _c.value; // до 2x
              return OverflowBox(
                maxWidth: 110,
                maxHeight: 110,
                child: Transform.scale(
                  scale: scale,
                  child: Stack(alignment: Alignment.center, children: [
                    GlassCircleButton(
                        size: 50, color: widget.color, icon: widget.icon),
                    if (_c.value > 0 && !_started)
                      SizedBox(
                          width: 50,
                          height: 50,
                          child: CircularProgressIndicator(
                              value: _c.value,
                              strokeWidth: 2.5,
                              color: Colors.white)),
                  ]),
                ),
              );
            },
          ),
        ),
      );
}
