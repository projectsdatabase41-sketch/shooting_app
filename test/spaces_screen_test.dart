import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:shooting_app/core/module/spaces.dart';
import 'package:shooting_app/screens/spaces_screen.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/modules_settings.dart';
import 'package:shooting_app/state/app_data_store.dart';

void main() {
  testWidgets('Пространства: карточки, пресеты и выключение модуля', (tester) async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = AppDataStore(db)..loadAll();
    ModulesSettings.set(db, AppModule.messenger, true);

    await tester.pumpWidget(ChangeNotifierProvider<AppDataStore>.value(
      value: store,
      child: const MaterialApp(home: SpacesScreen()),
    ));
    await tester.pump();

    expect(find.text('Пространства'), findsOneWidget);
    expect(find.text('Стрельба'), findsOneWidget);
    expect(find.text('Общение'), findsOneWidget);
    expect(find.text('ИИ'), findsOneWidget);
    // Пресет «Спортсмен» выключает мессенджер.
    await tester.tap(find.text('Спортсмен'));
    await tester.pump();
    expect(ModulesSettings.isOn(db, AppModule.messenger), isFalse);
    expect(ModulesSettings.isOn(db, AppModule.notes), isTrue);

    await tester.scrollUntilVisible(find.text('Знания'), 300);
    expect(find.text('Знания'), findsOneWidget);
    db.close();
  });
}
