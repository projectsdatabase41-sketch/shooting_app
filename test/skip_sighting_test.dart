import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/exercise.dart';
import 'package:shooting_app/models/series_spec.dart';
import 'package:shooting_app/models/target_face.dart';
import 'package:shooting_app/models/training_session.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/state/app_data_store.dart';
import 'package:shooting_app/state/target_view_model.dart';

/// Отзыв 27: «надо добавить кнопку чтобы пропускать пристрелку».
/// `TargetViewModel.skipSighting()` закрывает пристрелочную серию сразу —
/// следующие выстрелы идут в первую зачётную, а сделанные пристрелочные
/// остаются на мишени и не идут в зачёт.
Future<TargetViewModel> _vm({required Exercise ex}) async {
  final db = LocalDbService();
  await db.open(overridePath: ':memory:');
  final store = AppDataStore(db)..isAthlete = true;
  return TargetViewModel(
    store: store,
    session: const TrainingSession(id: 's', exerciseId: 'e', targetFaceCode: 'rifle_10m'),
    exercise: ex,
    face: TargetFace.rifle10m,
  )..start();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ex = Exercise(
    id: 'e',
    name: 'Тест',
    targetFaceCode: 'rifle_10m',
    totalShots: 4,
    seriesSize: 2,
    series: [
      SeriesSpec(name: 'Пристрелка', timeLimit: Duration(minutes: 15), counts: false),
      SeriesSpec(name: 'Серия 1', shotCount: 2),
      SeriesSpec(name: 'Серия 2', shotCount: 2),
    ],
  );

  test('пропуск пристрелки по времени: следующие выстрелы — зачётные', () async {
    final vm = await _vm(ex: ex);
    expect(vm.isSightingSeries, isTrue);
    vm.addShotAt(0, 0);
    vm.addShotAt(0, 0);
    expect(vm.session.shots.map((s) => s.counts), [false, false]);
    expect(vm.isSightingSeries, isTrue);

    vm.skipSighting();
    expect(vm.isSightingSeries, isFalse,
        reason: 'после пропуска текущая серия — первая зачётная');
    expect(vm.currentSeriesNo, 2);

    vm.addShotAt(0, 0);
    final last = vm.session.shots.last;
    expect(last.seriesNo, 2);
    expect(last.counts, isTrue, reason: 'выстрел после пропуска идёт в зачёт');
    // Пристрелочные выстрелы остались на мишени.
    expect(vm.session.shots.length, 3);
    vm.dispose();
  });

  test('пропуск пристрелки без выстрелов', () async {
    final vm = await _vm(ex: ex);
    expect(vm.isSightingSeries, isTrue);
    vm.skipSighting();
    expect(vm.isSightingSeries, isFalse);
    vm.addShotAt(0, 0);
    expect(vm.session.shots.single.counts, isTrue);
    expect(vm.session.shots.single.seriesNo, 2);
    vm.dispose();
  });
}
