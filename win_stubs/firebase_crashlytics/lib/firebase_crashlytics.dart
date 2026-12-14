library firebase_crashlytics;

/// Заглушка: на Windows Crashlytics не используется.
class FirebaseCrashlytics {
  static FirebaseCrashlytics get instance => FirebaseCrashlytics();
  Future<void> setCrashlyticsCollectionEnabled(bool enabled) async {}
  void recordFlutterFatalError(dynamic details) {}
  void recordError(Object error, StackTrace stack, {bool fatal = false}) {}
  void log(String message) {}
  Future<void> setUserIdentifier(String identifier) async {}
  Future<void> setCustomKey(String key, Object value) async {}
}
