import 'dart:convert';

import '../../services/supabase_auth_service.dart';

/// Домашний ПК: хост, который пользователь подключил (строка `pc_hosts`).
class HomePcHost {
  final String id;
  final String name;
  final DateTime? pairedAt;
  final DateTime? lastSeenAt;
  final DateTime? createdAt;

  const HomePcHost({
    required this.id,
    required this.name,
    this.pairedAt,
    this.lastSeenAt,
    this.createdAt,
  });

  bool get paired => pairedAt != null;

  /// ПК на связи: приложение Nexus на ПК опрашивает базу каждые ~2.5 с.
  bool get online {
    final seen = lastSeenAt;
    if (seen == null) return false;
    return DateTime.now().toUtc().difference(seen.toUtc()).inSeconds < 12;
  }

  factory HomePcHost.fromRow(Map<String, dynamic> j) => HomePcHost(
        id: '${j['id']}',
        name: '${j['name'] ?? 'ПК'}',
        pairedAt: _dt(j['paired_at']),
        lastSeenAt: _dt(j['last_seen_at']),
        createdAt: _dt(j['created_at']),
      );
}

/// Чат с домашним ПК (строка `pc_chats`).
class HomePcChat {
  final String id;
  final String hostId;
  final String title;
  final DateTime? updatedAt;

  const HomePcChat({
    required this.id,
    required this.hostId,
    required this.title,
    this.updatedAt,
  });

  String get displayTitle => title.trim().isEmpty ? 'Новый чат' : title.trim();

  factory HomePcChat.fromRow(Map<String, dynamic> j) => HomePcChat(
        id: '${j['id']}',
        hostId: '${j['host_id']}',
        title: '${j['title'] ?? ''}',
        updatedAt: _dt(j['updated_at']),
      );
}

/// Сообщение чата (строка `pc_messages`): задание пользователя и ответ ПК.
class HomePcMessage {
  final String id;
  final String chatId;

  /// `user` | `assistant` | `system`.
  final String role;
  final String content;

  /// `pending` | `running` | `done` | `error`.
  final String status;
  final List<Map<String, dynamic>> trace;

  /// Вложения пользователя: [{kind: 'image'|'file'|'audio', name, mime, data: base64, seconds?}].
  final List<Map<String, dynamic>> attachments;
  final bool error;
  final DateTime? createdAt;

  const HomePcMessage({
    required this.id,
    required this.chatId,
    required this.role,
    required this.content,
    required this.status,
    this.trace = const [],
    this.attachments = const [],
    this.error = false,
    this.createdAt,
  });

  bool get isUser => role == 'user';
  bool get pending => isUser && status == 'pending';
  bool get running => isUser && status == 'running';

  factory HomePcMessage.fromRow(Map<String, dynamic> j) {
    dynamic tr = j['trace'];
    if (tr is String && tr.trim().isNotEmpty) {
      try {
        tr = jsonDecode(tr);
      } catch (_) {
        tr = null;
      }
    }
    dynamic at = j['attachments'];
    if (at is String && at.trim().isNotEmpty) {
      try {
        at = jsonDecode(at);
      } catch (_) {
        at = null;
      }
    }
    return HomePcMessage(
      id: '${j['id']}',
      chatId: '${j['chat_id']}',
      role: '${j['role'] ?? 'assistant'}',
      content: '${j['content'] ?? ''}',
      status: '${j['status'] ?? 'done'}',
      trace: [
        if (tr is List)
          for (final e in tr)
            if (e is Map) Map<String, dynamic>.from(e)
      ],
      attachments: [
        if (at is List)
          for (final e in at)
            if (e is Map) Map<String, dynamic>.from(e)
      ],
      error: j['error'] == true,
      createdAt: _dt(j['created_at']),
    );
  }
}

DateTime? _dt(dynamic v) {
  final s = '${v ?? ''}'.trim();
  if (s.isEmpty) return null;
  return DateTime.tryParse(s);
}

/// Доступ к таблицам `pc_*` личной базы (REST/PostgREST, от имени владельца —
/// работают RLS-политики). Сам ПК забирает задания через свои RPC по
/// одноразовому коду подключения; телефон только создаёт хосты/чаты/сообщения.
class HomePcCloud {
  final SupabaseAuthService auth;
  HomePcCloud(this.auth);

  bool get available => auth.hasBase && auth.isSignedIn;
  String get url => auth.url;
  String get anonKey => auth.anonKey;

  static String _q(String id) => Uri.encodeQueryComponent(id);

  Future<Map<String, dynamic>> createHost(String name) async {
    final res = await auth.rest('POST', 'rpc/pc_create_host',
        body: {'p_name': name.trim()});
    if (res is Map) return Map<String, dynamic>.from(res);
    throw Exception('Не удалось создать код подключения');
  }

  /// Код подключения для ПК: base64url от JSON {v,u,a,c}, где u — адрес
  /// личной базы, a — anon key, c — одноразовый 6-значный код.
  String connectionCode(String pairCode) {
    final json = jsonEncode({
      'v': 1,
      'u': auth.url,
      'a': auth.anonKey,
      'c': pairCode,
    });
    return base64Url.encode(utf8.encode(json));
  }

  Future<List<HomePcHost>> listHosts() async {
    final res = await auth.rest(
        'GET', 'pc_hosts?select=*&order=created_at.desc');
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) HomePcHost.fromRow(Map<String, dynamic>.from(r)),
    ];
  }

  Future<void> deleteHost(String id) async {
    await auth.rest('DELETE', 'pc_hosts?id=eq.${_q(id)}');
  }

  Future<List<HomePcChat>> listChats() async {
    final res = await auth.rest(
        'GET', 'pc_chats?select=*&order=updated_at.desc&limit=100');
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) HomePcChat.fromRow(Map<String, dynamic>.from(r)),
    ];
  }

  Future<HomePcChat> createChat(String hostId) async {
    final res = await auth.rest('POST', 'pc_chats',
        body: {'host_id': hostId}, prefer: 'return=representation');
    final rows = (res as List? ?? const []);
    if (rows.isEmpty) throw Exception('Не удалось создать чат');
    return HomePcChat.fromRow(Map<String, dynamic>.from(rows.first as Map));
  }

  Future<void> deleteChat(String id) async {
    await auth.rest('DELETE', 'pc_chats?id=eq.${_q(id)}');
  }

  Future<List<HomePcMessage>> listMessages(String chatId) async {
    final res = await auth.rest(
        'GET',
        'pc_messages?chat_id=eq.${_q(chatId)}&select=*&order=created_at.asc&limit=200');
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) HomePcMessage.fromRow(Map<String, dynamic>.from(r)),
    ];
  }

  Future<HomePcMessage> sendMessage(String chatId, String text,
      {List<Map<String, dynamic>> attachments = const []}) async {
    final res = await auth.rest('POST', 'pc_messages',
        body: {
          'chat_id': chatId,
          'role': 'user',
          'content': text,
          'status': 'pending',
          'attachments': attachments,
        },
        prefer: 'return=representation');
    final rows = (res as List? ?? const []);
    if (rows.isEmpty) throw Exception('Не удалось отправить задание');
    return HomePcMessage.fromRow(Map<String, dynamic>.from(rows.first as Map));
  }
}
