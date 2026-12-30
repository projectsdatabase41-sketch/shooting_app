import 'dart:convert';
import '../features/communication/chat/services/chat_e2ee.dart';
import '../features/communication/chat/services/chat_auth_service.dart';
import 'local_db_service.dart';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform, debugPrint, ValueNotifier;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import 'call_service.dart';
import 'chat_auth_service.dart';
import '../logic/notification_avatar.dart';
import 'chat_settings.dart';
import 'db_opener.dart';
import 'firebase_settings.dart';
import 'web_push_token.dart';
import '../i18n/i18n.dart';

/// Куда открыть чат по тапу на уведомление — общий чат или переписка с
/// конкретным контактом (см. `PushService._handleTap`, обработчик
/// навигации в `main.dart`).
class PushChatTarget {
  final bool isGlobal;
  final String? contactId;
  const PushChatTarget.global()
      : isGlobal = true,
        contactId = null;
  const PushChatTarget.personal(String this.contactId) : isGlobal = false;
}

/// Единственный обработчик на всё приложение — куда бы ни пришёл тап
/// (уведомление FCM или локальное "Позвать"), логика "какой экран
/// открыть" одна и та же, и владеет ей корневой виджет (`main.dart`),
/// у которого есть доступ к `Navigator`.
void Function(PushChatTarget target)? pushChatTapHandler;

/// Звонящий отменил вызов до ответа — погасить экран входящего.
void Function(String callId)? incomingCallEndHandler;

/// Убрать уведомление входящего звонка (приняли/отклонили на экране).
Future<void> cancelIncomingCallNotification() async {
  if (!PushService._isAndroid) return;
  try {
    await _localNotifications.cancel(PushService._incomingCallNotificationId);
  } catch (_) {}
}

/// Входящий звонок: открыть экран звонка ([accepted] — уже нажали «Принять»
/// в уведомлении). Задаёт корень приложения (`main.dart`).
void Function(Map<String, dynamic> data, {required bool accepted})?
    incomingCallHandler;

/// Контакт, чей вызов тренер принял кнопкой «Иду» на уведомлении: после
/// открытия переписки и подгрузки сообщений вызов подтверждается сам
/// (`call_ack`), не требуя второго нажатия внутри чата.
String? pendingCallAckContactId;

bool _tapHandlingRegistered = false;
bool _foregroundRegistered = false;

/// Тап по push задания — открыть это задание (задаёт корень приложения).
void Function(String taskId)? pushTaskTapHandler;

/// Кнопка «Обновить» в уведомлении о новой версии (или тап по нему): (адрес APK, код версии).
void Function(String url, String sha)? updateActionHandler;

/// Push-уведомления чата через Firebase (FCM) — ДОБАВКА к Supabase, не
/// замена: сообщения/контакты/вход остаются там же, Firebase здесь
/// только доставляет сигнал "новое сообщение" в закрытое приложение
/// (реальную отправку делает Edge Function на стороне Supabase, см.
/// supabase/functions/send-chat-push/index.ts).
///
/// Обычные сообщения показывает сама ОС по `notification`-полю FCM
/// (канал/звук по умолчанию). "Позвать" (msg_type='call',
/// ChatSyncService.sendCall) — особый случай: приходит ДАННЫМИ без
/// `notification`-поля и показывается вручную через
/// `flutter_local_notifications` в отдельном канале с рингтоном
/// устройства и усиленной вибрацией — обычный канал звучит слишком
/// буднично для "меня зовут прямо сейчас".
///
/// Пока не пришли реальные значения (`FirebaseSettings.isConfigured`)
/// или платформа не поддерживается — `init()` ничего не делает, вызывать
/// его безопасно всегда.
class PushService {
  final ChatAuthService auth;
  const PushService(this.auth);

  static const String callChannelId = 'coach_call';
  static const String updateChannelId = 'updates';
  static const int _updateNotificationId = 4242;
  static const String messageChannelId = 'chat_messages';
  static const int _incomingCallNotificationId = 9002;

  /// ponytail: один слот на "текущий вызов" — если позвонят двое подряд,
  /// второе уведомление заменит первое, а не встанет в очередь. Для
  /// сценария "позвать тренера" этого достаточно; отдельный id на
  /// звонящего добавить несложно, если понадобится.
  static const int _callNotificationId = 9001;

