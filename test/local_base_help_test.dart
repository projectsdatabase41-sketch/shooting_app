import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/screens/local_base_help_screen.dart';

void main() {
  testWidgets('local base help screen shows the connection steps',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LocalBaseHelpScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Локальная база на ПК'), findsOneWidget);
    expect(find.text('1. Что нужно на ПК'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('5. Подключить приложение'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('5. Подключить приложение'), findsOneWidget);
    expect(find.textContaining('supabase status'), findsWidgets);
    expect(find.textContaining('192.168.1.10'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Не открывайте порт'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Не открывайте порт'), findsOneWidget);
  });
}
