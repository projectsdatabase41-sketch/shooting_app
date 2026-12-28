import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shooting_app/features/communication/chat/services/chat_auth_service.dart';
import 'package:shooting_app/features/communication/chat/services/chat_personal_inbox.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/supabase_auth_service.dart';

class _FakePersonal extends SupabaseAuthService {
  _FakePersonal() : super(LocalDbService());
  final restCalls = <Map<String, dynamic>>[];
  dynamic grantResult = 'token-0123456789abcdef0123456789abcdef';

  @override
  String get url => 'https://alice-personal.supabase.co';
  @override
  String get anonKey => 'anon-key-aaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  @override
  bool get hasBase => true;
  @override
  bool get isSignedIn => true;

  @override
  Future<dynamic> rest(String method, String path,
      {Object? body, String? prefer}) async {
    restCalls.add({
      'method': method,
      'path': path,
      'body': body,
      'prefer': prefer,
    });
    if (path == 'rpc/chat_inbox_issue_grant') return grantResult;
    if (path.startsWith('chat_inbox_messages?select=')) {
      return [
        {'id': 'm1', 'sender_name': 'Bob', 'ciphertext': 'enc:v1:opaque'}
      ];
    }
    return const [];
  }
}

class _FakeChat extends ChatAuthService {
  _FakeChat([LocalDbService? db]) : super(db ?? LocalDbService());
  final rpcCalls = <Map<String, dynamic>>[];

  @override
  Future<
      List<
          ({
            String userId,
            String nickname,
            String? avatarBase64,
            String about,
            String state
          })>> friendOverview() async => [
        (
          userId: 'bob-chat-id',
          nickname: 'Bob',
          avatarBase64: null,
          about: '',
          state: 'friend',
        ),
      ];

  @override
  bool get isSignedIn => true;

  @override
  Future<dynamic> callRpc(String name, Map<String, dynamic> body) async {
    rpcCalls.add({'name': name, 'body': body});
    if (name == 'chat_inbox_for_me') {
      return [
        {
          'recipient_id': 'bob',
          'nickname': 'Bob',
          'inbox_url': 'https://bob-personal.supabase.co/',
          'inbox_anon_key': 'bob-anon-key-12345678901234567890',
          'inbox_token': 'bob-token-0123456789abcdef0123456789',
          'updated_at': '2026-12-28T10:00:00Z',
        }
      ];
    }
    return null;
  }
}

