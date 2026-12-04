import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/models/series_spec.dart';

void main() {
  test('изготовка серии сохраняется в JSON и переживает копирование', () {
    const s = SeriesSpec(
        name: 'Лёжа', shotCount: 10, stance: 'prone');
    final back = SeriesSpec.fromJson(s.toJson());
    expect(back.stance, 'prone');
    expect(s.copyWith(stance: 'standing').stance, 'standing');
    expect(s.toJson()['stance'], 'prone');
  });
}