  /// Android, iOS и веб. Windows desktop у пакета вообще нет реализации
  /// (тот же пробел, что у `camera`/`image_picker`).
  ///
  /// Веб включает push и на iPhone (Safari 16.4+) — но ТОЛЬКО когда сайт
  /// добавлен на домашний экран как приложение, обычная вкладка такого
  /// разрешения не получает (см. `web/firebase-messaging-sw.js`).
  ///
  /// iOS-таргет в проекте есть (`ios/`), но собрать и проверить его
  /// можно только на Mac с Xcode — здесь этого сделать нельзя. Когда
  /// дойдёт до реальной сборки, там же в Xcode нужно включить Push
  /// Notifications и Background Modes → Remote notifications
  /// capability, иначе `requestPermission`/`getToken` не сработают.
  static bool get _supportedPlatform =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  /// Токен на вебе — через собственный мост (web/push-bridge.js), см. там причину.
  static Future<String?> _webToken() => webPushToken({
        'apiKey': FirebaseSettings.webApiKey,
        'appId': FirebaseSettings.webAppId,
        'messagingSenderId': FirebaseSettings.messagingSenderId,
        'projectId': FirebaseSettings.projectId,
        'authDomain': FirebaseSettings.webAuthDomain,
      }, FirebaseSettings.webVapidKey);

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> init() async {
    if (!FirebaseSettings.isConfigured ||
        !_supportedPlatform ||
        !auth.isSignedIn) return;
    try {
      // init() вызывается из нескольких мест (корень приложения — ради
      // холодного старта по тапу на уведомление, и ChatHomeScreen — после
      // входа в чат), Firebase инициализируется только один раз.
      if (kIsWeb) {
        // Веб: токен берёт мост на JS (web/push-bridge.js) — Dart-обёртка
        // Firebase на iPhone падает при инициализации (Null check).
        if (await webRequestPermission() != 'granted') return;
        final t = await _webToken();
        if (t != null) await _saveToken(t);
        return;
      }
      if (Firebase.apps.isEmpty)
        await Firebase.initializeApp(options: _options);
      // Канал с рингтоном/вибрацией — только Android (см. showCallNotification).
      if (_isAndroid) await _initLocalNotifications();
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();
      final token = await messaging.getToken();
      if (token != null) await _saveToken(token);
      messaging.onTokenRefresh.listen(_saveToken);
      await _registerListeners(messaging);
    } catch (_) {
      // Push — необязательное усиление доставки (опрос раз в 10-20с и
      // так работает) — сбой здесь не должен ронять чат.
    }
  }

