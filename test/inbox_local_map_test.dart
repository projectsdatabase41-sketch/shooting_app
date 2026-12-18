import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/services/inbox_service.dart';
import 'package:shooting_app/services/local_db_service.dart';

void main() {
  test('InboxLocalMap: связка localId ↔ inboxId, пометка удаления и очередь', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    InboxLocalMap.put(db, 'in_1', '11111111-1111-1111-1111-111111111111');
    InboxLocalMap.put(db, 'in_2', '22222222-2222-2222-2222-222222222222');
    expect(InboxLocalMap.inboxIdFor(db, 'in_1'),
        '11111111-1111-1111-1111-111111111111');
    expect(InboxLocalMap.localIdFor(db, '22222222-2222-2222-2222-222222222222'),
        'in_2');
    expect(InboxLocalMap.inboxIdFor(db, 'нет'), isNull);
    expect(InboxLocalMap.pendingDeletes(db), isEmpty);

    InboxLocalMap.markDeleted(db, 'in_1');
    expect(InboxLocalMap.pendingDeletes(db),
        ['11111111-1111-1111-1111-111111111111']);
    expect(InboxLocalMap.inboxIdFor(db, 'in_1'), isNull);
    // Повторная пометка того же id не дублирует очередь.
    InboxLocalMap.put(db, 'in_1', '11111111-1111-1111-1111-111111111111');
    InboxLocalMap.markDeleted(db, 'in_1');
    expect(InboxLocalMap.pendingDeletes(db), hasLength(1));
    db.close();
  });

  test('inboxMimeOfName: частые типы файлов', () {
    expect(inboxMimeOfName('photo.JPG'), 'image/jpeg');
    expect(inboxMimeOfName('договор.pdf'), 'application/pdf');
    expect(inboxMimeOfName('audio.m4a'), 'audio/mp4');
    expect(inboxMimeOfName('неизвестное.zzz'), 'application/octet-stream');
  });
}
