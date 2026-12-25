import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/home_pc/home_pc_data.dart';
import 'package:shooting_app/features/home_pc/home_pc_realtime.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/supabase_auth_service.dart';

void main() {
  test('HomePc: разбор строк, статусы и код подключения', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    db.db.execute(
      "INSERT INTO project_settings (id, supabase_url, supabase_anon_key) "
      "VALUES (1, 'https://example.supabase.co', 'anon-key') "
      'ON CONFLICT(id) DO UPDATE SET supabase_url = excluded.supabase_url, '
      'supabase_anon_key = excluded.supabase_anon_key',
    );
    final cloud = HomePcCloud(SupabaseAuthService(db));
    final blob = cloud.connectionCode('123456');
    final decoded =
        jsonDecode(utf8.decode(base64Url.decode(blob))) as Map<String, dynamic>;
    expect(decoded['v'], 1);
    expect(decoded['u'], 'https://example.supabase.co');
    expect(decoded['a'], 'anon-key');
    expect(decoded['c'], '123456');

    // Хост: свежий last_seen_at — на связи; старый — нет.
    final online = HomePcHost.fromRow({
      'id': 'h1',
      'name': 'PC',
      'paired_at': '2026-12-22T10:00:00Z',
      'last_seen_at': DateTime.now().toUtc().toIso8601String(),
    });
    expect(online.paired, isTrue);
    expect(online.online, isTrue);
    final offline = HomePcHost.fromRow({
      'id': 'h2',
      'name': 'PC',
      'paired_at': '2026-12-21T10:00:00Z',
      'last_seen_at': '2020-01-01T00:00:00Z',
    });
    expect(offline.paired, isTrue);
    expect(offline.online, isFalse);
    final waiting = HomePcHost.fromRow({'id': 'h3', 'name': 'PC'});
    expect(waiting.paired, isFalse);
    expect(waiting.online, isFalse);

    final chat = HomePcChat.fromRow({
      'id': 'c',
      'host_id': 'h1',
      'title': '',
      'updated_at': '2026-12-22T10:00:00Z',
    });
    expect(chat.displayTitle, 'Новый чат');

    final user = HomePcMessage.fromRow({
      'id': 'u',
      'chat_id': 'c',
      'role': 'user',
      'content': 'hi',
      'status': 'pending',
      'trace': '[]',
    });
    expect(user.isUser, isTrue);
    expect(user.pending, isTrue);
    expect(user.trace, isEmpty);

    final reply = HomePcMessage.fromRow({
      'id': 'm',
      'chat_id': 'c',
      'role': 'assistant',
      'content': 'ok',
      'status': 'done',
      'trace': [
        {'name': 'calculator', 'args': '1+1', 'result': '2', 'ms': 3}
      ],
      'error': false,
      'created_at': '2026-12-22T10:00:00Z',
    });
    expect(reply.isUser, isFalse);
    expect(reply.trace.single['name'], 'calculator');
    expect(reply.error, isFalse);

    final failed = HomePcMessage.fromRow({
      'id': 'm2',
      'chat_id': 'c',
      'role': 'assistant',
      'content': 'AI is turned off',
      'status': 'done',
      'error': true,
    });
    expect(failed.error, isTrue);
    db.close();
  });

  test('HomePcProgress: разбор progress и подпись времени', () {
    final p = HomePcProgress.fromPayload({
      'chat_id': 'c1',
      'message_id': 'm1',
      'action': 'pwsh: смотрю файлы',
      'elapsed_s': 12,
      'stopping': false,
    }, chatId: 'c1');
    expect(p, isNotNull);
    expect(p!.messageId, 'm1');
    expect(p.action, 'pwsh: смотрю файлы');
    expect(p.elapsedSeconds, 12);
    expect(p.stopping, isFalse);
    expect(p.elapsedLabel, '12 с');

    // stopping бывает строкой/числом, elapsed — строкой.
    final stopping = HomePcProgress.fromPayload({
      'chat_id': 'c1',
      'message_id': 'm2',
      'action': '',
      'elapsed_s': '125',
      'stopping': 'true',
    }, chatId: 'c1');
    expect(stopping!.stopping, isTrue);
    expect(stopping.elapsedSeconds, 125);
    expect(stopping.elapsedLabel, '2 мин 5 с');

    // Чужой чат и событие без message_id игнорируются.
    expect(
        HomePcProgress.fromPayload({
          'chat_id': 'other',
          'message_id': 'm1',
          'action': 'x',
          'elapsed_s': 1,
        }, chatId: 'c1'),
        isNull);
    expect(
        HomePcProgress.fromPayload({
          'chat_id': 'c1',
          'action': 'x',
        }, chatId: 'c1'),
        isNull);
  });
}