  /// Включение push по нажатию кнопки — жест пользователя обязателен
  /// (iOS Safari молча отклоняет запрос разрешения при автозапуске), и
  /// человек видит причину, а не тишину. Возвращает готовый текст статуса.
  Future<String> enableNow() async {
    if (!FirebaseSettings.isConfigured || !_supportedPlatform) {
      return tr('На этой платформе push не поддерживается');
    }
    if (!auth.isSignedIn) return tr('Сначала войдите в мессенджер');
    String step = 'старт';
    if (kIsWeb) {
      final env = webPushEnv();
      if (env == 'ios-not-installed') {
        return tr(
            'iPhone: push работает только у приложения с домашнего экрана. В Safari нажмите «Поделиться» → «На экран Домой», откройте Nexus с иконки и нажмите эту кнопку снова. Нужен iOS 16.4 или новее.');
      }
      if (env == 'unsupported') {
        return tr(
            'Этот браузер не поддерживает push. На iPhone нужен iOS 16.4+ и Safari; в других браузерах — обновите их.');
      }
    }
    try {
      if (kIsWeb) {
        // Первым делом, без await до этого: iOS требует запрос в жесте нажатия.
        step = 'запрос разрешения';
        final perm = await webRequestPermission();
        if (perm != 'granted') {
          return tr(
              'Разрешение на уведомления не выдано ({p}) — включите его: Настройки iPhone → Уведомления → Nexus', {'p': perm});
        }
      }
      if (kIsWeb) {
        step = 'получение адреса устройства';
        final t = await _webToken();
        if (t == null) return tr('Не удалось получить адрес устройства для push');
        step = 'сохранение на сервере';
        await _saveToken(t);
        return tr('Уведомления включены');
      }
      step = 'инициализация Firebase';
      if (Firebase.apps.isEmpty)
        await Firebase.initializeApp(options: _options);
      if (_isAndroid) await _initLocalNotifications();
      final messaging = FirebaseMessaging.instance;
      step = 'разрешение';
      final settings = await messaging.requestPermission();
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        return tr(
            'Разрешение на уведомления не выдано — включите его в настройках браузера или телефона');
      }
      step = 'получение адреса устройства';
      final token = await messaging.getToken();
      if (token == null)
        return tr('Не удалось получить адрес устройства для push');
      step = 'сохранение на сервере';
      await _saveToken(token);
      await _registerListeners(messaging);
      return tr('Уведомления включены');
    } catch (e) {
      // Кнопка диагностическая: показываем шаг и исходный текст ошибки.
      final raw = e.toString();
      return tr('Ошибка на шаге «{s}»: {e}', {
        's': step,
        'e': raw.length > 220 ? '${raw.substring(0, 220)}…' : raw
      });
    }
  }

  /// Адрес устройства для push ЗАДАНИЙ — без входа в мессенджер (задания
  /// идут своим каналом). null — push недоступен на этой платформе/сборке.
  static Future<String?> deviceToken() async {
    if (!FirebaseSettings.isConfigured || !_supportedPlatform) return null;
    try {
      if (kIsWeb) {
        return await webRequestPermission() == 'granted' ? await _webToken() : null;
      }
      if (Firebase.apps.isEmpty)
        await Firebase.initializeApp(options: _options);
      if (_isAndroid) await _initLocalNotifications();
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();
      await _registerListeners(messaging);
      return await messaging.getToken();
    } catch (_) {
      return null;
    }
  }

  /// Подписки на входящие и тапы — один раз на приложение (их зовут и чат, и задания).
  static Future<void> _registerListeners(FirebaseMessaging messaging) async {
    if (!_foregroundRegistered) {
      _foregroundRegistered = true;
      FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
    }
    await _initTapHandling(messaging);
  }

  static const transferChannelId = 'p2p_transfer';
  static const _transferNotificationId = 4242;
  static bool _transferRunning = false;
  static DateTime _lastTransferUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  /// Службе переднего плана Android нужно уведомление: пока идёт передача
  /// файла напрямую, приложение не выгружается из памяти, а процесс не
  /// «замораживается» при сворачивании. [active] = false — остановить.
  static Future<void> setTransferActive(bool active, {String? text, double progress = 0}) async {
    if (!_isAndroid) return;
    try {
      final android = _localNotifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) return;
      if (!active) {
        if (_transferRunning) {
          _transferRunning = false;
          await android.stopForegroundService();
        }
        return;
      }
      final now = DateTime.now();
      if (_transferRunning && now.difference(_lastTransferUpdate) < const Duration(seconds: 1)) return;
      _lastTransferUpdate = now;
      final details = AndroidNotificationDetails(
        transferChannelId,
        tr('Передача файлов'),
        channelDescription: tr('Идёт передача файла напрямую между устройствами'),
        importance: Importance.low,
        priority: Priority.low,
        ongoing: true,
        onlyAlertOnce: true,
        showProgress: true,
        maxProgress: 100,
        progress: (progress * 100).round().clamp(0, 100),
      );
      if (!_transferRunning) {
        await _initLocalNotifications();
        await android.createNotificationChannel(AndroidNotificationChannel(
          transferChannelId,
          tr('Передача файлов'),
          description: tr('Идёт передача файла напрямую между устройствами'),
          importance: Importance.low,
        ));
        _transferRunning = true;
        await android.startForegroundService(
          _transferNotificationId,
          tr('Передача файла'),
          text ?? '',
          notificationDetails: details,
          foregroundServiceTypes: {AndroidServiceForegroundType.foregroundServiceTypeDataSync},
        );
      } else {
        await _localNotifications.show(_transferNotificationId, tr('Передача файла'), text ?? '', NotificationDetails(android: details));
      }
    } catch (e) {
      debugPrint('Служба передачи недоступна: $e');
    }
  }

  /// Переписка с [contactId] открыта и прочитана — убрать висящее
  /// уведомление об этом собеседнике из шторки (иначе после «прочитал в
  /// приложении» оно остаётся).
  static Future<void> clearForContact(String contactId) async {
    if (!_isAndroid) return;
    try {
      await _initLocalNotifications();
      await _localNotifications.cancel(contactId.hashCode & 0x3fffffff);
    } catch (_) {}
  }

  /// Пришёл push, пока приложение открыто: открытая переписка тут же забирает
  /// сообщение из базы, не дожидаясь очередного такта опроса.
  static final ValueNotifier<int> incomingPing = ValueNotifier<int>(0);

  static void _handleForegroundMessage(RemoteMessage message) {
    if (message.data['contact_id'] != null) incomingPing.value++;
    if (message.data['type'] == 'task' && _isAndroid)
      showTaskNotification(message.data);
    if (message.data['type'] == 'coach_call' && _isAndroid)
      showCoachCallNotification(message.data);
    // На вебе/iOS усиленного канала нет (см. showCallNotification) —
    // пока приложение открыто, новое "Позвать" и так почти сразу
    // покажет опрос (10-20с), отдельно тут его не дублируем.
    if (_isAndroid && message.data['type'] == 'call')
      showCallNotification(message.data);
    // Приложение открыто — сразу экран входящего звонка, плюс рингтон
    // уведомлением (иначе звонок был бы беззвучным).
    if (message.data['type'] == 'call_in') {
      if (_isAndroid) showIncomingCallNotification(message.data);
      incomingCallHandler?.call(message.data, accepted: false);
    }
    if (message.data['type'] == 'msg_delete' && _isAndroid) {
      _localNotifications
          .cancel('${message.data['contact_id']}'.hashCode & 0x3fffffff);
    }
    if (message.data['type'] == 'call_end') {
      cancelIncomingCallNotification();
      incomingCallEndHandler?.call('${message.data['call_id']}');
    }
  }

  /// Тап на уведомление должен открыть ИМЕННО тот чат, откуда сообщение,
  /// а не просто запустить приложение на главный экран. `init()` зовут и
  /// из корня приложения, и из ChatHomeScreen — подписка нужна только
  /// один раз, дальше `pushChatTapHandler` вызывается напрямую.
  static Future<void> _initTapHandling(FirebaseMessaging messaging) async {
    if (_tapHandlingRegistered) return;
    _tapHandlingRegistered = true;
    final initial = await messaging.getInitialMessage();
    if (initial != null) _handleTap(initial);
    // Приложение запущено тапом по НАШЕМУ уведомлению (сообщение с фото
    // или «Позвать») — открыть нужный чат.
    if (_isAndroid) {
      final launch =
          await _localNotifications.getNotificationAppLaunchDetails();
      final resp = launch?.notificationResponse;
      if (launch?.didNotificationLaunchApp == true && resp != null)
        _onNotificationAction(resp);
    }
    FirebaseMessaging.onMessageOpenedApp.listen(_handleTap);
  }

  /// Веб: нажатие на уведомление (см. web/firebase-messaging-sw.js) — открыть нужный экран.
  static void consumeWebTap() {
    final raw = webConsumePushTap();
    if (raw == null) return;
    try {
      final data = (jsonDecode(raw) as Map).cast<String, dynamic>();
      _dispatchTap(data);
    } catch (_) {}
  }

  static void _handleTap(RemoteMessage message) => _dispatchTap(message.data);

  static void _dispatchTap(Map<String, dynamic> data) {
    final type = data['type'];
    if (type == 'task') {
      final id = '${data['task_id'] ?? ''}';
      if (id.isNotEmpty) pushTaskTapHandler?.call(id);
      return;
    }
    if (type == 'global' || type == 'friend') {
      // Заявка в друзья: открываем мессенджер — красный кружок у меню ведёт к «Друзьям».
      pushChatTapHandler?.call(const PushChatTarget.global());
    } else {
      final contactId = data['contact_id'];
      if (contactId is String && contactId.isNotEmpty) {
        pushChatTapHandler?.call(PushChatTarget.personal(contactId));
      }
    }
  }

  static FirebaseOptions get _options {
    final isIOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    if (kIsWeb) {
      return const FirebaseOptions(
        apiKey: FirebaseSettings.webApiKey,
        appId: FirebaseSettings.webAppId,
        messagingSenderId: FirebaseSettings.messagingSenderId,
        projectId: FirebaseSettings.projectId,
        authDomain: FirebaseSettings.webAuthDomain,
      );
    }
    return FirebaseOptions(
      apiKey:
          isIOS ? FirebaseSettings.iosApiKey : FirebaseSettings.androidApiKey,
      appId: isIOS ? FirebaseSettings.iosAppId : FirebaseSettings.androidAppId,
      messagingSenderId: FirebaseSettings.messagingSenderId,
      projectId: FirebaseSettings.projectId,
      iosBundleId: isIOS ? 'ru.bsshooting.shootingApp' : null,
    );
  }

  /// Мессенджер выключен в модулях: этот телефон/браузер больше не получает его push
  /// (токен убирается с сервера). Включили снова — токен регистрируется при открытии
  /// мессенджера. Окно разрешения не показывается.
  Future<void> unregisterDevice() async {
    if (!FirebaseSettings.isConfigured || !_supportedPlatform || !auth.isSignedIn) return;
    try {
      String? token;
      if (kIsWeb) {
        if (webPushPermission() != 'granted') return;
        token = await _webToken();
      } else {
        if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: _options);
        token = await FirebaseMessaging.instance.getToken();
      }
      if (token == null) return;
      final fresh = await auth.ensureFreshToken();
      if (fresh == null) return;
      final client = http.Client();
      try {
        await client.delete(
          Uri.parse('${ChatSettings.url}/rest/v1/chat_push_tokens?token=eq.${Uri.encodeQueryComponent(token)}&user_id=eq.${auth.userId}'),
          headers: {'apikey': ChatSettings.anonKey, 'Authorization': 'Bearer $fresh'},
        ).timeout(const Duration(seconds: 20));
      } finally {
        client.close();
      }
    } catch (_) {}
  }

  /// «Выйти из чата»: сначала убираем push-токен этого устройства у ЭТОГО аккаунта
  /// (пока сессия жива), иначе после входа под другим аккаунтом пуши старого
  /// продолжают приходить. Не ждём дольше 6 с — выход важнее.
  static Future<void> signOutChat(ChatAuthService auth) async {
    try {
      await PushService(auth).unregisterDevice().timeout(const Duration(seconds: 6));
    } catch (_) {}
    auth.manualSignOut();
  }

  Future<void> _saveToken(String token) async {
    final freshToken = await auth.ensureFreshToken();
    if (freshToken == null) return;
    // Тот же токен — серверу звонков (Cloudflare), чтобы дозвониться до
    // закрытого приложения. С повторами: раньше одна неудачная попытка
    // оставляла устройство без адреса, и в отчётах появлялось «устройств
    // с push: 0» (20.11).
    _registerCloudWithRetry(token);
    // В Supabase — тоже с повторами: единичный сбой сети/429 не должен
    // означать «push не будет до следующего запуска».
    for (var attempt = 0; attempt < 3; attempt++) {
      final client = http.Client();
      try {
        await client
            .post(
              Uri.parse('${ChatSettings.url}/rest/v1/chat_push_tokens'),
              headers: {
                'apikey': ChatSettings.anonKey,
                'Authorization': 'Bearer $freshToken',
                'Content-Type': 'application/json',
                // Тот же токен устройства при повторной регистрации не
                // создаёт вторую строку.
                'Prefer': 'return=minimal,resolution=merge-duplicates',
              },
              body: jsonEncode({'user_id': auth.userId, 'token': token}),
            )
            .timeout(const Duration(seconds: 20));
        return;
      } catch (_) {
        if (attempt == 2) return; // не смогли — попробуем при следующем запуске
        await Future<void>.delayed(Duration(seconds: 2 + attempt * 3));
      } finally {
        client.close();
      }
    }
  }

  /// Регистрация адреса на сервере звонков: три попытки с паузой.
  Future<void> _registerCloudWithRetry(String token) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await CallService(auth).registerDevice(token);
        return;
      } catch (_) {
        if (attempt == 2) return;
        await Future<void>.delayed(Duration(seconds: 2 + attempt * 3));
      }
    }
  }
}

