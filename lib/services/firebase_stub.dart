/// Заглушки Firebase для Windows (пакетов firebase_* там нет — их C++ SDK
/// качает 600 МБ с dl.google.com). Реализован минимум, используемый кодом:
/// onBackgroundMessage, instance, getToken, deleteToken, permission.
/// Всё это на Windows не нужно: push и крашлитика только Android/iOS.
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform, kIsWeb;

typedef BackgroundMessageHandler = void Function(dynamic message);

class FirebaseMessaging {
  static FirebaseMessaging get instance => FirebaseMessaging();
  static void onBackgroundMessage(BackgroundMessageHandler _) {}
  Future<String?> getToken() async => null;
  Future<void> deleteToken() async {}
  Future<dynamic> requestPermission() async => null;
}

class Firebase {
  static const apps = <String>[];
  static Future<void> initializeApp({dynamic options}) async {}
}

class FirebaseCrashlytics {
  static FirebaseCrashlytics get instance => FirebaseCrashlytics();
  Future<void> setCrashlyticsCollectionEnabled(bool _) async {}
  void log(String _) {}
  void recordFlutterError(dynamic _) {}
  void recordError(Object _, StackTrace? __, {bool fatal = false}) {}
  Future<void> setUserIdentifier(String _) async {}
  Future<void> setCustomKey(String _, Object __) async {}
}

bool get firebaseShouldBeStubbed =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux || defaultTargetPlatform == TargetPlatform.macOS);
