import '../../../../core/module/module_gate.dart';
import '../../../../services/modules_settings.dart';
import '../../../../widgets/glass_route.dart';
import '../../../../widgets/app_loader.dart';
import '../../../../screens/avatar_crop_screen.dart';
import '../../../../logic/friendly_error.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../../logic/adaptive_poller.dart';
import '../../../../services/coach_link.dart';
import '../../../../screens/final_room_screens.dart' show offerFinalInvites;
import '../../../../models/chat_contact.dart';
import '../../../../models/chat_message.dart';
import '../../../../services/chat_auth_service.dart';
import '../../../../services/chat_messages_repository.dart';
import '../../../../services/chat_preferences.dart';
import '../../../../services/chat_settings.dart';
import '../../../../services/chat_sync_service.dart';
import '../services/chat_personal_inbox.dart';
import '../../../../services/live_chat_session.dart';
import '../../../../services/coach_access_service.dart';
import '../../../../services/local_db_service.dart';
import '../../../../gdrive/chat_drive_backup.dart';
import '../../../../logic/copy_text.dart';
import '../../../../services/chat_backup_service.dart';
import '../../../../services/chat_vault.dart';
import '../../../../services/push_service.dart';
import '../../../../services/remote_config.dart';
import '../../../../services/supabase_auth_service.dart';
import '../../../../state/app_data_store.dart';
import '../../../../state/personalization_view_model.dart';
import '../../../../widgets/chat_avatar.dart';
import '../../../../widgets/empty_state.dart';
import '../../../../widgets/glass_pill.dart';
import '../../../../widgets/emoji_warmup.dart';
import '../../../../services/chat_presence.dart';
import '../../../../services/message_sound.dart';
import 'chat_blocklist_screen.dart';
import 'chat_group_screen.dart';
import 'chat_people_screen.dart';
import 'chat_settings_screen.dart';
import 'chat_thread_screen.dart';
import '../../../../i18n/i18n.dart';
import '../../../../services/secure_screen.dart';

/// Мессенджер — отдельная учётная запись от личной базы тренировок (см.
/// `ChatAuthService`). Главный экран — список собеседников; переписка с
/// одним контактом открывается отдельным экраном (`ChatThreadScreen`).
class ChatHomeScreen extends StatefulWidget {
  /// Мессенджер открыт вкладкой (а не отдельным экраном) — как с неё уйти
  /// на ту вкладку, что была до него. `null` — просто закрыть свой экран.
  final VoidCallback? onClose;
  const ChatHomeScreen({super.key, this.onClose});

  static VoidCallback? _closeActive;

  /// Экран мессенджера сейчас открыт (его собственный опрос уже идёт).
  static bool get isOpen => _closeActive != null;

