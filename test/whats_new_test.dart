import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/whats_new.dart';

void main() {
  test('«Что нового» показывается только на новую версию', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    expect(WhatsNew.needsShow(null, ''), isFalse); // тестовая сборка
    expect(WhatsNew.needsShow(null, '0.7'), isTrue);
    WhatsNew.markSeen(db, '0.7');
    expect(WhatsNew.seenVersion(db), '0.7');
    expect(WhatsNew.needsShow('0.7', '0.7'), isFalse);
    expect(WhatsNew.needsShow('0.7', '0.8'), isTrue);
    db.close();
  });
}
