import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shooting_app/models/exercise.dart';
import 'package:shooting_app/models/shot.dart';
import 'package:shooting_app/models/target_face.dart';
import 'package:shooting_app/models/training_session.dart';
import 'package:shooting_app/screens/history_report_screen.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/state/app_data_store.dart';
import 'package:shooting_app/state/personalization_view_model.dart';

/// Сторож отзыва 24.12: кнопка «Сохранить PDF» в отчёте падала с
/// «type 'int' is not a subtype of type 'double' of 'initialValue'»,
/// потому что _pdf(layout) был dynamic и fold<double> получал int-seed и
/// dynamic-замыкание.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PDF отчёта по тренировке собирается и уходит в печать',
      (tester) async {
    const channel = MethodChannel('net.nfet.printing');
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'sharePdf') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        expect((args['doc'] as Uint8List).isNotEmpty, true);
      }
      return 1;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = AppDataStore(db)..loadAll();
    final pvm = PersonalizationViewModel(db);

    final session = TrainingSession(
      id: 's1',
      exerciseId: 'e1',
      targetFaceCode: 'rifle_10m',
      startedAt: DateTime(2026, 12, 24, 12, 0),
      shots: [
        for (var i = 1; i <= 10; i++)
          Shot(
            id: 'sh$i',
            shotNumber: i,
            seriesNo: 1,
            xMm: i * 0.1,
            yMm: 0.5,
            score: 9.5,
            time: DateTime(2026, 12, 24, 12, i),
          ),
      ],
    );
    final exercise = Exercise(
      id: 'e1',
      name: 'Тест ПП-1',
      targetFaceCode: 'rifle_10m',
      totalShots: 10,
      seriesSize: 10,
    );
    final face = TargetFace.byCode('rifle_10m');

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppDataStore>.value(value: store),
        ChangeNotifierProvider<PersonalizationViewModel>.value(value: pvm),
      ],
      child: MaterialApp(
        home: HistoryReportScreen(
            session: session, exercise: exercise, face: face),
      ),
    ));
    await tester.pumpAndSettle();
    final pdfIcon = find.byIcon(Icons.picture_as_pdf_outlined);
    expect(pdfIcon, findsOneWidget);
    // Отзыв 35: кнопка в шапке — скачивание, отправка PDF — в меню экспорта.
    await tester.tap(find.byIcon(Icons.ios_share_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отправить PDF'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    final snack = tester
        .widgetList<SnackBar>(find.byType(SnackBar))
        .map((s) => s.content)
        .whereType<Text>()
        .map((t) => t.data ?? '')
        .where((s) => s.contains('PDF'))
        .toList();
    expect(snack, isEmpty, reason: 'PDF не должен показывать ошибку');
    expect(calls.contains('sharePdf'), true);
  });
}