  /// Кнопка «свернуть мессенджер» (в списке чатов и в переписке): закрыть
  /// все его экраны и вернуться туда, откуда его открыли.
  static void close(BuildContext context) {
    final close = _closeActive;
    if (close != null) {
      close();
    } else {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  @override
  State<ChatHomeScreen> createState() => _ChatHomeScreenState();
}

class _ChatHomeScreenState extends State<ChatHomeScreen> {
  late final LocalDbService _db;
  late final ChatAuthService _auth;
  late final SupabaseAuthService _mainAuth;
  late final ChatPersonalInbox _inbox;
  late final ChatMessagesRepository _repo;
  late final ChatSyncService _sync;
  late final CoachLink _coachLink =
      CoachLink(db: _db, auth: _auth, repo: _repo, sync: _sync);

  void _coachSteps() {
    _coachLink.processIncoming(context.read<AppDataStore>()).then((n) {
      if (n > 0 && mounted) _reload();
    }).catchError((_) {});
  }

  late final ChatPreferences _prefs;
  PollLoop? _pollLoop;
  List<ChatContact> _contacts = [];

  /// Идёт попытка тихого входа в чат тем же email, что и основной вход
  /// (см. `_ensureChatSession`) — пока она не завершилась, форму
  /// регистрации/входа не показываем, чтобы не мигать ей на долю
  /// секунды перед автоматическим входом.
  bool _autoProvisioning = false;
  @override
  void initState() {
    super.initState();
    SecureScreen.enable();
    _db = context.read<AppDataStore>().db;
    _auth = ChatAuthService(_db);
    _mainAuth = SupabaseAuthService(_db);
    _inbox = ChatPersonalInbox(chat: _auth, personal: _mainAuth);
    ChatAuthService.onFriendRemoved = (peerId) async {
      try {
        await _inbox.revokeGrant(peerId);
      } catch (_) {}
    };
    _repo = ChatMessagesRepository(_db);
    _sync = ChatSyncService(_auth, _repo);
    _prefs = ChatPreferences(_db);
    _reload();
    ChatBackupService.runIfDue(_db);
    ChatVault.syncIfOn(_db);
    ChatDriveBackup.runIfDue(_db);
    ChatAuthService.otherDeviceActive.addListener(_deviceBanner);
    if (_auth.isSignedIn) {
      // Прогрев: пока пользователь смотрит список, соединение с собеседником
      // уже поднимается — открытие чата не ждёт ICE (27–31). Сначала берём
      // того, кто сейчас в сети: с офлайн-собеседником соединение всё равно
      // не поднимется, а ресурс потратится.
      final online =
          _contacts.where((c) => !c.isGroup && ChatPresence.online(c.id));
      final target = online.isNotEmpty ? online.first : null;
      for (final c in _contacts) {
        if (c.isGroup) continue;
        if (target == null || c.id == target.id) {
          LiveSessions.warmPrivate(_auth, _repo, c.id);
          break;
        }
      }
      _auth.isActiveDevice().catchError((_) =>
          true); // прогрев: первый опрос в переписке без лишнего круга по сети
      _startPolling();
      // При открытии мессенджера сразу проверяем входящие, а не ждём первого
      // такта опроса: пришедшее раньше должно быть в списке с самого начала.
      _sync.pollIncoming().then((added) {
        if (added > 0 && mounted) {
          _reload();
          _coachSteps();
        }
      }).catchError((_) {});
      PushService(_auth).init();
      _syncFriends();
      // Приглашения в финал: предлагаем принять при открытии мессенджера.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) offerFinalInvites(context, context.read<AppDataStore>());
      });
    } else if (_mainAuth.isSignedIn && !_auth.manuallySignedOut) {
      _autoProvisioning = true;
      _ensureChatSession();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    ChatHomeScreen._closeActive = () {
      if (!mounted) return;
      final nav = Navigator.of(context);
      nav.popUntil((r) => r == route || r.isFirst);
      if (widget.onClose != null) {
        widget.onClose!();
      } else if (route != null && !route.isFirst) {
        nav.pop();
      }
    };
  }

  /// Аккаунт открыт на другом устройстве: входящие здесь не забираем (иначе
  /// сообщения «съедаются» то одним, то другим устройством).
  ScaffoldMessengerState? _bannerMessenger;

  void _deviceBanner() {
    if (!mounted) return;
    final m = _bannerMessenger = ScaffoldMessenger.of(context);
    if (!ChatAuthService.otherDeviceActive.value) {
      m.clearMaterialBanners();
      return;
    }
    m.showMaterialBanner(MaterialBanner(
      content: Text(tr(
          'Аккаунт открыт на другом устройстве. Здесь новые сообщения не принимаются, чтобы они не терялись.')),
      actions: [
        TextButton(
          onPressed: () async {
            await _auth.claimDevice();
            _sync.pollIncoming().then((_) {
              if (mounted) _reload();
            });
          },
          child: Text(tr('Использовать здесь')),
        ),
      ],
    ));
  }

  @override
  void dispose() {
    SecureScreen.disable();
    ChatAuthService.otherDeviceActive.removeListener(_deviceBanner);
    try {
      _bannerMessenger?.clearMaterialBanners();
    } catch (_) {}
    ChatHomeScreen._closeActive = null;
    _pollLoop?.stop();
    // Мессенджер закрыт (ушли на главную) — прямые соединения рвём.
    LiveSessions.closeAll();
    super.dispose();
  }

  void _reload() {
    // Экран мог уже закрыться (например, профиль редактировали из списка и
    // вышли) — setState на уничтоженном State роняет приложение.
    if (!mounted) return;
    setState(() => _contacts = _repo.listContacts());
  }

  /// Заявки/друзья живут на сервере (см. `ChatAuthService.listFriends`) —
  /// после переустановки или на новом телефоне их ещё нет только в
  /// локальном `chat_contacts`, здесь пробел восполняется при входе.
  Future<void> _syncFriends() async {
    // Сначала список друзей (быстрый запрос) — он нужен на экране; группы грузятся параллельно,
    // а долгие сверки (тренеры/спортсмены, переезд сервера) идут уже после показа списка.
    final groups = _sync.syncGroups();
    await _loadFriendList();
    await groups;
    if (mounted) _reload();
    await _linkCoachesAndAthletes();
    await _remapStaleContacts();
    if (mounted) _reload();
  }

  Future<void> _loadFriendList() async {
    try {
      await _auth.myBlocks();
      final people = await _auth.friendOverview();
      if (_mainAuth.hasBase && _mainAuth.isSignedIn) {
        unawaited(_inbox.ensureFriendGrants().catchError((_) => 0));
      }
      for (final f in people.where((f) => f.state == 'friend')) {
        if (_repo.contactById(f.userId) != null) continue;
        _repo.addContact(ChatContact(
          id: f.userId,
          nickname: f.nickname,
          chatCode: '',
          avatarBase64: f.avatarBase64,
          about: f.about,
          addedAt: DateTime.now(),
        ));
      }
      _incoming = people.where((f) => f.state == 'incoming').length;
      ChatAuthService.pendingFriends.value = _incoming;
    } catch (_) {
      // сеть — обновим при следующем открытии
    }
    if (mounted) _reload();
  }

  /// Входящие заявки в друзья — счётчик в меню.
  int _incoming = 0;

  /// После переезда сервера мессенджера у всех новые id — контакт, которого
  /// нет на сервере, ищем по точному нику и, если он один, переносим туда
  /// переписку. Не нашёлся (ещё не заходил) — попробуем в следующий раз.
  Future<void> _remapStaleContacts() async {
    final stale = _repo.listContacts().where((c) => !c.isGroup).toList();
    if (stale.isEmpty) return;
    try {
      final known = await _auth.resolveProfiles([for (final c in stale) c.id]);
      for (final c in stale.where((c) => !known.containsKey(c.id))) {
        final found = (await _auth.searchProfiles(c.nickname))
            .where((p) => p.nickname.toLowerCase() == c.nickname.toLowerCase())
            .toList();
        if (found.length == 1 && found.single.userId != c.id)
          _repo.moveContact(c.id, found.single.userId);
      }
    } catch (_) {
      // сеть — попробуем при следующей синхронизации
    }
    if (mounted) _reload();
  }

  /// Связь через токены доступа (sql/coach-chat-link.sql): спортсмен
  /// публикует свой чат-аккаунт в личной базе; тренер по каждому
  /// подключённому спортсмену сообщает свой и получает его — оба сразу в
  /// контактах друг у друга, без поиска и кодов.
  Future<void> _linkCoachesAndAthletes() async {
    if (_mainAuth.isSignedIn)
      await _mainAuth.saveChatIdentity(_auth.userId, _auth.nickname);
    final access = CoachAccessService(_db);
    for (final a in access.listAthletes()) {
      final link = await access.linkChat(a,
          chatUserId: _auth.userId, nickname: _auth.nickname);
      if (link == null || _repo.contactById(link.chatUserId) != null) continue;
      _repo.addContact(ChatContact(
        id: link.chatUserId,
        nickname: link.nickname.isNotEmpty ? link.nickname : a.name,
        chatCode: '',
        addedAt: DateTime.now(),
      ));
    }
    if (mounted) _reload();
  }

  /// Заводит/открывает чат-аккаунт тем же email, что и основной вход —
  /// без видимой формы регистрации (решение пользователя: трение
  /// отдельной регистрации — главная причина малого числа пользователей
  /// чата). Настоящий пароль основного входа приложению недоступен и
  /// никогда не сохраняется (см. `SupabaseAuthService`) — для чата
  /// генерируется отдельный секрет, который хранится не локально, а в
  /// облаке САМОГО пользователя (`project_settings.chat_password` его
  /// личного проекта), чтобы это работало на любом его устройстве, а не
  /// только на первом.
  Future<void> _ensureChatSession() async {
    final email = _mainAuth.email;
    if (email.isEmpty) {
      setState(() => _autoProvisioning = false);
      return;
    }
    try {
      final stored = await _mainAuth.fetchChatPassword();
      if (stored != null) {
        try {
          await _auth.signIn(email: email, password: stored);
        } on AuthException {
          // Аккаунта с этой почтой нет — сервер мессенджера переехал:
          // заводим его заново с тем же сохранённым паролем. Не вышло —
          // обычная форма входа.
          try {
            await _auth.signUp(
                nickname: email.split('@').first,
                email: email,
                password: stored);
          } on AuthException {
            // остаётся форма
          }
        }
      } else {
        final generated = _generatePassword();
        try {
          final ok = await _auth.signUp(
              nickname: email.split('@').first,
              email: email,
              password: generated);
          if (ok) await _mainAuth.saveChatPassword(generated);
        } on AuthException {
          // Скорее всего "уже зарегистрирован" — чат-аккаунт с этой
          // почтой уже существует с другим, неизвестным нам паролем
          // (заведён вручную ещё до этой возможности). Остаётся только
          // попросить войти самостоятельно один последний раз — успешный
          // ручной вход сам сохранит пароль на будущее, см.
          // _ChatAuthScreenState._maybeSaveChatPasswordForMainAccount.
        }
      }
    } finally {
      if (mounted) {
        setState(() => _autoProvisioning = false);
        if (_auth.isSignedIn) {
          _startPolling();
          PushService(_auth).init();
          _syncFriends();
        }
      }
    }
  }

  static String _generatePassword() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(24, (_) => rnd.nextInt(256));
    return base64UrlEncode(bytes);
  }

