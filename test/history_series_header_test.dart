import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:shooting_app/models/exercise.dart';
import 'package:shooting_app/models/series_spec.dart';
import 'package:shooting_app/models/shot.dart';
import 'package:shooting_app/models/training_session.dart';
import 'package:shooting_app/screens/exercise_history_detail_screen.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/state/app_data_store.dart';
import 'package:shooting_app/state/personalization_view_model.dart';

/// Отзыв 29: в широкой истории тренировки панель «как SIUS» показывала
/// «Серия 7 из 7» (6 зачётных + пристрелка), а список сумм серий — одной
/// строкой с многоточием, из-за чего 6-я серия уходила за край экрана.
void main() {
  testWidgets('отзыв 29: «Серия 6 из 6» без пристрелки и все суммы серий видны',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = AppDataStore(db)..loadAll();
    final personalization = PersonalizationViewModel(db)..loadFromDb();

    final exercise = Exercise(
      id: 'ex1',
      name: 'пробная',
      targetFaceCode: 'rifle_10m',
      totalShots: 30,
      seriesSize: 5,
      series: [
        const SeriesSpec(name: 'Пристрелка', shotCount: 5, counts: false),
        for (var s = 0; s < 6; s++) const SeriesSpec(name: 'Серия', shotCount: 5),
      ],
    );
    final session = TrainingSession(
      id: 's1',
      exerciseId: 'ex1',
      targetFaceCode: 'rifle_10m',
      status: SessionStatus.finished,
      startedAt: DateTime.utc(2026, 12, 20, 8),
      finishedAt: DateTime.utc(2026, 12, 20, 8, 30),
      shots: [
        // Пристрелка первой серией (сохранённый seriesNo = 1) — как в жизни.
        for (var i = 1; i <= 5; i++)
          Shot(
            id: 'p$i',
            shotNumber: i,
            seriesNo: 1,
            xMm: 2.4,
            yMm: 0.0,
            score: 9.9,
            counts: false,
            time: DateTime.utc(2026, 12, 20, 8, i),
          ),
        // Шесть зачётных серий по 5; сохранённые номера 2..7 (с пристрелкой).
        for (var s = 0; s < 6; s++)
          for (var i = 0; i < 5; i++)
            Shot(
              id: 'c${s}_$i',
              shotNumber: 6 + s * 5 + i,
              seriesNo: s + 2,
              xMm: 2.4,
              yMm: 0.0,
              score: 10.0,
              time: DateTime.utc(2026, 12, 20, 8, 10 + s * 5 + i),
            ),
      ],
    );

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppDataStore>.value(value: store),
        ChangeNotifierProvider<PersonalizationViewModel>.value(value: personalization),
      ],
      child: MaterialApp(
        home: ExerciseHistoryDetailScreen(session: session, exercise: exercise),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    // На этом стенде шрифт Ahem выше настоящего — легенда «СТП и кучность»
    // в фиксированной карточке 240 px может дать overflow, к делу не относится.
    tester.takeException();
    // Заголовок панели «как SIUS»: 6 зачётных серий, а не 7 с пристрелкой.
    expect(find.text('Серия 6 из 6'), findsOneWidget);
    expect(find.textContaining('из 7'), findsNothing);
    // Суммы всех шести серий видны (раньше одна строка с ellipsis обрезала хвост).
    expect(find.text('50.0-0x'), findsNWidgets(6));
    // Номера серий в разделителях — зачётные 1..6.
    expect(find.text('Серия 6'), findsWidgets);
    expect(find.text('Серия 7'), findsNothing);
  });
}
