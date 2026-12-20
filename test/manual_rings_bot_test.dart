import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/finals/bot.dart';
import 'package:shooting_app/models/target_face.dart';

/// Отзыв 26 №18: ручная сложность — два кольца на мишени (кучности и
/// отрывов). Основная масса выстрелов — внутри кольца кучности, часть
/// уходит в отрывы, но не дальше кольца отрывов; чем больше кольцо отрывов
/// относительно кольца кучности, тем чаще отрывы.
void main() {
  const face = TargetFace.rifle10m;
  const stats = ShotStats(0, 0, 3, 3, 100);

  double radiusOf((double, double) p) => math.sqrt(p.$1 * p.$1 + p.$2 * p.$2);

  test('выстрелы в границах кольца отрывов, большинство — в кольце кучности', () {
    final bot = BotShooter(stats, BotDifficulty.manual, face, math.Random(7),
        manualGroupRadiusMm: 8, manualFlyerRadiusMm: 24);
    var insideGroup = 0;
    var maxR = 0.0;
    const n = 2000;
    for (var i = 0; i < n; i++) {
      final r = radiusOf(bot.shotPoint());
      if (r > maxR) maxR = r;
      if (r <= 8) insideGroup++;
    }
    expect(maxR, lessThanOrEqualTo(24.001), reason: 'дальше кольца отрывов не уходит');
    expect(insideGroup, greaterThan(n * 0.5), reason: 'большинство — кучные');
    expect(insideGroup, lessThan(n), reason: 'отрывы случаются');
  });

  test('больше кольцо отрывов относительно кучности — больше отрывов', () {
    int flyers(double flyerR) {
      final bot = BotShooter(stats, BotDifficulty.manual, face, math.Random(11),
          manualGroupRadiusMm: 10, manualFlyerRadiusMm: flyerR);
      var f = 0;
      for (var i = 0; i < 3000; i++) {
        if (radiusOf(bot.shotPoint()) > 10) f++;
      }
      return f;
    }

    expect(flyers(40), greaterThan(flyers(15)));
  });

  test('направление выстрелов разное (не только в одну сторону)', () {
    final bot = BotShooter(stats, BotDifficulty.manual, face, math.Random(5),
        manualGroupRadiusMm: 8, manualFlyerRadiusMm: 24);
    var right = 0, left = 0, up = 0, down = 0;
    for (var i = 0; i < 1000; i++) {
      final p = bot.shotPoint();
      if (p.$1 > 0) right++;
      if (p.$1 < 0) left++;
      if (p.$2 > 0) up++;
      if (p.$2 < 0) down++;
    }
    for (final c in [right, left, up, down]) {
      expect(c, greaterThan(300));
    }
  });
}
