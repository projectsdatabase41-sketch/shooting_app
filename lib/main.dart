import 'services/diagnostic_mode.dart';
import 'services/fullscreen_mode.dart';
import 'services/app_update_service.dart';
import 'services/economy_mode.dart';
import 'dart:async';
import 'widgets/home_tabs_bar.dart' show TileStyle;
import 'theme/glass.dart';
import 'theme/wallpaper.dart';
import 'theme/backdrop_tint.dart';
import 'gdrive/gdrive_service.dart';
import 'widgets/app_lock_gate.dart';
import 'services/secret_box.dart';
import 'dart:async' show Timer;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'theme/app_transitions.dart';
import 'dart:ui' show PlatformDispatcher, PointerDeviceKind;
import 'logic/friendly_error.dart' show friendlyErrorReporter;
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'widgets/app_backdrop.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'logic/ai_context.dart';
import 'services/ai_memory_service.dart';
import 'services/ai_service.dart';
import 'services/call_service.dart';
import 'services/personal_health_sync.dart';
import 'services/health_sync_service.dart';
import 'services/inbox_service.dart';
import 'services/integration_secret_service.dart';
import 'services/chat_presence.dart';
import 'services/web_search_service.dart';
import 'services/ai_settings.dart';
import 'services/call_session.dart';
import 'services/chat_auth_service.dart';
import 'services/user_call_channel.dart';
import 'services/chat_messages_repository.dart';
import 'services/chat_preferences.dart';
import 'services/chat_sync_service.dart';
import 'services/crash_reporter.dart';
import 'services/firebase_settings.dart';import 'package:shooting_app/features/knowledge/services/knowledge_service.dart';
import 'services/local_db_service.dart';
import 'screens/onboarding_screen.dart';
import 'services/modules_settings.dart';
import 'core/module/spaces.dart';
import 'services/space_settings.dart';
import 'services/share_receiver.dart';
import 'services/user_profile.dart';
import 'services/news_service.dart';
import 'services/push_service.dart';
import 'services/remote_config.dart';
import 'services/supabase_auth_service.dart';
import 'state/ai_chat_view_model.dart';
import 'state/app_data_store.dart';
import 'state/personalization_view_model.dart';
import 'screens/chat_home_screen.dart';
import 'screens/call_screen.dart';
import 'screens/chat_thread_screen.dart';
import 'i18n/i18n.dart';
import 'services/demo_mode.dart';
import 'services/screen_buttons.dart';
import 'voice/voice_control.dart' show VoiceSettings;
import 'widgets/splash_gate.dart';
import 'services/coach_access_service.dart';
import 'tasks/athlete_tasks_screen.dart';
import 'tasks/coach_tasks_screen.dart';
import 'tasks/task_service.dart';
import 'screens/home_shell.dart';
import 'theme/app_theme.dart';