final FlutterLocalNotificationsPlugin _localNotifications =
    FlutterLocalNotificationsPlugin();

/// Готовит плагин и заводит канал "Позвать" — рингтон устройства
/// (обычно длиннее и громче стандартного уведомления, ровно то, что
/// нужно для ощущения "звонка") плюс усиленная вибрация. Канал
/// создаётся один раз: повторный вызов с тем же id ничего не меняет —
/// Android игнорирует настройки канала при пере-создании, поэтому
/// звук/вибрацию нельзя поменять без удаления канала пользователем
/// вручную (нормальное поведение системы, не баг).
Future<void> _initLocalNotifications() async {
  await _localNotifications.initialize(
    const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher')),
    onDidReceiveNotificationResponse: _onNotificationAction,
  );
  await _localNotifications
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(AndroidNotificationChannel(
        PushService.messageChannelId,
        tr('Сообщения'),
        description: tr('Новые сообщения в личных чатах'),
        importance: Importance.high,
      ));
  final channel = AndroidNotificationChannel(
    PushService.callChannelId,
    tr('Позвать'),
    description: tr(
        'Вызов от собеседника в чате — длиннее и громче обычного уведомления'),
    importance: Importance.max,
    playSound: true,
    sound:
        const UriAndroidNotificationSound('content://settings/system/ringtone'),
    enableVibration: true,
    vibrationPattern: _callVibrationPattern,
  );
  await _localNotifications
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(channel);
}