  int _pollTicks = 0;

  Future<void> _refreshFriendCount() async {
    try {
      final n = (await _auth.fetchFriendRequests()).length;
      ChatAuthService.pendingFriends.value = n;
      if (mounted && n != _incoming) setState(() => _incoming = n);
    } catch (_) {}
  }

  void _startPolling() {
    _pollLoop?.stop();
    // Адаптивный опрос вместо фиксированных 20 секунд (решение
    // пользователя, подготовка к 1000+ пользователей): часто, пока идёт
    // переписка, редко в покое, ещё реже — если сервер отвечает тяжело.
    // Личный опрос и так дешёвый (в транзитной таблице только МОИ строки).
    _pollLoop = PollLoop(
      poller: AdaptivePoller(
          min: const Duration(seconds: 5),
          max: const Duration(seconds: 30),
          scale: () => RemoteConfig.pollScale),
      tick: () async {
        ChatPresence.tick(_auth);
        // Заявки в друзья — раз в ~6 опросов, не на каждом.
        if (_pollTicks++ % 6 == 0) _refreshFriendCount();
        final added = await _sync.pollIncoming();
        // _reload(), а не голый setState — новое входящее от ещё не
        // добавленного отправителя заводит контакт автоматически (см.
        // ChatSyncService.pollIncoming), и он должен сразу появиться в
        // списке слева, а не только после ручного обновления экрана.
        if (added > 0 && mounted) {
          // Лёгкий «щелчок» — мессенджер уже открыт (список чатов), значит
          // пользователь «в сети»; системный пуш в этот момент обычно и не
          // приходит (экран уже открыт), так что это единственный сигнал.
          if (_sync.lastNewMessages > 0) MessageSound.play();
          _reload();
          _coachSteps();
        }
        return added > 0;
      },
    )..start();
  }

