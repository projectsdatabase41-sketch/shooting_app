import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/models/exercise.dart';

void main() {
  test('официальные упражнения ISSF защищены от правок', () {
    const issf = Exercise(
        id: 'i', name: 'ISSF: винтовка 300 м', targetFaceCode: 'rifle_50m', totalShots: 60, seriesSize: 10);
    const numbered = Exercise(
        id: 'n', name: '№ 8, пневматическая винтовка 10 м', targetFaceCode: 'rifle_10m', totalShots: 60, seriesSize: 10);
    const own = Exercise(
        id: 'o', name: 'Моя тренировка', targetFaceCode: 'rifle_10m', totalShots: 60, seriesSize: 10);
    expect(issf.isOfficial, isTrue);
    expect(numbered.isOfficial, isTrue);
    expect(own.isOfficial, isFalse);
  });
}