void main() {
  test('inbox payload keeps plain text and round-trips reply metadata', () {
    expect(ChatInboxPayload.encode(const ChatInboxPayload(text: 'enc:v1:abc')),
        'enc:v1:abc');
    final plain = ChatInboxPayload.decode('enc:v1:abc');
    expect(plain.text, 'enc:v1:abc');
    expect(plain.hasReply, isFalse);

    final encoded = ChatInboxPayload.encode(const ChatInboxPayload(
      text: 'enc:v1:secret',
      replyToClientMessageId: 'client-7',
      replyToPreview: 'цитата',
    ));
    final decoded = ChatInboxPayload.decode(encoded);
    expect(decoded.text, 'enc:v1:secret');
    expect(decoded.replyToClientMessageId, 'client-7');
    expect(decoded.replyToPreview, 'цитата');
    expect(ChatInboxPayload.decode('{not json').text, '{not json');
  });

  test('issues a personal grant and publishes the link to the shared broker',
      () async {
    final personal = _FakePersonal();
    final chat = _FakeChat();
    final inbox = ChatPersonalInbox(chat: chat, personal: personal);
    final token = await inbox.issueAndPublishGrant(
        peerChatUserId: 'bob-chat-id', peerNickname: 'Bob');
    expect(token, personal.grantResult);
    expect(personal.restCalls.single['path'], 'rpc/chat_inbox_issue_grant');
    expect(personal.restCalls.single['body'], {
      'p_sender_id': 'bob-chat-id',
      'p_sender_name': 'Bob',
    });
    expect(chat.rpcCalls.single['name'], 'chat_inbox_publish');
    final body = chat.rpcCalls.single['body'] as Map;
    expect(body['p_sender'], 'bob-chat-id');
    expect(body['p_url'], personal.url);
    expect(body['p_anon'], personal.anonKey);
    expect(body['p_token'], token);
  });

  test('maps links and reads personal inbox messages', () async {
    final inbox =
        ChatPersonalInbox(chat: _FakeChat(), personal: _FakePersonal());
    final links = await inbox.myLinks();
    expect(links.single.recipientId, 'bob');
    expect(links.single.url, 'https://bob-personal.supabase.co');
    final messages = await inbox.fetchMessages();
    expect(messages.single['sender_name'], 'Bob');
    expect(messages.single['ciphertext'], 'enc:v1:opaque');
  });

  test('sends opaque ciphertext to the recipient personal RPC', () async {
    late http.Request seen;
    final inbox = ChatPersonalInbox(
      chat: _FakeChat(),
      personal: _FakePersonal(),
      clientFactory: () => MockClient((req) async {
        seen = req;
        return http.Response('"msg-id"', 200);
      }),
    );
    await inbox.sendMessage(
      link: const ChatInboxLink(
        recipientId: 'bob',
        url: 'https://bob-personal.supabase.co/',
        anonKey: 'bob-anon-key-12345678901234567890',
        token: 'bob-token-0123456789abcdef0123456789',
      ),
      clientMessageId: 'client-1',
      ciphertext: 'enc:v1:secret',
    );
    expect(seen.url.toString(),
        'https://bob-personal.supabase.co/rest/v1/rpc/chat_inbox_send');
    expect(seen.headers['apikey'], 'bob-anon-key-12345678901234567890');
    expect(jsonDecode(seen.body), {
      'p_token': 'bob-token-0123456789abcdef0123456789',
      'p_client_message_id': 'client-1',
      'p_ciphertext': 'enc:v1:secret',
    });
  });

  test('refuses a non-https inbox URL before sending', () async {
    final inbox = ChatPersonalInbox(
        chat: _FakeChat(),
        personal: _FakePersonal(),
        clientFactory: () => throw StateError('must not send'));
    expect(
      () => inbox.sendMessage(
        link: const ChatInboxLink(
          recipientId: 'bob',
          url: 'http://bob-personal.supabase.co',
          anonKey: 'k',
          token: 't',
        ),
        clientMessageId: 'c',
        ciphertext: 'x',
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('revoke touches both personal grant and shared link', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final personal = _FakePersonal();
    final chat = _FakeChat(db);
    final inbox = ChatPersonalInbox(chat: chat, personal: personal);
    await inbox.revokeGrant('bob-chat-id');
    expect(personal.restCalls.single['path'], 'rpc/chat_inbox_revoke_grant');
    expect(chat.rpcCalls.single['name'], 'chat_inbox_revoke_link');
  });

  test('ensureFriendGrants publishes once and does not rotate on refresh',
      () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final personal = _FakePersonal();
    final chat = _FakeChat(db);
    final inbox = ChatPersonalInbox(chat: chat, personal: personal);
    expect(await inbox.ensureFriendGrants(), 1);
    expect(chat.rpcCalls.where((c) => c['name'] == 'chat_inbox_publish').length,
        1);
    expect(await inbox.ensureFriendGrants(), 0);
    expect(chat.rpcCalls.where((c) => c['name'] == 'chat_inbox_publish').length,
        1);
    // revoke clears the local flag, so a later refresh can issue a new link
    await inbox.revokeGrant('bob-chat-id');
    expect(await inbox.ensureFriendGrants(), 1);
  });

  test('links cached locally are used without asking the shared broker again',
      () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final chat = _FakeChat(db);
    final inbox = ChatPersonalInbox(chat: chat, personal: _FakePersonal());
    await inbox.refreshLinks();
    chat.rpcCalls.clear();
    final links = await inbox.linksForSending();
    expect(links.single.recipientId, 'bob');
    expect(links.single.token, 'bob-token-0123456789abcdef0123456789');
    expect(chat.rpcCalls, isEmpty);
  });
}