/// Один навигатор на всё приложение — нужен, чтобы открыть конкретный
/// чат по тапу на push-уведомление (см. `push_service.dart`) из места,
/// где нет BuildContext текущего экрана: холодный старт приложения
/// именно с этого тапа приходит раньше, чем отрисуется первый экран.
final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Фон приложения идёт под строку состояния и системную панель (сквозной экран).
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Обработчик фонового push должен быть зарегистрирован ДО первого
  // сообщения, поэтому здесь, до runApp (см. push_service.dart).
  if (FirebaseSettings.isConfigured &&
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)) {
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  }
  // Любой необработанный сбой тихо уходит разработчику в отзывы; пользователю ничего не показываем.
  final prevOnError = FlutterError.onError;
  FlutterError.onError = (d) {
    prevOnError?.call(d);
    DemoMode.sendError('FlutterError', d.exception, d.stack);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    DemoMode.sendError('Uncaught', e, st);
    return true;
  };
  friendlyErrorReporter = (e) => DemoMode.sendError('handled', e, StackTrace.current);
  // Нативные падения (не Dart) — в Crashlytics, см. services/crash_reporter.dart.
  await CrashReporter.init();
  final db = LocalDbService();
  try {
    // На вебе открытие идёт через IndexedDB + wasm-сборку sqlite (см.
    // db_opener_web.dart) — на части версий iOS Safari это иногда зависает
    // без единой ошибки в консоли (сам браузер ни о чём не сообщает,
    // просто не отвечает). Без таймаута пользователь видит вечное
    // "Загрузка…" из index.html и не может понять, ждать ещё или нет.
    await db.open().timeout(const Duration(seconds: 30));
  } catch (e) {
    runApp(_DbOpenFailedApp(error: e));
    return;
  }
  // Секреты (токены, ключи) шифруются ключом из защищённого хранилища системы.
  // Если хранилище недоступно (Linux без libsecret, сбой Keystore) — работаем
  // без секретов, а не падаем на старте (аудит DeepSeek).
  try {
    await SecretBox.init();
  } catch (e, st) {
    DemoMode.sendError('SecretBox.init', e, st);
  }
  // Полноэкранный режим (отзыв 17, п. 6): если владелец его включил,
  // применяем сразу при запуске.
  await FullscreenMode.apply(FullscreenMode.isOn(db));
  BackdropTint.load(db);
  TileStyle.isGlass(db); // «стекло» плиток сообщаем теме до первого кадра
  SecretBox.migrate(db);
  RemoteConfig.loadCached(db);
  // Обновление приложения: кнопка «Обновить» в уведомлении; проверка раз в сутки (в фоне, не мешает запуску).
  updateActionHandler = (url, sha) {
    // Аудит DeepSeek: URL приходит из push — не ставим APK с произвольного
    // хоста. Только https и релизы нашего репозитория на github.com.
    final uri = Uri.tryParse(url);
    final allowed = uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'github.com' &&
        uri.path.contains('/releases/');
    if (!allowed) {
      DemoMode.sendError('update.rejected', StateError('URL: \$url'), StackTrace.current);
      return;
    }
    AppUpdateService.downloadAndInstall(AppUpdateInfo(downloadUrl: url, sha: sha), onProgress: (_) {}).catchError((_) {});
  };
  Future<void> dailyUpdateCheck() => AppUpdateService
      .checkDaily(db, notify: (i) => showUpdateAvailableNotification(url: i.downloadUrl, sha: i.sha))
      .then((_) {}, onError: (_) {});
  Future<void>.delayed(const Duration(seconds: 8), dailyUpdateCheck);
  Timer.periodic(const Duration(hours: 1), (_) => dailyUpdateCheck()); // само проверяет, прошли ли сутки
  // Структура Google Диска подтягивается в фоне при запуске: к открытию модуля всё уже готово.
  Future<void>.delayed(const Duration(seconds: 4), () => GDriveSync.runIfConfigured(db).catchError((_) {}));
  RemoteConfig.refresh(db); // в фоне, без ожидания
  DiagnosticMode.init(db);
  runApp(ShootingApp(db: db, showSplash: true));
}