/// Три ощутимых импульса вместо одного короткого — заметнее обычного
/// уведомления, но не бесконечно (решение пользователя: без зацикливания
/// "как настоящий звонок", просто громче и дольше).
final Int64List _callVibrationPattern =
    Int64List.fromList([0, 800, 400, 800, 400, 800]);

/// Уведомление «Доступно обновление» с кнопкой «Обновить».
Future<void> showUpdateAvailableNotification({required String url, required String sha}) async {
  try {
    await _initLocalNotifications();
    await _localNotifications.show(
      PushService._updateNotificationId,
      tr('Доступно обновление Nexus'),
      tr('Нажмите «Обновить» — установка начнётся сразу'),
      NotificationDetails(
        android: AndroidNotificationDetails(
          PushService.updateChannelId,
          tr('Обновления'),
          channelDescription: tr('Новые версии приложения'),
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
          actions: [AndroidNotificationAction('update', tr('Обновить'), showsUserInterface: true)],
        ),
      ),
      payload: 'update:$sha:$url',
    );
  } catch (_) {}
}

void _onNotificationAction(NotificationResponse response) {
  final upd = response.payload ?? '';
  if (upd.startsWith('update:')) {
    // payload: update:<sha>:<url>; кнопка «Обновить» и тап по самому уведомлению делают одно и то же.
    final rest = upd.substring(7);
    final i = rest.indexOf(':');
    if (i > 0) {
      _localNotifications.cancel(PushService._updateNotificationId);
      updateActionHandler?.call(rest.substring(i + 1), rest.substring(0, i));
    }
    return;
  }
  if (response.actionId == 'decline') {
    _localNotifications.cancel(PushService._callNotificationId);
    return;
  }
  // Входящий звонок: payload — JSON с данными звонка.
  final payload = response.payload ?? '';
  if (payload.startsWith('task:')) {
    pushTaskTapHandler?.call(payload.substring(5));
    return;
  }
  if (payload.startsWith('{')) {
    _localNotifications.cancel(PushService._incomingCallNotificationId);
    if (response.actionId == 'call_decline')
      return; // звонящий увидит «не отвечает»
    try {
      final data = Map<String, dynamic>.from(jsonDecode(payload) as Map);
      incomingCallHandler?.call(data,
          accepted: response.actionId == 'call_accept');
    } catch (_) {}
    return;
  }
  // Тап по телу уведомления ИЛИ кнопка "Иду" (не "Сбросить") — открыть
  // чат со звонящим, тот же payload-приём, что и у FCM-уведомлений
  // обычных сообщений (см. PushService._handleTap), но здесь контакт
  // передан через payload, а не через data сообщения — это ЛОКАЛЬНОЕ
  // уведомление, Android/iOS ничего не знают о FCM data при его тапе.
  final contactId = response.payload;
  if (contactId != null && contactId.isNotEmpty) {
    if (response.actionId == 'open') pendingCallAckContactId = contactId;
    pushChatTapHandler?.call(PushChatTarget.personal(contactId));
  }
}

