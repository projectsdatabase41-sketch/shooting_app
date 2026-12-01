import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/core/module/module_gate.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/modules_settings.dart';

void main() {
  test('AlwaysOnGate разрешает любой модуль', () {
    const gate = AlwaysOnGate();
    for (final m in AppModule.values) {
      expect(gate.isEnabled(m), isTrue);
    }
  });

  test('DbModuleGate читает флаг из базы', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    ModulesSettings.ensureInitialized(db);
    ModulesSettings.set(db, AppModule.notes, false);
    ModulesSettings.set(db, AppModule.pdf, true);
    final gate = DbModuleGate(db);
    expect(gate.isEnabled(AppModule.notes), isFalse);
    expect(gate.isEnabled(AppModule.pdf), isTrue);
    db.close();
  });

  testWidgets('ModuleGuard: выключенный модуль показывает заглушку',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: ModuleGuard(
        module: AppModule.notes,
        gate: _OffGate(),
        child: Text('СОДЕРЖИМОЕ'),
      ),
    ));
    expect(find.text('СОДЕРЖИМОЕ'), findsNothing);
    expect(find.text('Модуль отключён'), findsOneWidget);
  });

  testWidgets('ModuleGuard: включённый модуль показывает содержимое',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: ModuleGuard(
        module: AppModule.notes,
        gate: AlwaysOnGate(),
        child: Text('СОДЕРЖИМОЕ'),
      ),
    ));
    expect(find.text('СОДЕРЖИМОЕ'), findsOneWidget);
  });
}

class _OffGate implements ModuleGate {
  const _OffGate();
  @override
  bool isEnabled(AppModule module) => false;
}
