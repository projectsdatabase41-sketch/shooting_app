import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../../services/supabase_auth_service.dart';
import 'chat_auth_service.dart';

/// A cached write-only capability for one friend's personal inbox.  The token
/// can only append opaque ciphertext via `chat_inbox_send`; it cannot read.
class ChatInboxLink {
  final String recipientId;
  final String nickname;
  final String url;
  final String anonKey;
  final String token;
  final String updatedAt;

  const ChatInboxLink({
    required this.recipientId,
    this.nickname = '',
    required this.url,
    required this.anonKey,
    required this.token,
    this.updatedAt = '',
  });

  factory ChatInboxLink.fromRow(Map<String, dynamic> j) => ChatInboxLink(
        recipientId: '${j['recipient_id'] ?? ''}',
        nickname: '${j['nickname'] ?? ''}',
        url: '${j['inbox_url'] ?? ''}'.replaceAll(RegExp(r'/+$'), ''),
        anonKey: '${j['inbox_anon_key'] ?? ''}',
        token: '${j['inbox_token'] ?? ''}',
        updatedAt: '${j['updated_at'] ?? ''}',
      );
}

/// Personal-database messenger inbox.
///
/// The owner's personal DB holds `chat_inbox_grants` (sha256 of tokens) and
/// `chat_inbox_messages`.  The shared chat project is used only to exchange
/// endpoint+token links between accepted friends.  Once links are cached by
/// the sender, delivery works without the shared project.
///
/// This service deliberately does not auto-rotate tokens: calling
/// [issueAndPublishGrant] again invalidates the previous link until the peer
/// re-fetches it.  Call it when a friendship is accepted or when the owner
/// explicitly wants to issue/rotate access.
class ChatPersonalInbox {
  final ChatAuthService chat;
  final SupabaseAuthService personal;
  http.Client Function() clientFactory;

  ChatPersonalInbox({
    required this.chat,
    required this.personal,
    http.Client Function()? clientFactory,
  }) : clientFactory = clientFactory ?? http.Client.new;

  bool get available =>
      personal.hasBase && personal.isSignedIn && chat.isSignedIn;

  /// Issue a new write-only token in the personal DB for [peerChatUserId] and
  /// publish it to the shared project so the peer can fetch it.
  Future<String> issueAndPublishGrant({
    required String peerChatUserId,
    String peerNickname = '',
  }) async {
    if (!personal.hasBase || !personal.isSignedIn) {
      throw Exception('Нет входа в личную базу');
    }
    final raw = await personal.rest(
      'POST',
      'rpc/chat_inbox_issue_grant',
      body: {
        'p_sender_id': peerChatUserId,
        'p_sender_name': peerNickname,
      },
    );
    final token = '${raw ?? ''}'.trim();
    if (token.length < 16) {
      throw Exception('Личная база не выдала токен входящей');
    }
    await chat.callRpc('chat_inbox_publish', {
      'p_sender': peerChatUserId,
      'p_url': personal.url,
      'p_anon': personal.anonKey,
      'p_token': token,
    });
    return token;
  }

  /// Revoke both the personal token (if available) and the shared link.
  Future<void> revokeGrant(String peerChatUserId) async {
    Object? firstError;
    try {
      await personal.rest(
        'POST',
        'rpc/chat_inbox_revoke_grant',
        body: {'p_sender_id': peerChatUserId},
      );
    } catch (e) {
      firstError = e;
    }
    try {
      await chat
          .callRpc('chat_inbox_revoke_link', {'p_sender': peerChatUserId});
    } catch (e) {
      firstError ??= e;
    }
    if (firstError != null) throw firstError;
  }

  /// Links the current sender may use: accepted, non-blocked friends whose
  /// personal inbox token was published.
  Future<List<ChatInboxLink>> myLinks() async {
    final rows = await chat.callRpc('chat_inbox_for_me', {});
    return [
      for (final r in (rows as List? ?? const []))
        if (r is Map) ChatInboxLink.fromRow(Map<String, dynamic>.from(r)),
    ];
  }

  Future<List<Map<String, dynamic>>> fetchMessages({int limit = 100}) async {
    final res = await personal.rest(
      'GET',
      'chat_inbox_messages?select=*&order=created_at.desc&limit=${limit.clamp(1, 500)}',
    );
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  Future<void> markRead(String messageId) async {
    await personal.rest(
      'PATCH',
      'chat_inbox_messages?id=eq.${Uri.encodeQueryComponent(messageId)}',
      body: {'read_at': DateTime.now().toUtc().toIso8601String()},
      prefer: 'return=minimal',
    );
  }

  /// Deliver an opaque payload to [link]'s personal database.  The ciphertext
  /// is normally the existing ChatE2ee `enc:v1:...` text; this service never
  /// parses or executes it.
  Future<void> sendMessage({
    required ChatInboxLink link,
    required String clientMessageId,
    required String ciphertext,
  }) async {
    final uri = Uri.tryParse(link.url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw Exception('Некорректный адрес личной входящей');
    }
    if (clientMessageId.trim().isEmpty) {
      throw Exception('clientMessageId пуст');
    }
    final client = clientFactory();
    try {
      final res = await client
          .post(
            uri.replace(path: '/rest/v1/rpc/chat_inbox_send'),
            headers: {
              'apikey': link.anonKey,
              'Authorization': 'Bearer ${link.anonKey}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'p_token': link.token,
              'p_client_message_id': clientMessageId,
              'p_ciphertext': ciphertext,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400) {
        throw Exception(
            'Личная входящая ответила ${res.statusCode}: ${utf8.decode(res.bodyBytes, allowMalformed: true)}');
      }
    } finally {
      client.close();
    }
  }
}