  @override
  @override
  Widget build(BuildContext context) {
    // Мессенджер — отдельный модуль: при выключении экраны чата и звонков
    // показывают заглушку, данные переписки остаются на месте.
    return ModuleGuard(module: AppModule.messenger, child: _content(context));
  }

  Widget _content(BuildContext context) {
    if (!ChatSettings.isConfigured) {
      return Scaffold(
        body: EmptyState(
          icon: Icons.forum_outlined,
          text: tr(
              'Публичный чат скоро появится — сервер для него ещё не подключён'),
        ),
      );
    }
    if (!_auth.isSignedIn) {
      if (_autoProvisioning) {
        return const Scaffold(body: const AppLoader());
      }
      return _ChatAuthScreen(
        auth: _auth,
        db: _db,
        onSignedIn: () {
          _reload();
          _startPolling();
          PushService(_auth).init();
          _syncFriends();
          setState(() {});
        },
      );
    }

    return _ChatContactsView(
      auth: _auth,
      repo: _repo,
      sync: _sync,
      prefs: _prefs,
      db: _db,
      contacts: _contacts,
      incomingRequests: _incoming,
      onFriendsChanged: _syncFriends,
      onContactsChanged: _reload,
      onOpenThread: (contact) async {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ChatThreadScreen(
              contact: contact,
              auth: _auth,
              repo: _repo,
              sync: _sync,
              prefs: _prefs),
        ));
        _reload();
      },
    );
  }
}

/// Главный экран мессенджера — список тех, с кем переписываешься (как в
/// обычных мессенджерах): аватар, ник, строка «о себе», последнее сообщение
/// и время, счётчик непрочитанных. Общий чат убран (решение пользователя,
/// позже — сообщества).
class _ChatContactsView extends StatefulWidget {
  final ChatAuthService auth;
  final ChatMessagesRepository repo;
  final ChatSyncService sync;
  final ChatPreferences prefs;
  final LocalDbService db;
  final List<ChatContact> contacts;
  final VoidCallback onContactsChanged;
  final void Function(ChatContact) onOpenThread;
  final int incomingRequests;
  final Future<void> Function() onFriendsChanged;

  const _ChatContactsView({
    required this.incomingRequests,
    required this.onFriendsChanged,
    required this.auth,
    required this.repo,
    required this.sync,
    required this.prefs,
    required this.db,
    required this.contacts,
    required this.onContactsChanged,
    required this.onOpenThread,
  });

  @override
  State<_ChatContactsView> createState() => _ChatContactsViewState();
}

class _ChatContactsViewState extends State<_ChatContactsView> {
  /// Поиск по списку чатов (ревью Синего, часть 1).
  String _query = '';

  ChatAuthService get auth => widget.auth;
  ChatMessagesRepository get repo => widget.repo;
  ChatSyncService get sync => widget.sync;
  ChatPreferences get prefs => widget.prefs;
  LocalDbService get db => widget.db;
  List<ChatContact> get contacts => widget.contacts;
  VoidCallback get onContactsChanged => widget.onContactsChanged;
  void Function(ChatContact) get onOpenThread => widget.onOpenThread;
  int get incomingRequests => widget.incomingRequests;
  Future<void> Function() get onFriendsChanged => widget.onFriendsChanged;