/// Показывает уведомление "Позвать" вручную — вызывается и из
/// foreground-обработчика (`PushService._handleForegroundMessage`), и
/// из фонового (`firebaseMessagingBackgroundHandler`), поскольку это
/// две разные точки входа (фон работает в отдельном изоляте, ничего не
/// зная о состоянии приложения).
Future<void> showCallNotification(Map<String, dynamic> data) async {
  await _localNotifications.show(
    PushService._callNotificationId,
    '${data['title'] ?? 'Звонок'}',
    '${data['body'] ?? 'Вас вызывают'}',
    NotificationDetails(
      android: AndroidNotificationDetails(
        PushService.callChannelId,
        tr('Позвать'),
        channelDescription: tr('Вызов от собеседника в чате'),
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        // FLAG_INSISTENT (4): рингтон повторяется, пока тренер не нажмёт
        // «Иду»/«Сбросить» или не смахнёт уведомление — чтобы вызов
        // услышали, а не пропустили одним коротким сигналом.
        additionalFlags: Int32List.fromList([4]),
        timeoutAfter: 120000,
        // «Иду» — отдельная явная кнопка вместо единственного тапа по
        // телу уведомления: откликнуться на вызов тренеру стало на один
        // жест заметнее (решение пользователя, пункт 22 списка правок).
        // Открывает переписку тем же путём, что и обычный тап — там уже
        // есть кнопка "Иду" на самом сообщении, отправляющая сигнал
        // `call_ack` (см. `ChatSyncService.acknowledgeCall`).
        actions: [
          AndroidNotificationAction('open', tr('Иду'),
              showsUserInterface: true, cancelNotification: true),
          AndroidNotificationAction('decline', tr('Сбросить'),
              cancelNotification: true),
        ],
      ),
    ),
    payload: data['contact_id'] as String?,
  );
}