/// Экран на случай, если базу так и не удалось открыть (см. комментарий
/// выше) — вместо бесконечно висящей заглушки из index.html хотя бы
/// понятно, что пошло не так, и что попробовать.
class _DbOpenFailedApp extends StatelessWidget {
  final Object error;
  static bool _retrying = false;
  const _DbOpenFailedApp({required this.error});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 48),
                  const SizedBox(height: 16),
                  Text(tr('Не удалось открыть базу данных'),
                      textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  Text('$error',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 16),
                  Text(
                    tr('Попробуйте перезагрузить страницу. Если не поможет — очистите данные сайта в настройках браузера.'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _retrying
                        ? null
                        : () {
                            _retrying = true;
                            main();
                          },
                    child: Text(tr('Повторить')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StartupFailedApp extends StatelessWidget {
  final Object error;
  static bool _retrying = false;
  const _StartupFailedApp({required this.error});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.error_outline, size: 48),
                const SizedBox(height: 16),
                Text(tr('Не удалось запустить приложение'), textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text('$error', textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _retrying
                      ? null
                      : () {
                          _retrying = true;
                          main();
                        },
                  child: Text(tr('Повторить')),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class ShootingApp extends StatefulWidget {
  final LocalDbService db;

  /// Показывать ли обязательную анкету при первом открытии (в тестах выключают).
  final bool requireProfile;

  /// Играть заставку при запуске (в тестах выключено).
  final bool showSplash;

  const ShootingApp({super.key, required this.db, this.requireProfile = true, this.showSplash = false});

  @override
  State<ShootingApp> createState() => _ShootingAppState();
}

class _ShootingAppState extends State<ShootingApp> with WidgetsBindingObserver {
  late final AppDataStore _store;
  late final PersonalizationViewModel _personalization;

  /// Разговор с ассистентом — один на всё приложение.
  ///
  /// Пользователь просил, чтобы чат можно было закрыть, посмотреть
  /// что-то на других экранах и вернуться к тому же разговору. Значит,
  /// объект обязан жить дольше экрана — то есть здесь, в корне.
  /// Хранится только в памяти: закрыл приложение — переписка исчезла.
  late final AiChatViewModel _aiChat;

  String? _appliedLocale;

  bool _pushOffSent = false;
  bool _pushInitialized = false;

  void _syncPushWithModule() {
    final on = ModulesSettings.isOn(widget.db, AppModule.messenger);
    if (on) {
      _pushOffSent = false;
      if (!_pushInitialized && mounted) {
        final auth = ChatAuthService(widget.db);
        if (auth.isSignedIn) {
          _pushInitialized = true;
          PushService(auth).init();
          _listenForCalls();
        }
      }
    } else if (!_pushOffSent) {
      _pushOffSent = true;
      PushService(ChatAuthService(widget.db)).unregisterDevice();
      // Входящий звонок — тоже «Общение»: закрываем личный канал сразу,
      // не дожидаясь паузы приложения.
      UserCallChannel.stop();
    }
  }

  Object? _startupError;

  @override
  void initState() {
    super.initState();
    try {
    WidgetsBinding.instance.addObserver(this);
    // Отзыв 30: при фокусе на текстовом поле заранее уходим в edgeToEdge —
    // иначе при выезде клавиатуры на мгновение мелькает белая полоса, пока
    // didChangeMetrics ещё не переключил режим.
    FocusManager.instance.addListener(_onFocusChange);
    DemoMode.load(widget.db);
    VoiceSettings.load(widget.db);
    ScreenButtons.load(widget.db);
    AnimSettings.load(widget.db);
    EconomyMode.load(widget.db);
    // Мессенджер выключен — его push на этом устройстве не нужны.
    _syncPushWithModule();
    ModulesSettings.revision.addListener(_syncPushWithModule);
    // Веб: нажатие на push открывает нужную переписку (воркер → адрес/сообщение → здесь).
    if (kIsWeb) {
      Timer.periodic(const Duration(seconds: 1), (_) => PushService.consumeWebTap());
    }
    _store = AppDataStore(widget.db)..loadAll();
    _personalization = PersonalizationViewModel(widget.db)..loadFromDb();
    // Язык интерфейса: словарь подгружается при старте и при смене языка,
    // после чего всё приложение пересобирается (ключ MaterialApp).
    _appliedLocale = _personalization.localeCode;
    I18n.apply(widget.db, _appliedLocale).then((_) {
      if (mounted) setState(() {});
    });
    _personalization.addListener(() {
      final code = _personalization.localeCode;
      if (code == _appliedLocale) return;
      _appliedLocale = code;
      I18n.apply(widget.db, code).then((_) {
        if (mounted) setState(() {});
      });
    });

    // Холодный старт по тапу на push (уже вошедшего в чат пользователя) —
    // ChatHomeScreen мог ещё ни разу не открыться в этой сессии, значит
    // и getInitialMessage() внутри PushService.init() тоже. Если чат ещё
    // не настроен или пользователь не входил — init() сам ничего не делает.
    ShareReceiver.start(navigatorKey, widget.db);
    pushChatTapHandler = _openChatFromPush;
    // Push заданий открывает само задание (у тренера — группу с ним).
    pushTaskTapHandler = _openTaskFromPush;
    unawaited(_registerTaskPush().catchError((e, st) {
      DemoMode.sendError('taskPush', e, st);
    }));
    incomingCallHandler = _openIncomingCall;
    _listenForCalls();
    incomingCallEndHandler = (callId) {
      final c = CallSession.current;
      if (c != null && c.callId == callId) c.cancelledByCaller();
    };
    final chatAuth = ChatAuthService(widget.db);
    // ИИ через наш воркер: ключи OpenRouter живут в секретах сервера звонков,
    // в приложении их больше нет. Флаг — в config/chat-config.json (`ai.proxy`),
    // чтобы выключить прокси без выпуска новой версии.
    AiService.proxyProvider = () async {
      // Ключи бесплатных моделей подарены приложению и живут в воркере,
      // поэтому ассистент работает и без входа в мессенджер (отзыв 03.12).
      if (RemoteConfig.aiProxyDisabled ||
          !ModulesSettings.isOn(widget.db, AppModule.assistant)) {
        return null;
      }
      // Для вошедших токен всё равно передаём — воркер может ужесточить
      // лимиты позже; сейчас авторизация на /ai не требуется.
      final token =
          chatAuth.isSignedIn ? await chatAuth.ensureFreshToken() ?? '' : '';
      return (url: CallService.url, token: token);
    };
    // Поиск в интернете через наш сервер: ключи Tavily в секретах воркера,
    // поэтому работает без своего ключа Gemini. Свой ключ Gemini, если он
    // введён, остаётся запасным путём.
    WebSearchService.serverProvider = () async {
      if (!ModulesSettings.isOn(widget.db, AppModule.assistant) ||
          !chatAuth.isSignedIn) {
        return null;
      }
      final token = await chatAuth.ensureFreshToken();
      if (token == null) return null;
      return (url: CallService.url, token: token);
    };
    if (chatAuth.isSignedIn &&
        ModulesSettings.isOn(widget.db, AppModule.messenger)) {
      PushService(chatAuth).init();
      _pushInitialized = true;
      // Заранее тянем ICE-серверы (STUN/TURN): к моменту открытия чата
      // список уже в кэше, и P2P стартует без лишнего запроса. Отзыв 18.11:
      // «до минуты до соединения» — часть этого времени уходила на /ice.
      unawaited(CallService(chatAuth).iceServers());
      // Отмечаемся «в сети» с самого запуска приложения, а не только пока
      // открыт мессенджер: собеседник видит, что можно соединиться, и
      // прогревает P2P заранее (отзыв 18.11, 27).
      ChatPresence.tick(chatAuth, force: true);
      Timer.periodic(const Duration(seconds: 45), (_) {
        if (chatAuth.isSignedIn &&
            ModulesSettings.isOn(widget.db, AppModule.messenger)) {
          ChatPresence.tick(chatAuth, force: true);
        }
      });
    }

    // Новости — отдельный модуль: тянем ленту в фоне только если он включён,
    // независимо от мессенджера.
    if (ModulesSettings.isOn(widget.db, AppModule.news)) {
      NewsService.refresh(db: widget.db);
    }
    // Отзыв 21: очередь неотправленных данных здоровья (после сортировки ИИ
    // без сети) — тихо пробуем отправить при запуске приложения.
    unawaited(PersonalHealthSync(widget.db).flushPending());
    // Отзыв 21: и очередь медкарты (health_records_pending).
    unawaited(HealthSyncService(widget.db).flushPending());
    // Решения 18.12: воркер перемещения файлов inbox (Storage → Google Диск
    // или обратно на устройство). Работает по очереди drive_archive_queue.
    // Решения 18.12: если локальных ключей Диска нет — восстановить из
    // зашифрованного резерва в личной базе (новое устройство/сброс).
    unawaited(IntegrationSecretService(widget.db).restoreDriveIfMissing());
    InboxArchiveWorker.start(widget.db);

    final aiSettings = AiSettings(widget.db);
    _aiChat = AiChatViewModel(
      service: AiService(aiSettings),
      knowledge: KnowledgeService(
        aiSettings,
        db: widget.db,
        aiService: AiService(aiSettings),
        personalAuth: SupabaseAuthService(widget.db),
      ),
      memory: AiMemoryService(SupabaseAuthService(widget.db)),
      // Заглушка до первого открытия чата: экран подставит настоящий
      // источник (общий разговор, тренировка или выстрел) сам.
      contextBuilder: () => AiContext(
        scope: AiScope.general,
        allSessions: _store.sessions,
        existingExercises: _store.exercises,
        exerciseNameOf: (s) =>
            _store.exerciseFor(s)?.label ?? tr('без упражнения'),
      ),
    );
    } catch (e, st) {
      _startupError = e;
      DemoMode.sendError('initState', e, st);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onFocusChange);
    _aiChat.dispose();
    super.dispose();
  }

  /// Открывает нужный чат по тапу на уведомление (см.
  /// `push_service.dart`). Общий чат — просто ChatHomeScreen (это и есть
  /// его главный экран); личный — сначала опрашивает сервер, чтобы
  /// первое сообщение от ещё незнакомого контакта успело завести его
  /// локально (см. `ChatSyncService.pollIncoming`), иначе для чужого
  /// открылся бы список контактов вместо самой переписки.
  /// Входящий звонок (push или кнопка «Принять» в уведомлении).
  final Set<String> _seenCalls = {};

  void _openIncomingCall(Map<String, dynamic> data, {required bool accepted}) {
    if (!ModulesSettings.isOn(widget.db, AppModule.messenger)) return;
    // Гейт до создания CallSession/WebRTC: при выключенном «Общении» даже
    // запоздавший push не должен поднимать звонок и просить камеру/микрофон.
    if (!ModulesSettings.isOn(widget.db, AppModule.messenger)) return;
    final nav = navigatorKey.currentState;
    final auth = ChatAuthService(widget.db);
    if (nav == null || !auth.isSignedIn) return;
    // Один и тот же звонок мог прийти и push-ом, и по личному каналу — экран открываем один раз.
    if (!accepted && !_seenCalls.add('${data['call_id']}')) return;
    final busy = CallSession.current;
    if (busy != null) {
      if (busy.callId == data['call_id']) return; // тот же звонок
      if (!_seenCalls.add('${data['call_id']}')) return;
      // Уже разговариваем — второму звонящему «занято».
      CallSession.incoming(auth,
              callId: '${data['call_id']}',
              peerId: '${data['from']}',
              peerName: '',
              video: false)
          .rejectBusy();
      return;
    }
    final from = '${data['from'] ?? ''}';
    final contact = ChatMessagesRepository(widget.db).contactById(from);
    final session = CallSession.incoming(
      auth,
      callId: '${data['call_id']}',
      peerId: from,
      peerName: contact?.nickname ?? '${data['name'] ?? 'Собеседник'}',
      video: data['video'] == '1',
    );
    nav.push(MaterialPageRoute(
      builder: (_) => CallScreen(
        session: session,
        avatarBase64: contact?.avatarBase64,
        autoAccept: accepted,
        repo: ChatMessagesRepository(widget.db),
      ),
    ));
  }

  Future<void> _openTaskFromPush(String taskId) async {
    // Задания — часть пространства «Стрельба»: выключено — push игнорируем.
    if (!SpaceSettings.isOn(widget.db, AppSpace.shooting)) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    if (_store.isCoach && !_store.isAthlete) {
      nav.push(MaterialPageRoute(
          builder: (_) => CoachTasksScreen(openTaskId: taskId)));
    } else {
      final ctx = navigatorKey.currentContext;
      if (ctx != null) await openAthleteTask(ctx, taskId);
    }
  }

  /// Адрес устройства для push заданий: спортсмен — в свою базу, тренер —
  /// в базу каждого своего спортсмена. Заодно ловит холодный старт по тапу.
  Future<void> _registerTaskPush() async {
    final personal = SupabaseAuthService(widget.db);
    final access = CoachAccessService(widget.db);
    final athletes = access.listAthletes();
    // Разрешение на уведомления спрашиваем только тем, кому задания вообще могут прийти.
    if (!personal.isSignedIn && athletes.isEmpty) return;
    final token = await PushService.deviceToken();
    if (token == null) return;
    if (personal.isSignedIn) AthleteTaskService(personal).registerDevice(token);
    for (final a in athletes) {
      CoachTaskService(access).registerDevice(a, token);
    }
  }

  Future<void> _openChatFromPush(PushChatTarget target) async {
    if (!ModulesSettings.isOn(widget.db, AppModule.messenger)) return;
    // Старое уведомление из шторки после выключения модуля не должно создавать
    // ChatSyncService и ходить в chat_* (отзыв DeepSeek).
    if (!ModulesSettings.isOn(widget.db, AppModule.messenger)) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    final auth = ChatAuthService(widget.db);
    if (!auth.isSignedIn) return;
    final repo = ChatMessagesRepository(widget.db);
    if (target.isGlobal) {
      nav.push(MaterialPageRoute(builder: (_) => const ChatHomeScreen()));
      return;
    }
    // Сразу список переписок, поверх — чат: «назад» ведёт к списку, а не
    // на главный экран приложения.
    nav.push(MaterialPageRoute(builder: (_) => const ChatHomeScreen()));
    final sync = ChatSyncService(auth, repo);
    if (repo.contactById(target.contactId!) == null) await sync.pollIncoming();
    final contact = repo.contactById(target.contactId!);
    if (contact == null) return;
    nav.push(MaterialPageRoute(
      builder: (_) => ChatThreadScreen(
          contact: contact,
          auth: auth,
          repo: repo,
          sync: sync,
          prefs: ChatPreferences(widget.db)),
    ));
  }

  /// Сброс базы на диск, когда приложение уходит из фокуса.
  ///
  /// Нужно ради веб-сборки: там база лежит в IndexedDB, запись туда
  /// асинхронная, и между «sqlite записал» и «браузер сохранил» есть
  /// зазор. Закрыл вкладку внутри зазора — последняя серия пропала.
  /// В браузере смена вкладки и закрытие приходят сюда как `hidden` и
  /// `paused`, так что момент ловится вовремя.
  ///
  /// На Windows и Android вызов ничего не делает — там sqlite пишет в
  /// файл сам.
  /// Отзыв 27/29: в полноэкранном режиме при выезде клавиатуры Android
  /// показывает системные полосы — поверх приложения появляется белая полоса
  /// (сначала внизу, при открытии клавиатуры переезжает на место шторки).
  /// Как только меняются системные отступы (клавиатура открылась/закрылась),
  /// ещё раз прячем полосы: immersiveSticky. Возврат в обычный режим —
  /// FullscreenMode.apply(false) из настроек.
  /// Видна ли сейчас клавиатура (последнее известное состояние по метрикам).
  bool _imeVisible = false;

  /// Фокус на текстовом поле (значит клавиатура вот-вот выедет).
  bool _focusEditing = false;

  /// Отзыв 30: фокус на EditableText в полноэкранном режиме — сразу edgeToEdge,
  /// не дожидаясь смены viewInsets (убирает мгновенную белую полосу при
  /// открытии клавиатуры). Возврат в immersiveSticky — по закрытию клавиатуры
  /// в didChangeMetrics.
  void _onFocusChange() {
    if (kIsWeb || !FullscreenMode.active.value) return;
    final f = FocusManager.instance.primaryFocus;
    var editing = false;
    if (f != null) {
      try {
        final c = f.context;
        editing = c != null &&
            (c.widget is EditableText ||
                c.findAncestorWidgetOfExactType<EditableText>() != null);
      } catch (_) {}
    }
    if (editing == _focusEditing) return;
    _focusEditing = editing;
    if (editing) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    // Отзыв 30 (Синий): в полноэкранном режиме при открытой клавиатуре
    // immersiveSticky конфликтует с IME — нативная поверхность даёт белую
    // полосу. Пока клавиатура видна, работаем в edgeToEdge (полосы
    // прозрачные, контент под ними), после закрытия — снова immersiveSticky.
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    final ime = (view?.viewInsets.bottom ?? 0) > 0;
    if (ime == _imeVisible) return;
    _imeVisible = ime;
    if (!FullscreenMode.active.value || kIsWeb) return;
    if (ime) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    } else {
      unawaited(FullscreenMode.reapply());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _listenForCalls();
      // Отзыв 21: вернулись в приложение (например, появилась сеть) —
      // пробуем разобрать очередь отправки.
      unawaited(PersonalHealthSync(widget.db).flushPending());
    // Отзыв 21: и очередь медкарты (health_records_pending).
    unawaited(HealthSyncService(widget.db).flushPending());
    // Решения 18.12: воркер перемещения файлов inbox (Storage → Google Диск
    // или обратно на устройство). Работает по очереди drive_archive_queue.
    // Решения 18.12: если локальных ключей Диска нет — восстановить из
    // зашифрованного резерва в личной базе (новое устройство/сброс).
    unawaited(IntegrationSecretService(widget.db).restoreDriveIfMissing());
    InboxArchiveWorker.start(widget.db);
      return;
    }
    if (state == AppLifecycleState.paused) {
      UserCallChannel.stop(); // в фоне звонок придёт push-ом
      _seenCalls.clear();
    }
    widget.db.flush();
  }

  /// Личный канал входящих звонков (без push): работает, пока приложение открыто.
  void _listenForCalls() {
    final auth = ChatAuthService(widget.db);
    if (!auth.isSignedIn || !ModulesSettings.isOn(widget.db, AppModule.messenger)) return;
    UserCallChannel.start(auth, (p) {
      _openIncomingCall({
        'call_id': '${p['callId']}',
        'from': '${p['from']}',
        'name': '${p['name'] ?? ''}',
        'video': p['video'] == true ? '1' : '0',
      }, accepted: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_startupError != null) {
      return _StartupFailedApp(error: _startupError!);
    }
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AppDataStore>.value(value: _store),
        ChangeNotifierProvider<PersonalizationViewModel>.value(
            value: _personalization),
        ChangeNotifierProvider<AiChatViewModel>.value(value: _aiChat),
      ],
      // Selector, а не Consumer: PersonalizationViewModel уведомляет
      // слушателей на КАЖДОЕ изменение цвета мишени (в том числе пока
      // пользователь тянет ползунок в пипетке), а пересобирать всё
      // приложение ради этого не нужно — здесь важны только смена
      // светлой/тёмной темы и цвета ПРИЛОЖЕНИЯ (фон/кнопки, отдельные от
      // цветов мишени — см. `AppTheme`), которые пользователь тоже может
      // поменять.
      child: Selector<PersonalizationViewModel,
          (ThemeMode, (Color?, Color?, Color?), (Color?, Color?, Color?), int, int)>(
        selector: (_, vm) => (
          vm.themeMode,
          (
            vm.effectiveBackground(Brightness.light),
            vm.effectiveButton(Brightness.light),
            vm.effectiveButtonText(Brightness.light)
          ),
          (
            vm.effectiveBackground(Brightness.dark),
            vm.effectiveButton(Brightness.dark),
            vm.effectiveButtonText(Brightness.dark)
          ),
          // общий оттенок и «стекло» тоже перестраивают тему (поверхности, кнопки, окна)
          BackdropTint.revision.value,
          GlassTheme.revision.value,
        ),
        builder: (context, data, _) {
          final (
            themeMode,
            (lightBg, lightButton, lightText),
            (darkBg, darkButton, darkText),
            _,
            _
          ) = data;
          return MaterialApp(
            key: ValueKey(I18n.code),
            navigatorKey: navigatorKey,
            // Листание мышью и на ПК (по умолчанию Flutter на вебе тянет только пальцем): страницы финала, таблицы.
            scrollBehavior: const _AllDevicesScrollBehavior(),
            navigatorObservers: [
              DemoRouteObserver.instance,
              DiagnosticObserver.instance,
            ],
            title: 'Nexus',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(
                background: lightBg,
                buttonColor: lightButton,
                buttonTextColor: lightText),
            darkTheme: AppTheme.dark(
                background: darkBg,
                buttonColor: darkButton,
                buttonTextColor: darkText),
            themeMode: themeMode,
            // Размер текста: системный (настройка телефона) × выбор
            // пользователя; потолок 1.8 — выше вёрстка уже не держится.
            builder: (context, child) => RepaintBoundary(
              key: DiagnosticMode.boundaryKey,
              child: Selector<PersonalizationViewModel, double>(
              selector: (_, vm) => vm.fontScale,
              builder: (ctx, user, _) {
                final mqRaw = MediaQuery.of(ctx);
                // Отзыв 19: в полноэкранном режиме поля должны занимать всю
                // высоту — убираем верхний/нижний системный отступ, не
                // дожидаясь, пока Android сам обнулит MediaQuery.padding.
                return ValueListenableBuilder<bool>(
                  valueListenable: FullscreenMode.active,
                  builder: (ctx, fullscreen, __) {
                    // Отзыв 30 (Синий): не обнуляем padding/viewPadding глобально —
                    // это ломало Scaffold/Dialog и давало красную кромку. В
                    // immersiveSticky система и так отдаёт нулевые отступы.
                    final mq = mqRaw;
                    final system = mq.textScaler.scale(100) / 100;
                    return MediaQuery(
                      data: mq.copyWith(
                          textScaler: TextScaler.linear(
                              (system * user).clamp(0.8, 1.8).toDouble())),
                  // Режим «Демо»: кнопка отзыва на каждой странице.
                  child: AnnotatedRegion<SystemUiOverlayStyle>(
                    value: (Theme.of(ctx).brightness == Brightness.dark
                            ? SystemUiOverlayStyle.light
                            : SystemUiOverlayStyle.dark)
                        .copyWith(
                            statusBarColor: Colors.transparent,
                            // Отзыв 21: без системной полупрозрачной подложки
                            // под статус-баром и навигацией (на светлой теме
                            // Android дорисовывал сверху белую полосу).
                            systemStatusBarContrastEnforced: false,
                            systemNavigationBarColor: Colors.transparent,
                            systemNavigationBarContrastEnforced: false),
                    child: AppLockGate(
                        db: widget.db,
                        child: DemoFeedbackOverlay(
                        navigatorKey: navigatorKey,
                        // Ноутбук / широкий браузер: содержимое по центру и не шире 1100 px —
                        // колонки и списки не растягиваются на весь экран.
                        child: LayoutBuilder(
                          builder: (ctx, box) => box.maxWidth <= 1100
                              ? (child ?? const SizedBox.shrink())
                              // Фон — на всё окно, плитки и экраны — в колонке по центру.
                              : ColoredBox(
                                  color: Theme.of(ctx).scaffoldBackgroundColor,
                                  child: Stack(fit: StackFit.expand, children: [
                                    // Боковые поля продолжают фон верхнего экрана (у «Чемпионов» свой, золотой).
                                    // В режиме «Эконом» обои не рисуются совсем.
                                    ValueListenableBuilder<int>(
                                      valueListenable: EconomyMode.revision,
                                      builder: (_, __, ___) => EconomyMode.on
                                          ? const SizedBox.shrink()
                                          : ValueListenableBuilder<String>(
                                              valueListenable: AppBackdrop.active,
                                              builder: (_, kind, __) => Wallpaper(kind: kind),
                                            ),
                                    ),
                                    Center(
                                      child: DecoratedBox(
                                        // Колонка — как панель: тонкая рамка и тень по краям, чтобы экраны без обоев
                                        // (чёрный фон) не «слипались» с боковыми полями.
                                        decoration: BoxDecoration(
                                          border: Border.symmetric(vertical: BorderSide(color: Colors.white.withValues(alpha: 0.10))),
                                          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 36)],
                                        ),
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(maxWidth: 1100),
                                          child: child ?? const SizedBox.shrink(),
                                        ),
                                      ),
                                    ),
                                  ]),
                                ),
                        ))),
                      ),
                    );
                  },
                );
              },
            )),
            // null — системный язык устройства (по умолчанию). Сам текст
            // экранов при этом не переводится — см. комментарий у
            // `PersonalizationViewModel.locale`.
            locale: _personalization.locale,
            // Личные цвета мишени — отдельная персонализация (часть A), НЕ
            // связана с этой темой (раздел 9 ТЗ): стрелок подбирает цвета
            // мишени под свою видимость, а не под оформление приложения.
            //
            // Стартуем СРАЗУ со списка тренировок, а не с экрана
            // подключения. Облако не обязательно: приложение полностью
            // работает локально, и требовать вход при каждом запуске ради
            // необязательной возможности — значит запирать дверь, за
            // которой ничего нет. Подключение к базе живёт в настройках.
            home: SplashGate(
              // В вебе заставка играет прямо в index.html и прячет загрузку страницы.
              enabled: widget.showSplash && SplashGate.isOn(widget.db),
              child: _ProfileGate(db: widget.db, require: widget.requireProfile),
            ),
          );
        },
      ),
    );
  }
}

/// При первом открытии — обязательная анкета, после неё один раз
/// предложение синхронизации с облаком; дальше — главный экран.
class _ProfileGate extends StatefulWidget {
  final LocalDbService db;
  final bool require;
  const _ProfileGate({required this.db, required this.require});

  @override
  State<_ProfileGate> createState() => _ProfileGateState();
}

class _ProfileGateState extends State<_ProfileGate> {
  late bool _needs = widget.require && UserProfile.needsOnboarding(widget.db);

  @override
  Widget build(BuildContext context) {
    if (!_needs) return const HomeShell();
    return OnboardingScreen(
      db: widget.db,
      onDone: () {
        setState(() => _needs = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || UserProfile.syncOffered(widget.db)) return;
          UserProfile.markSyncOffered(widget.db);
          showSyncOffer(context);
        });
      },
    );
  }
}

/// Мышь и стилус листают так же, как палец: свайп между страницами и горизонтальные таблицы на ПК.
class _AllDevicesScrollBehavior extends MaterialScrollBehavior {
  const _AllDevicesScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {...super.dragDevices, PointerDeviceKind.mouse, PointerDeviceKind.stylus, PointerDeviceKind.trackpad};
}
