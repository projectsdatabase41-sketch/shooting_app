import 'dart:async';

import '../../services/realtime_client.dart';

/// Realtime-подключение чата «Домашний ПК» к каналу хоста `pc:<hostId>`.
///
/// Никаких опросов: телефон подписывается на broadcast-канал, ПК присылает
/// `reply` после ответа (телефон по событию один раз перечитывает историю),
/// а после вставки задания телефон шлёт `wake`. Presence показывает, на связи
/// ли ПК. При обрыве сокета — переподключение с нарастающей паузой; пропущенное
/// догоняется одним запросом истории при следующем join.
class HomePcRealtime {
  final String baseUrl;
  final String anonKey;
  final String hostId;
  final void Function()? onJoined;
  final void Function(String event, Map<String, dynamic> payload)? onEvent;
  final void Function(bool online)? onPresence;

  HomePcRealtime({
    required this.baseUrl,
    required this.anonKey,
    required this.hostId,
    this.onJoined,
    this.onEvent,
    this.onPresence,
  });

  RealtimeChannelClient? _client;
  Timer? _retry;
  int _attempt = 0;
  bool _disposed = false;
  bool _pendingWake = false;
  bool _online = false;

  bool get isJoined => _client?.isJoined ?? false;

  void start() {
    _connect();
  }

  Future<void> _connect() async {
    if (_disposed) return;
    final c = RealtimeChannelClient(
      baseUrl: baseUrl,
      anonKey: anonKey,
      topic: 'pc:$hostId',
      presenceKey: 'phone',
      private: false,
    );
    _client = c;
    c.onBroadcast = (event, payload) {
      onEvent?.call(event, payload);
    };
    c.onPresenceChanged = () {
      final online = c.peers.any((k) => k != 'phone');
      if (online != _online) {
        _online = online;
        onPresence?.call(online);
      }
    };
    c.onClosed = () {
      if (_disposed) return;
      _scheduleReconnect();
    };
    final ok = await c.join(anonKey);
    if (_disposed) {
      try {
        c.onClosed = null;
        c.close();
      } catch (_) {}
      return;
    }
    if (!ok) {
      _scheduleReconnect();
      return;
    }
    _attempt = 0;
    if (_pendingWake) {
      _pendingWake = false;
      c.sendBroadcast('wake', {'host': hostId});
    }
    onJoined?.call();
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _retry?.cancel();
    _attempt = (_attempt + 1).clamp(1, 5);
    const delays = [2, 4, 8, 15, 30];
    _retry = Timer(Duration(seconds: delays[_attempt - 1]), _connect);
  }

  /// Сигнал ПК «проснись»: после вставки задания или при открытии чата.
  /// Если сокет ещё не поднят — сигнал уйдёт после подключения.
  void wake() {
    final c = _client;
    if (c != null && c.isJoined) {
      c.sendBroadcast('wake', {'host': hostId});
    } else {
      _pendingWake = true;
    }
  }

  void dispose() {
    _disposed = true;
    _retry?.cancel();
    final c = _client;
    _client = null;
    if (c != null) {
      try {
        c.onClosed = null;
        c.onBroadcast = null;
        c.onPresenceChanged = null;
        c.close();
      } catch (_) {}
    }
  }
}