/// Обычное сообщение (Android): приходит ДАННЫМИ (`type: 'msg'`, см.
/// send-chat-push), чтобы вместо значка приложения показать фото
/// отправителя с маленьким значком приложения в углу. Фото берём из
/// локальных контактов — в push оно не влезает (лимит 4 КБ).
Future<void> showMessageNotification(Map<String, dynamic> data, {ChatAuthService? auth}) async {
  final contactId = '${data['contact_id'] ?? ''}';
    // E2EE (отзыв 29.12): пуш может прийти с шифртекстом enc:v1: — расшифровываем
    // на устройстве ключом чата (chat_key под каноническим chat_id лички).
    var pushBody = '${data['body'] ?? ''}';
    if (auth != null && pushBody.startsWith('enc:v1:') && contactId.isNotEmpty) {
      try {
        final ids = [auth.userId, contactId]..sort();
        final chatId = 'd:${ids[0]}:${ids[1]}';
        final key = await ChatE2ee(auth.db).chatKeyFor(auth, chatId);
        if (key != null) {
          final plain = await ChatE2ee.decryptText(key, pushBody);
          if (plain != null) pushBody = plain;
        }
      } catch (_) {}
    }
  // Если расшифровать не удалось (фон/нет ключа/обрезанный текст) —
  // не показываем enc:v1: в пуше, вместо этого нейтральный текст.
  if (pushBody.startsWith('enc:v1:')) {
    pushBody = tr('Новое сообщение');
  }
  if (await _isMuted(contactId)) return;
  Uint8List? icon;
  try {
    final badge =
        (await rootBundle.load('assets/icon/badge.png')).buffer.asUint8List();
    icon = composeNotificationAvatar(await _contactAvatar(contactId), badge);
  } catch (_) {}
  await _localNotifications.show(
    contactId.hashCode &
        0x3fffffff, // одно уведомление на собеседника, новые его обновляют
    '${data['title'] ?? 'Сообщение'}',
    _friendlyPushBody(pushBody),
    NotificationDetails(
      android: AndroidNotificationDetails(
        PushService.messageChannelId,
        tr('Сообщения'),
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        largeIcon: icon == null ? null : ByteArrayAndroidBitmap(icon),
      ),
    ),
    payload: contactId,
  );
}

/// Служебные карточки приложения (подключение тренера) приходят текстом
/// `NX1:{json}` — в уведомлении показываем понятную подпись, а не JSON.
String _friendlyPushBody(String body) {
  if (!body.startsWith('NX1:')) return body;
  final kind = RegExp(r'"k"\s*:\s*"(\w+)"').firstMatch(body)?.group(1);
  return switch (kind) {
    'coach_req' => tr('Запрос на добавление в спортсмены'),
    'coach_ok' => tr('Тренер принял запрос'),
    'coach_no' => tr('Тренер отклонил запрос'),
    'coach_grant' => tr('Доступ к данным спортсмена'),
    'coach_invite' => tr('Тренер приглашает вас подключиться'),
    _ => tr('Новое сообщение'),
  };
}

/// Диалог с выключенным колокольчиком (ChatPreferences.mutedFor).
Future<bool> _isMuted(String contactId) async {
  if (contactId.isEmpty) return false;
  try {
    final db = await openAppDatabase();
    try {
      final rows =
          db.select('SELECT chat_muted_ids FROM project_settings WHERE id = 1');
      return rows.isNotEmpty &&
          '${rows.first['chat_muted_ids'] ?? ''}'
              .split(',')
              .contains(contactId);
    } finally {
      db.close();
    }
  } catch (_) {
    return false; // колонки ещё нет (приложение не открывали после обновления)
  }
}

/// Фото собеседника из локальной базы — отдельным коротким подключением
/// только на чтение: фоновый изолят не должен запускать миграции.
Future<String?> _contactAvatar(String contactId) async {
  if (contactId.isEmpty) return null;
  final db = await openAppDatabase();
  try {
    final rows = db.select(
        'SELECT avatar_base64 FROM chat_contacts WHERE id = ?', [contactId]);
    return rows.isEmpty ? null : rows.first['avatar_base64'] as String?;
  } finally {
    db.close();
  }
}

