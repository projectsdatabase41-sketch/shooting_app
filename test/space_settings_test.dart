import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/core/module/spaces.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/space_settings.dart';

void main() {
  test('пространство по умолчанию включено и выключается с сохранением', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    expect(SpaceSettings.isOn(db, AppSpace.shooting), isTrue);
    final before = SpaceSettings.revision.value;
    SpaceSettings.set(db, AppSpace.shooting, false);
    expect(SpaceSettings.isOn(db, AppSpace.shooting), isFalse);
    expect(SpaceSettings.revision.value, greaterThan(before));
    SpaceSettings.set(db, AppSpace.shooting, true);
    expect(SpaceSettings.isOn(db, AppSpace.shooting), isTrue);
    db.close();
  });
}
