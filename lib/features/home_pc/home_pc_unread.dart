import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../services/local_db_service.dart';
import 'home_pc_data.dart';

/// Локальный учёт непрочитанных ответов ПК и локальные уведомления.
///
/// `lastReadAt` по каждому чату хранится в локальной таблице `color_prefs`
/// (ключ `homepc_read_<chatId>`, значение — ISO timestamp). Общий счётчик
/// — в `totalUnread` (ValueNotifier) для бейджа на плитке «Домашний ПК».
///
/// Уведомления показываются через собственный `FlutterLocalNotificationsPlugin`
/// (отдельный канал `home_pc_messages`), тап по уведомлению вызывает
/// `homePcChatTapHandler` — корень приложения подставляет навигацию к чату.
class HomePcUnread {
  HomePcUnread._();
  static final HomePcUnread instance = HomePcUnread._();

  /// Суммарное число непрочитанных ответов ПК по всем чатам (бейдж плитки).
  static final totalUnread = ValueNotifier<int>(0);
  /// Непрочитанные по каждому чату: chatId → count.
  static final perChat = <String, int>{};

  /// Тап по уведомлению «Домашний ПК» — открыть чат (задаёт корень приложения).
  static void Function(String chatId)? chatTapHandler;

  static const String _channelId = 'home_pc_messages';
  static final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  static String _key(String chatId) => 'homepc_read_$chatId';

  static DateTime? getLastRead(LocalDbService db, String chatId) {
    final rows = db.db.select(
        'SELECT hex FROM color_prefs WHERE key = ?', [_key(chatId)]);
    if (rows.isEmpty) return null;
    return DateTime.tryParse('${rows.first['hex']}');
  }

  static void setLastRead(LocalDbService db, String chatId, DateTime at) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_key(chatId), at.toUtc().toIso8601String()],
    );
  }

  /// Число непрочитанных ответов ПК (role=assistant, status done/error)
  /// с момента последнего прочтения чата.
  static int countUnread(
      LocalDbService db, String chatId, List<HomePcMessage> messages) {
    final lastRead = getLastRead(db, chatId);
    final assistants = messages.where((m) =>
        m.role == 'assistant' && (m.status == 'done' || m.status == 'error'));
    if (lastRead == null) return assistants.length;
    return assistants
        .where((m) => m.createdAt != null && m.createdAt!.isAfter(lastRead))
        .length;
  }

  /// Отметить чат прочитанным: lastReadAt = now, обнулить счётчик.
  static void markRead(LocalDbService db, String chatId) {
    setLastRead(db, chatId, DateTime.now().toUtc());
    perChat.remove(chatId);
    _recalcTotal();
  }

  /// Обновить счётчик непрочитанных для конкретного чата.
  static void setChatUnread(String chatId, int n) {
    if (n <= 0) {
      perChat.remove(chatId);
    } else {
      perChat[chatId] = n;
    }
    _recalcTotal();
  }

  static int getChatUnread(String chatId) => perChat[chatId] ?? 0;

  static void _recalcTotal() {
    totalUnread.value = perChat.values.fold(0, (a, b) => a + b);
  }

  /// Пересчитать все счётчики заново (после загрузки чатов).
  static void refreshAll(LocalDbService db, List<HomePcChat> chats,
      Map<String, List<HomePcMessage>> messagesByChat) {
    perChat.clear();
    for (final c in chats) {
      final msgs = messagesByChat[c.id] ?? const [];
      final n = countUnread(db, c.id, msgs);
      if (n > 0) perChat[c.id] = n;
    }
    _recalcTotal();
  }

  Future<void> _ensureInit() async {
    if (_initialized) return;
    _initialized = true;
    await _notifications.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload ?? '';
        if (payload.startsWith('homepc:')) {
          final chatId = payload.substring(7);
          chatTapHandler?.call(chatId);
        }
      },
    );
    await _notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(AndroidNotificationChannel(
      _channelId,
      'Домашний ПК',
      description: 'Новые ответы домашнего ПК',
      importance: Importance.high,
    ));
  }

  /// Локальное уведомление об ответе ПК (пуш в шторке).
  /// [preview] — начало ответа или название чата.
  Future<void> showNotification({
    required String chatId,
    required String preview,
  }) async {
    try {
      await _ensureInit();
      await _notifications.show(
        chatId.hashCode & 0x3fffffff,
        'Домашний ПК',
        preview,
        NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            'Домашний ПК',
            channelDescription: 'Новые ответы домашнего ПК',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
          ),
        ),
        payload: 'homepc:$chatId',
      );
    } catch (_) {}
  }

  /// Убрать уведомление по чату (когда чат открыт).
  Future<void> cancelForChat(String chatId) async {
    try {
      await _ensureInit();
      await _notifications.cancel(chatId.hashCode & 0x3fffffff);
    } catch (_) {}
  }
}
