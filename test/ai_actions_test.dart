import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/services/ai_actions.dart';
import 'package:shooting_app/services/local_db_service.dart';

void main() {
  test('права ИИ: подтверждение, PIN и гостевые ограничения', () {
    expect(AiActionGate.requiresConfirm(AiAction.chart), isFalse);
    expect(AiActionGate.requiresConfirm(AiAction.exercise), isTrue);
    expect(AiActionGate.requiresPin(AiAction.moduleToggle), isTrue);
    expect(AiActionGate.requiresPin(AiAction.note), isFalse);
    expect(AiActionGate.guestAllowed(AiAction.moduleToggle), isFalse);
    expect(AiActionGate.guestAllowed(AiAction.note), isTrue);
  });

  test('журнал действий ИИ хранит подтверждённые записи', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    AiAuditLog.record(db, AiAction.appearance,
        payload: {'hue': 200}, confirmed: true);
    final log = AiAuditLog.read(db);
    expect(log, hasLength(1));
    expect(log.first['action'], 'appearance');
    expect(log.first['confirmed'], isTrue);
    expect((log.first['payload'] as Map)['hue'], 200);
    AiAuditLog.clear(db);
    expect(AiAuditLog.read(db), isEmpty);
    db.close();
  });
}