  /// Ник и «о себе» сохраняются сами при закрытии шторки (решение
  /// пользователя — кнопки «Сохранить» нет). Отправляются всегда, без
  /// сравнения с сохранённым на телефоне: тот мог разойтись с сервером.
  Future<void> _editProfile(BuildContext context) async {
    final nickname = TextEditingController(text: auth.nickname);
    final about = TextEditingController(text: auth.about);
    await showGlassSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) =>
          _ProfileSheet(auth: auth, nickname: nickname, about: about),
    );
    final nick = nickname.text.trim();
    final aboutText = about.text;
    nickname.dispose();
    about.dispose();
    if (auth.isSignedIn && nick.isNotEmpty) {
      try {
        await auth.updateNickname(nick);
        await auth.updateAbout(aboutText);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(tr('Профиль не сохранён: {p}',
                  {'p': '$e'.replaceFirst('AuthException: ', '')}))));
        }
      }
    }
    onContactsChanged();
  }

  void _openContacts(BuildContext context) => Navigator.of(context)
      .push(MaterialPageRoute(
        builder: (_) => ChatContactsScreen(
            auth: auth,
            repo: repo,
            sync: sync,
            prefs: prefs,
            onOpenThread: onOpenThread),
      ))
      .then((_) => onFriendsChanged());

  void _openDirectory(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatDirectoryScreen(
            auth: auth, repo: repo, onOpenThread: onOpenThread),
      ));

  Future<void> _newGroup(BuildContext context) async {
    final group =
        await Navigator.of(context).push<ChatContact>(MaterialPageRoute(
      builder: (_) => ChatGroupEditScreen(auth: auth, repo: repo, sync: sync),
    ));
    onContactsChanged();
    if (group != null) onOpenThread(group);
  }

  static String _time(DateTime t) {
    final now = DateTime.now();
    if (t.year == now.year && t.month == now.month && t.day == now.day)
      return DateFormat.Hm().format(t);
    if (t.year == now.year) return DateFormat('dd.MM').format(t);
    return DateFormat('dd.MM.yy').format(t);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Отзыв 33: группы (список чатов и «Новая группа») — в режиме разработчика.
    // В тестах/вне оболочки провайдера может не быть — считаем devMode выключенным.
    final devMode =
        Provider.of<PersonalizationViewModel?>(context, listen: true)
                ?.devMode ??
            false;
    // Диалоги с историей — по времени последнего сообщения, без истории —
    // в конце по алфавиту (порядок из repo.listContacts).
    final last = {for (final c in contacts) c.id: repo.lastForContact(c.id)};
    // Здесь — только переписки (и группы); все контакты — в «Контактах».
    // Главный экран: те, с кем есть переписка, группы и все друзья; без чёрного списка.
    final sorted = contacts
        .where((c) => devMode || !c.isGroup)
        .where((c) =>
            c.isGroup ||
            last[c.id] != null ||
            ChatAuthService.friendIds.contains(c.id))
        .where((c) => !ChatAuthService.blockedIds.contains(c.id))
        .toList()
      ..sort((a, b) {
        final ta = last[a.id]?.createdAt, tb = last[b.id]?.createdAt;
        if (ta == null && tb == null) return 0;
        if (ta == null) return 1;
        if (tb == null) return -1;
        return tb.compareTo(ta);
      });
    // Поиск по видимому списку (ревью Синего).
    final visible = _query.isEmpty
        ? sorted
        : sorted
            .where((c) => c.nickname.toLowerCase().contains(_query))
            .toList();
    void openSettings() => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ChatSettingsScreen(
            auth: auth,
            repo: repo,
            sync: sync,
            prefs: prefs,
            db: db,
            onChanged: onContactsChanged,
          ),
        ));
    return Scaffold(
      extendBodyBehindAppBar: true,
      // Отзыв 21: в шапке остаётся одна кнопка «назад» — отдельная левая
      // стеклянная (её рисует GlassHeader). Стрелку внутри капсулы заголовка
      // убрали: выходило две кнопки «назад» рядом.
      appBar: GlassHeader(
        title: Text(tr('Мессенджер'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
        // Меню (шторка с профилем, контактами, настройками) — справа, после широкой шапки.
        actions: [
          Builder(
            builder: (ctx) => Stack(
              clipBehavior: Clip.none,
              children: [
                GlassCircleButton(
                  icon: const Icon(Icons.menu),
                  tooltip: tr('Меню'),
                  onTap: () => Scaffold.of(ctx).openEndDrawer(),
                ),
                // Красный кружок: есть заявки в друзья — они в меню → «Друзья».
                if (incomingRequests > 0)
                  const Positioned(
                    top: 2,
                    right: 2,
                    child: SizedBox(
                      width: 12,
                      height: 12,
                      child: DecoratedBox(
                          decoration: BoxDecoration(
                              color: Colors.red, shape: BoxShape.circle)),
                    ),
                  ),
              ],
            ),
          )
        ],
      ),
      // Шторка справа (кнопка меню в шапке справа): профиль, контакты, настройки.
      endDrawer: Drawer(
        child: SafeArea(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              InkWell(
                onTap: () {
                  Navigator.of(context).pop();
                  _editProfile(context);
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ChatAvatar(
                          base64: auth.avatarBase64,
                          nickname: auth.nickname,
                          radius: 32),
                      const SizedBox(height: 12),
                      Text(auth.nickname,
                          style: theme.textTheme.titleMedium,
                          overflow: TextOverflow.ellipsis),
                      if (auth.about.isNotEmpty)
                        Text(auth.about,
                            style: theme.textTheme.bodySmall,
                            overflow: TextOverflow.ellipsis),
                      Text(tr('Код: {chatCode}', {'chatCode': auth.chatCode}),
                          style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.people_outline),
                title: Text(tr('Друзья')),
                trailing: incomingRequests > 0
                    ? Badge(label: Text('$incomingRequests'))
                    : Text('${ChatAuthService.friendIds.length}'),
                onTap: () {
                  Navigator.of(context).pop();
                  _openContacts(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.travel_explore_outlined),
                title: Text(tr('Все участники')),
                subtitle: Text(tr('Поиск по имени и коду')),
                onTap: () {
                  Navigator.of(context).pop();
                  _openDirectory(context);
                },
              ),
              if (devMode)
                ListTile(
                  leading: const Icon(Icons.group_add_outlined),
                  title: Text(tr('Новая группа')),
                  onTap: () {
                    Navigator.of(context).pop();
                    _newGroup(context);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.block),
                title: Text(tr('Чёрный список')),
                onTap: () async {
                  Navigator.of(context).pop();
                  await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => ChatBlocklistScreen(auth: auth)));
                  await onFriendsChanged();
                },
              ),
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: Text(tr('Настройки')),
                onTap: () {
                  Navigator.of(context).pop();
                  openSettings();
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.logout),
                title: Text(tr('Выйти из чата')),
                onTap: () async {
                  Navigator.of(context).pop();
                  await PushService.signOutChat(auth);
                  onContactsChanged();
                },
              ),
            ],
          ),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: Column(
              children: [
                const EmojiWarmup(),
                // Строка поиска прямо в списке (ревью Синего).
                Padding(
                  padding: EdgeInsets.fromLTRB(
                      14,
                      MediaQuery.paddingOf(context).top +
                          GlassHeader.height +
                          4,
                      14,
                      6),
                  child: TextField(
                    onChanged: (v) =>
                        setState(() => _query = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      hintText: tr('Поиск по чатам'),
                      prefixIcon: const Icon(Icons.search),
                      isDense: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none),
                      filled: true,
                    ),
                  ),
                ),
                Expanded(
                  child: sorted.isEmpty
                      ? EmptyState(
                          icon: Icons.forum_outlined,
                          text: tr(
                              'Переписок пока нет — откройте шторку слева: «Контакты» или «Все участники»'),
                        )
                      : ValueListenableBuilder(
                          valueListenable: ChatPresence.seen,
                          builder: (context, _, __) => ListView.builder(
                            // Отзыв 19: строка поиска уже ниже шапки — верхний отступ
                            // под статус-бар давал невидимый пробел перед чатами.
                            padding: const EdgeInsets.only(top: 2),
                            itemCount: visible.length,
                            itemBuilder: (context, i) {
                              final c = visible[i];
                              final m = last[c.id];
                              final unread = repo.unreadCount(c.id);
                              // «О себе» — только на странице собеседника (решение пользователя),
                              // тут пусто, пока нет ни одного сообщения.
                              var sub =
                                  m != null ? ChatSyncService.previewOf(m) : '';
                              // В группе — кто написал последним.
                              if (c.isGroup && m != null) {
                                final who = m.direction ==
                                        ChatMessageDirection.outgoing
                                    ? tr('Вы')
                                    : (c.member(m.senderId ?? '')?.nickname ??
                                        '');
                                if (who.isNotEmpty) sub = '$who: $sub';
                              }
                              // Ревью Синего (часть 1, п. 3): карточка с отступом.
                              return Card(
                                margin: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 4),
                                child: ListTile(
                                  // Ниже стандартной строки на ~15% (решение пользователя).
                                  visualDensity:
                                      const VisualDensity(vertical: -1),
                                  minVerticalPadding: 2,
                                  leading: ChatAvatar(
                                    base64: c.avatarBase64,
                                    nickname: c.nickname,
                                    background: c.isGroup
                                        ? chatGroupColor(c.color)
                                        : null,
                                    online:
                                        !c.isGroup && ChatPresence.online(c.id),
                                    // Жёлтое кольцо: писал недавно, но не
                                    // в сети (ревью Синего).
                                    recently: !c.isGroup &&
                                        !ChatPresence.online(c.id) &&
                                        (m != null &&
                                            DateTime.now()
                                                    .difference(m.createdAt) <
                                                const Duration(hours: 24)),
                                  ),
                                  title: Row(
                                    children: [
                                      if (c.isGroup) ...[
                                        Icon(Icons.groups_outlined,
                                            size: 16, color: theme.hintColor),
                                        const SizedBox(width: 4),
                                      ],
                                      Expanded(
                                          child: Text(c.nickname,
                                              overflow: TextOverflow.ellipsis)),
                                    ],
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (sub.isNotEmpty)
                                        Text(sub,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis),
                                    ],
                                  ),
                                  trailing: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      if (m != null)
                                        Text(_time(m.createdAt),
                                            style: theme.textTheme.bodySmall),
                                      if (unread > 0)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 4),
                                          child: CircleAvatar(
                                              radius: 11,
                                              child: Text('$unread',
                                                  style: const TextStyle(
                                                      fontSize: 11))),
                                        ),
                                    ],
                                  ),
                                  onTap: () => onOpenThread(c),
                                ),
                              );
                            },
                          ),
                        ),
                ),
              ],
            ),
          ),
          Positioned.fill(
            child: EdgeShade(
                top: MediaQuery.paddingOf(context).top +
                    GlassHeader.height +
                    16),
          ),
        ],
      ),
    );
  }
}