/// Входящий звонок, когда приложение свёрнуто или закрыто: уведомление на
/// весь экран (как у обычной звонилки) с кнопками «Принять»/«Отклонить».
Future<void> showIncomingCallNotification(Map<String, dynamic> data) async {
  final video = data['video'] == '1';
  await _localNotifications.show(
    PushService._incomingCallNotificationId,
    '${data['name'] ?? 'Звонок'}',
    video ? tr('Входящий видеозвонок') : tr('Входящий звонок'),
    NotificationDetails(
      android: AndroidNotificationDetails(
        PushService.callChannelId,
        tr('Позвать'),
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        fullScreenIntent: true,
        ongoing: true,
        timeoutAfter: 45000,
        actions: [
          AndroidNotificationAction('call_decline', tr('Отклонить'),
              cancelNotification: true),
          AndroidNotificationAction('call_accept', tr('Принять'),
              showsUserInterface: true, cancelNotification: true),
        ],
      ),
    ),
    payload: jsonEncode(data),
  );
}

/// Обработчик push, пока приложение полностью закрыто/в фоне.
///
/// Обычные сообщения Android показывает сам по `notification`-полю —
/// это тело нужно только чтобы Firebase не жаловался на отсутствие
/// зарегистрированного обработчика. "Позвать" приходит без
/// `notification`-поля (см. Edge Function) именно чтобы ОС не показала
/// его сама в канале по умолчанию — здесь оно показывается вручную, в
/// нужном канале с нужным звуком.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (!FirebaseSettings.isConfigured) return;
  await Firebase.initializeApp(options: PushService._options);
  if (!PushService._isAndroid) return;
  final type = message.data['type'];
  if (type == 'coach_call') {
    await _initLocalNotifications();
    await showCoachCallNotification(message.data);
  } else if (type == 'task') {
    await _initLocalNotifications();
    await showTaskNotification(message.data);
  } else if (type == 'call') {
    await _initLocalNotifications();
    await showCallNotification(message.data);
  } else if (type == 'msg') {
    await _initLocalNotifications();
    ChatAuthService? chatAuth;
    try {
      final db = LocalDbService();
      await db.open();
      chatAuth = ChatAuthService(db);
    } catch (_) {}
    await showMessageNotification(message.data, auth: chatAuth);
  } else if (type == 'msg_delete') {
    // Сообщение удалили — убрать уведомление с его текстом.
    await _initLocalNotifications();
    await _localNotifications
        .cancel('${message.data['contact_id']}'.hashCode & 0x3fffffff);
  } else if (type == 'call_in') {
    await _initLocalNotifications();
    await showIncomingCallNotification(message.data);
  } else if (type == 'call_end') {
    // Звонящий сдался, а трубку так и не взяли — «пропущенный».
    await _initLocalNotifications();
    await _localNotifications.cancel(PushService._incomingCallNotificationId);
    await _localNotifications.show(
      '${message.data['from']}'.hashCode & 0x3fffffff,
      tr('Пропущенный звонок'),
      tr('Нажмите, чтобы открыть переписку'),
      NotificationDetails(
        android: AndroidNotificationDetails(
            PushService.messageChannelId, tr('Сообщения'),
            importance: Importance.high,
            category: AndroidNotificationCategory.missedCall),
      ),
      payload: '${message.data['from']}',
    );
  }
}

/// Уведомление о задании (новое / снято / выполнено) — тап открывает задание.
/// В фоновом изоляте словарь перевода не загружен, поэтому текст по-русски.
/// Вызов тренера без мессенджера (Android): громкое уведомление с повтором
/// сигнала, пока не откроют или не смахнут.
Future<void> showCoachCallNotification(Map<String, dynamic> data) async {
  final who = '${data['who'] ?? ''}';
  await _localNotifications.show(
    PushService._callNotificationId,
    '${who.isEmpty ? 'Спортсмен' : who}: вызывает вас',
    'Нужна помощь тренера',
    NotificationDetails(
      android: AndroidNotificationDetails(
        PushService.callChannelId,
        tr('Позвать'),
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        additionalFlags: Int32List.fromList([4]),
        timeoutAfter: 120000,
      ),
    ),
    payload: 'coach_call',
  );
}

Future<void> showTaskNotification(Map<String, dynamic> data) async {
  final taskId = '${data['task_id'] ?? ''}';
  final who = '${data['who'] ?? ''}';
  final heading = switch ('${data['kind']}') {
    'done' => '${who.isEmpty ? 'Спортсмен' : who}: задание выполнено',
    'removed' => 'Задание снято тренером',
    'reminder' => 'Напоминание о задании',
    _ => 'Новое задание',
  };
  await _localNotifications.show(
    taskId.hashCode & 0x3fffffff,
    heading,
    '${data['title'] ?? ''}',
    const NotificationDetails(
      android: AndroidNotificationDetails(
        PushService.messageChannelId,
        'Сообщения',
        importance: Importance.high,
        priority: Priority.high,
      ),
    ),
    payload: 'task:$taskId',
  );
}
