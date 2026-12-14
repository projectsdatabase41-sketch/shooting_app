library firebase_core;

/// Заглушка: на Windows Firebase не используется.
class Firebase {
  static const apps = <String>[];
  static Future<void> initializeApp({dynamic options, dynamic name}) async {}
}

class FirebaseOptions {
  const FirebaseOptions({dynamic apiKey, dynamic appId, dynamic messagingSenderId, dynamic projectId, dynamic authDomain, dynamic iosBundleId});
}