/// Вход/регистрация в чате — отдельная учётная запись от личной базы.
class _ChatAuthScreen extends StatefulWidget {
  final ChatAuthService auth;
  final LocalDbService db;
  final VoidCallback onSignedIn;
  const _ChatAuthScreen(
      {required this.auth, required this.db, required this.onSignedIn});

  @override
  State<_ChatAuthScreen> createState() => _ChatAuthScreenState();
}

class _ChatAuthScreenState extends State<_ChatAuthScreen> {
  bool _register = true;
  bool _busy = false;
  String? _error;
  final _nickname = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _avatarBase64;

  @override
  void dispose() {
    _nickname.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final b64 = await pickAvatarWithCrop(context);
    if (b64 == null) return;
    setState(() => _avatarBase64 = b64);
  }

  Future<void> _forgotPassword() async {
    final emailCtrl = TextEditingController(text: _email.text);
    final email = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Восстановление пароля')),
        content: TextField(
          controller: emailCtrl,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: tr('Почта')),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(emailCtrl.text.trim()),
              child: Text(tr('Отправить'))),
        ],
      ),
    );
    if (email == null || email.isEmpty || !mounted) return;
    try {
      await widget.auth.requestPasswordReset(email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr(
                'Если такая почта зарегистрирована — письмо со ссылкой уже отправлено'))),
      );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  /// После успешного ручного входа/регистрации — если почта совпадает
  /// с основным входом и там ещё не сохранён пароль чата, сохраняет
  /// его сейчас. "Догоняет" тихий вход (`ChatHomeScreen.
  /// _ensureChatSession`) для аккаунтов, заведённых вручную ещё до
  /// этой возможности или после её сбоя (например, "уже
  /// зарегистрирован" при первой попытке) — следующий раз войдёт уже
  /// без формы.
  Future<void> _maybeSaveChatPasswordForMainAccount(String password) async {
    final mainAuth = SupabaseAuthService(widget.db);
    if (!mainAuth.isSignedIn) return;
    if (mainAuth.email.trim().toLowerCase() != _email.text.trim().toLowerCase())
      return;
    final existing = await mainAuth.fetchChatPassword();
    if (existing != null) return;
    await mainAuth.saveChatPassword(password);
  }

  Future<String?> _askSignupCode() {
    final ctl = TextEditingController();
    return showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Код из письма')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr(
              'Мы отправили письмо на {e}. Если в нём есть код — введите его. Если только ссылка — пропустите и перейдите по ссылке.',
              {'e': _email.text.trim()})),
          const SizedBox(height: 12),
          TextField(
            controller: ctl,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('Код')),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Пропустить'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: Text(tr('Подтвердить'))),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_register) {
        final ok = await widget.auth.signUp(
          nickname: _nickname.text,
          email: _email.text,
          password: _password.text,
          avatarBase64: _avatarBase64,
        );
        if (!ok) {
          // Почта требует подтверждения: предлагаем ввести код из письма; нет кода
          // (письмо со ссылкой) — как раньше: перейти по ссылке и войти.
          final code = await _askSignupCode();
          if (code == null || code.isEmpty) {
            setState(() => _error = tr(
                'Аккаунт создан. Если почта требует подтверждения — перейдите по ссылке из письма, затем войдите через "Вход" (код контакта появится автоматически).'));
            return;
          }
          await widget.auth.verifySignupCode(
              email: _email.text,
              code: code,
              nickname: _nickname.text,
              avatarBase64: _avatarBase64);
        }
      } else {
        await widget.auth.signIn(email: _email.text, password: _password.text);
      }
      await _maybeSaveChatPasswordForMainAccount(_password.text);
      widget.onSignedIn();
    } on AuthException catch (e) {
      // Регистрация могла пройти на сервере, а ответ не дошёл (медленная сеть): повтор даёт
      // «уже зарегистрирован». Тогда просто входим с теми же почтой и паролем.
      if (_register && e.message.toLowerCase().contains('already registered')) {
        try {
          await widget.auth
              .signIn(email: _email.text, password: _password.text);
          await _maybeSaveChatPasswordForMainAccount(_password.text);
          widget.onSignedIn();
          return;
        } on AuthException {
          setState(() => _error = tr(
              'Такая почта уже зарегистрирована. Если это вы — нажмите «Вход» и введите пароль; если пароль забыт — «Забыли пароль».'));
          return;
        } catch (_) {}
      }
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Мессенджер'),
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
      ),
      body: ListView(
        padding:
            EdgeInsets.fromLTRB(16, topInset + GlassHeader.height + 8, 16, 16),
        children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text(tr('Регистрация'))),
              ButtonSegment(value: false, label: Text(tr('Вход'))),
            ],
            selected: {_register},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _register = v.first),
          ),
          const SizedBox(height: 16),
          if (_register) ...[
            Center(
              child: GestureDetector(
                onTap: _pickAvatar,
                child: Stack(
                  children: [
                    ChatAvatar(
                        base64: _avatarBase64,
                        nickname: _nickname.text,
                        radius: 40),
                    const Positioned(
                      right: 0,
                      bottom: 0,
                      child: CircleAvatar(
                          radius: 12, child: Icon(Icons.edit, size: 14)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
                controller: _nickname,
                decoration: InputDecoration(labelText: tr('Никнейм'))),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _email,
            decoration: InputDecoration(labelText: tr('Почта')),
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            decoration: InputDecoration(labelText: tr('Пароль')),
            obscureText: true,
          ),
          if (!_register) ...[
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                  onPressed: _forgotPassword,
                  child: Text(tr('Забыли пароль?'))),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Text(_register ? tr('Зарегистрироваться') : tr('Войти')),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
    );
  }
}

/// Настройки профиля — открывается из левой панели (решение
/// пользователя, "настройки профиля" в том же месте, что контакты).
class _ProfileSheet extends StatefulWidget {
  final ChatAuthService auth;
  final TextEditingController nickname;
  final TextEditingController about;
  const _ProfileSheet(
      {required this.auth, required this.nickname, required this.about});

  @override
  State<_ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends State<_ProfileSheet> {
  bool _busy = false;
  TextEditingController get _nickname => widget.nickname;
  TextEditingController get _about => widget.about;

  /// Результат последнего сохранения — показывается прямо в шторке:
  /// снэкбар уходил ПОД неё, и ошибку не было видно («не сохраняется»).
  String? _status;
  bool _failed = false;

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await action();
      _failed = false;
      _status = done;
    } catch (e) {
      _failed = true;
      _status = '$e'.replaceFirst('AuthException: ', '');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeAvatar() async {
    final b64 = await pickAvatarWithCrop(context);
    if (b64 == null) return;
    await _run(() => widget.auth.updateAvatar(b64), tr('Фото обновлено'));
  }

  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    // Отступ под клавиатуру + прокрутка — иначе поле «О себе» уходит под неё.
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            20, 20, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: _busy ? null : _changeAvatar,
              child: ChatAvatar(
                  base64: auth.avatarBase64,
                  nickname: auth.nickname,
                  radius: 40),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _nickname,
              decoration: InputDecoration(labelText: tr('Никнейм')),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _about,
              maxLength: 120,
              decoration: InputDecoration(
                labelText: tr('О себе'),
                hintText: tr('Клуб, город, дисциплина — чтобы вас узнавали'),
              ),
            ),
            Text(tr('Сохранится само, когда закроете шторку'),
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: Theme.of(context).hintColor)),
            if (_status != null) ...[
              const SizedBox(height: 8),
              Text(
                _status!,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: _failed
                        ? Theme.of(context).colorScheme.error
                        : const Color(0xFF3DDC84)),
              ),
            ],
            const SizedBox(height: 16),
            Text(tr(
                'Ваш код контакта — дайте его собеседнику, чтобы он вас добавил')),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final ok = await copyText(auth.chatCode);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                      content: Text(ok
                          ? tr('Код скопирован')
                          : tr(
                              'Не удалось скопировать — выделите текст вручную'))),
                );
              },
              icon: const Icon(Icons.copy),
              label: Text(auth.chatCode.isEmpty ? '—' : auth.chatCode),
            ),
            const SizedBox(height: 16),
            TextButton.icon(
              onPressed: () {
                PushService.signOutChat(widget.auth);
                Navigator.of(context).pop();
              },
              icon: const Icon(Icons.logout),
              label: Text(tr('Выйти из чата')),
            ),
          ],
        ),
      ),
    );
  }
}
