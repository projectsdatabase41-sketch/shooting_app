import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/widgets/sql_metrics_card.dart';

void main() {
  testWidgets('SqlMetricsCard: без входа показывает сообщение и не падает',
      (tester) async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SqlMetricsCard(db: db))));
    expect(find.text('SQL-метрики (облако)'), findsOneWidget);
    await tester.tap(find.byTooltip('Запросить SQL-метрики'));
    await tester.pumpAndSettle();
    expect(find.text('Нужен вход в личную базу Supabase'), findsOneWidget);
  });
}
