library firebase_messaging;

import 'dart:async';

/// Заглушка: на Windows push не работает (нет Firebase C++ SDK).
enum AuthorizationStatus { notDetermined, denied, authorized, provisional }

class NotificationSettings {
  const NotificationSettings({this.authorizationStatus = AuthorizationStatus.denied});
  final AuthorizationStatus authorizationStatus;
}

class RemoteMessage {
  const RemoteMessage({this.data = const <String, dynamic>{}, this.notification, this.messageId, this.sentTime});
  final Map<String, dynamic> data;
  final dynamic notification;
  final String? messageId;
  final DateTime? sentTime;
}

class Notification {
  const Notification({this.title, this.body});
  final String? title;
  final String? body;
}

class FirebaseMessaging {
  static FirebaseMessaging get instance => FirebaseMessaging();
  static void onBackgroundMessage(void Function(RemoteMessage message) handler) {}
  static Stream<RemoteMessage> get onMessage => const Stream.empty();
  static Stream<RemoteMessage> get onMessageOpenedApp => const Stream.empty();
  Stream<String> get onTokenRefresh => const Stream.empty();
  Future<String?> getToken() async => null;
  Future<void> deleteToken() async {}
  Future<NotificationSettings> requestPermission({dynamic provisional, dynamic alert, dynamic badge, dynamic sound}) async => const NotificationSettings();
  Future<NotificationSettings> getNotificationSettings() async => const NotificationSettings();
  Future<RemoteMessage?> getInitialMessage() async => null;
  Future<void> setForegroundNotificationPresentationOptions({dynamic alert, dynamic badge, dynamic sound}) async {}
}

typedef BackgroundMessageHandler = void Function(RemoteMessage message);
