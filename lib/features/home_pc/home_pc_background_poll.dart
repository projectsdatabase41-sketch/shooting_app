import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;

import '../../services/local_db_service.dart';
import '../../services/supabase_auth_service.dart';
import 'home_pc_data.dart';
import 'home_pc_unread.dart';

/// Фоновый опрос чатов «Домашнего ПК», пока приложение на переднем плане,
/// но конкретный чат не открыт: появляются локальные уведомления об ответах
/// ПК и бейдж непрочитанных на плитке. Раз в 30 секунд.
///
/// Когда чат открыт (HomePcChatScreen), работает его собственный realtime/
/// опрос — фоновый.poll пропускает открытый чат.
class HomePcBackgroundPoll {
  HomePcBackgroundPoll(this.db, {required this.shouldPoll});

  final LocalDbService db;
  ///false — не опрашивать (например, открыт конкретный чат).
  final bool Function(String chatId) shouldPoll;
  Timer? _timer;
  Timer? _first;
  bool _busy = false;

  /// id чата, который сейчас открыт на экране (его не трогаем).
  String? openChatId;

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => tick());
    _first = Timer(const Duration(seconds: 5), tick);
  }

  void stop() {
    _timer?.cancel();
    _first?.cancel();
    _timer = null;
    _first = null;
  }

  Future<void> tick() async {
    if (_busy) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    final cloud = HomePcCloud(SupabaseAuthService(db));
    if (!cloud.available) return;
    _busy = true;
    try {
      final chats = await cloud.listChats();
      if (chats.isEmpty) return;
      final messagesByChat = <String, List<HomePcMessage>>{};
      for (final c in chats) {
        if (c.id == openChatId) continue;
        try {
          messagesByChat[c.id] = await cloud.listMessages(c.id);
        } catch (_) {}
      }
      // Обновляем счётчики непрочитанных.
      HomePcUnread.refreshAll(db, chats, messagesByChat);
      // Показываем уведомления для новых ответов, по которым ещё не читали.
      for (final c in chats) {
        if (c.id == openChatId) continue;
        final msgs = messagesByChat[c.id] ?? const [];
        final lastRead = HomePcUnread.getLastRead(db, c.id);
        final unread = msgs.where((m) {
          if (m.role != 'assistant') return false;
          if (m.status != 'done' && m.status != 'error') return false;
          if (lastRead != null &&
              m.createdAt != null &&
              !m.createdAt!.isAfter(lastRead)) return false;
          return true;
        }).toList();
        if (unread.isEmpty) continue;
        // Уведомляем только о самом свежем ответе (последнем).
        final last = unread.last;
        final preview = last.content.trim().isNotEmpty
            ? (last.content.length > 80
                ? '${last.content.substring(0, 80)}…'
                : last.content)
            : c.displayTitle;
        await HomePcUnread.instance.showNotification(
          chatId: c.id,
          preview: preview,
        );
      }
    } catch (_) {
      // сеть — в следующий раз
    } finally {
      _busy = false;
    }
  }
}
