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

/// Payload carried inside `chat_inbox_messages.ciphertext`.
///
/// A plain text/`enc:v1:` string stays as-is for compatibility.  Replies are
/// encoded as a small JSON envelope whose `text` is still encrypted (or plain
/// for legacy chats without E2EE keys); the envelope itself is never displayed
/// and its fields are validated as data before use.
class ChatInboxPayload {
  final String text;
  final String? replyToClientMessageId;
  final String? replyToPreview;

  const ChatInboxPayload({
    required this.text,
    this.replyToClientMessageId,
    this.replyToPreview,
  });

  bool get hasReply => (replyToClientMessageId ?? '').isNotEmpty;

  static String encode(ChatInboxPayload p) {
    if (!p.hasReply) return p.text;
    return jsonEncode({
      'v': 1,
      'text': p.text,
      'reply_to_client_message_id': p.replyToClientMessageId,
      if ((p.replyToPreview ?? '').isNotEmpty)
        'reply_to_preview': p.replyToPreview,
    });
  }

  static ChatInboxPayload decode(String raw) {
    final s = raw.trim();
    if (!s.startsWith('{')) return ChatInboxPayload(text: raw);
    try {
      final j = jsonDecode(s);
      if (j is Map && j['v'] == 1 && j['text'] is String) {
        final id = '${j['reply_to_client_message_id'] ?? ''}'.trim();
        return ChatInboxPayload(
          text: j['text'] as String,
          replyToClientMessageId: id.isEmpty ? null : id,
          replyToPreview: j['reply_to_preview'] is String
              ? j['reply_to_preview'] as String
              : null,
        );
      }
    } catch (_) {
      // Not an envelope: show it as ordinary ciphertext/text.
    }
    return ChatInboxPayload(text: raw);
  }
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

  static const _flagPrefix = 'chat_inbox_grant_sent_';

  String _flagKey(String peerChatUserId) => '$_flagPrefix$peerChatUserId';

  bool _hasFlag(String peerChatUserId) {
    final rows = chat.db.db.select(
      'SELECT hex FROM color_prefs WHERE key = ?',
      [_flagKey(peerChatUserId)],
    );
    return rows.isNotEmpty;
  }

  void _setFlag(String peerChatUserId) {
    chat.db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_flagKey(peerChatUserId), '1'],
    );
  }

  void _clearFlag(String peerChatUserId) {
    chat.db.db.execute(
      'DELETE FROM color_prefs WHERE key = ?',
      [_flagKey(peerChatUserId)],
    );
  }

  /// For every accepted friend whose link was not published from this
  /// installation yet, issue and publish a personal inbox token.  The local
  /// flag prevents rotating the token on every friend-list refresh.  Returns
  /// the number of newly published links.
  Future<int> ensureFriendGrants() async {
    if (!available) return 0;
    final friends = await chat.friendOverview();
    var published = 0;
    for (final f in friends) {
      if (f.state != 'friend') continue;
      if (_hasFlag(f.userId)) continue;
      try {
        await issueAndPublishGrant(
          peerChatUserId: f.userId,
          peerNickname: f.nickname,
        );
        _setFlag(f.userId);
        published++;
      } catch (_) {
        // Personal inbox SQL may not be applied yet or the network is down;
        // retry on a later friend-list refresh.
      }
    }
    return published;
  }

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
    _clearFlag(peerChatUserId);
    try {
      chat.db.db.execute(
        'DELETE FROM chat_inbox_links WHERE recipient_id = ?',
        [peerChatUserId],
      );
    } catch (_) {}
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

  /// Links cached on this device.  They let existing friends keep delivering
  /// messages after the shared chat project is unavailable.
  List<ChatInboxLink> cachedLinks() {
    final rows = chat.db.db.select(
      'SELECT recipient_id, nickname, url, anon_key, token, updated_at '
      'FROM chat_inbox_links ORDER BY updated_at DESC',
    );
    return [
      for (final r in rows)
        ChatInboxLink(
          recipientId: '${r['recipient_id']}',
          nickname: '${r['nickname'] ?? ''}',
          url: '${r['url'] ?? ''}',
          anonKey: '${r['anon_key'] ?? ''}',
          token: '${r['token'] ?? ''}',
          updatedAt: '${r['updated_at'] ?? ''}',
        ),
    ];
  }

  void _replaceCache(List<ChatInboxLink> links) {
    chat.db.db.execute('DELETE FROM chat_inbox_links');
    for (final l in links) {
      chat.db.db.execute(
        'INSERT INTO chat_inbox_links '
        '(recipient_id, nickname, url, anon_key, token, updated_at) '
        "VALUES (?, ?, ?, ?, ?, datetime('now'))",
        [l.recipientId, l.nickname, l.url, l.anonKey, l.token],
      );
    }
  }

  /// Fetch fresh links from the shared broker and replace the local cache.
  Future<List<ChatInboxLink>> refreshLinks() async {
    final fresh = await myLinks();
    _replaceCache(fresh);
    return fresh;
  }

  /// Cache-first lookup for sending: uses stored links, and only asks the
  /// shared broker when the cache is empty.
  Future<List<ChatInboxLink>> linksForSending() async {
    final cached = cachedLinks();
    if (cached.isNotEmpty) return cached;
    return refreshLinks();
  }

  Future<List<Map<String, dynamic>>> fetchMessages({
    int limit = 100,
    bool unreadOnly = true,
  }) async {
    final filter = unreadOnly ? '&read_at=is.null' : '';
    final order = unreadOnly ? 'created_at.asc' : 'created_at.desc';
    final res = await personal.rest(
      'GET',
      'chat_inbox_messages?select=*$filter&order=$order&limit=${limit.clamp(1, 500)}',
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
