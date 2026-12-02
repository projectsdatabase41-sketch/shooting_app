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

void main() {
  testWidgets('история тренировки только с пристрелкой не падает', (tester) async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final store = AppDataStore(db)..loadAll();
    final personalization = PersonalizationViewModel(db)..loadFromDb();

    const exercise = Exercise(
      id: 'ex1',
      name: 'ВП-60',
      targetFaceCode: 'rifle_10m',
      totalShots: 60,
      seriesSize: 10,
      series: [
        SeriesSpec(name: 'Пристрелка', shotCount: 5, counts: false),
        SeriesSpec(name: 'Серия 1', shotCount: 10),
      ],
    );
    final session = TrainingSession(
      id: 's1',
      exerciseId: 'ex1',
      targetFaceCode: 'rifle_10m',
      status: SessionStatus.finished,
      startedAt: DateTime.utc(2026, 12, 2, 8),
      finishedAt: DateTime.utc(2026, 12, 2, 8, 10),
      shots: [
        for (var i = 1; i <= 4; i++)
          Shot(
            id: 'sh$i',
            shotNumber: i,
            seriesNo: 1,
            xMm: 1.0 * i,
            yMm: -1.0,
            score: 10.0,
            counts: false,
            time: DateTime.utc(2026, 12, 2, 8, i),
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

    expect(tester.takeException(), isNull);
    expect(find.text('Пристрелка'), findsWidgets);
  });
}
