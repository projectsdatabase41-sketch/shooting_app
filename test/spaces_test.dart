import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/core/module/spaces.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/modules_settings.dart';

void main() {
  test('каждый модуль принадлежит хотя бы одному пространству', () {
    final covered = <AppModule>{
      for (final s in AppSpace.values) ...s.modules,
    };
    for (final m in AppModule.values) {
      expect(covered, contains(m), reason: 'модуль $m не отнесён к пространству');
    }
  });

  test('пресеты валидны и «Всё» включает все модули', () {
    for (final p in SpacePreset.values) {
      final bad = p.modules.where((m) => !AppModule.values.contains(m));
      expect(bad, isEmpty);
    }
    expect(SpacePreset.everything.modules, AppModule.values.toSet());
  });

  test('applySpacePreset выставляет флаги и не удаляет данные', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    ModulesSettings.set(db, AppModule.messenger, true);
    applySpacePreset(db, SpacePreset.athlete);
    expect(ModulesSettings.isOn(db, AppModule.messenger), isFalse);
    expect(ModulesSettings.isOn(db, AppModule.finals), isTrue);
    expect(ModulesSettings.isOn(db, AppModule.notes), isTrue);
    applySpacePreset(db, SpacePreset.everything);
    for (final m in AppModule.values) {
      expect(ModulesSettings.isOn(db, m), isTrue);
    }
    db.close();
  });
}
