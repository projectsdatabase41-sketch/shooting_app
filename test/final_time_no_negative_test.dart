import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/finals/bot.dart';
import 'package:shooting_app/finals/final_engine.dart';
import 'package:shooting_app/finals/final_run.dart';
import 'package:shooting_app/models/target_face.dart';

/// Отзыв 26: «Время уходит в минус».
///
/// Раньше в ручном режиме (тренер ведёт финал) `tick()` продолжал вычитать
/// секунды пристрелки и «Заряжай», пока команда не подана, и таймер уходил
/// в минус. Теперь в ручном режиме время этих фаз стоит, а показания на
/// экранах дополнительно ограничены снизу нулём.
FinalRunController _make({required bool manual}) {
  const format = FinalFormat.airRifle10m;
  final face = TargetFace.byCode(format.faceCode);
  const stats = ShotStats(0.5, -0.5, 3.0, 3.0, 100);
  final competitors = [
    FinalCompetitor('me', 'Я', isUser: true),
    for (var i = 1; i <= 7; i++) FinalCompetitor('b$i', 'Бот $i'),
  ];
  return FinalRunController(
    format: format,
    face: face,
    engine: FinalEngine(format, competitors),
    userId: 'me',
    bots: {
      for (var i = 1; i <= 7; i++)
        'b$i': BotShooter(stats, BotDifficulty.medium, face, math.Random(i)),
    },
    rng: math.Random(1),
    manual: manual,
  );
}

void main() {
  test('ручной режим: пристрелка ждёт тренера и не уходит в минус', () {
    final c = _make(manual: true);
    expect(c.phase, RunPhase.sighting);
    expect(c.secondsLeft, 300);
    for (var i = 0; i < 400; i++) {
      c.tick();
    }
    expect(c.phase, RunPhase.sighting);
    expect(c.secondsLeft, 300, reason: 'время стоит, пока не нажато «Далее»');

    c.advance(); // «Заряжай» (5 с)
    expect(c.phase, RunPhase.loading);
    final left = c.secondsLeft;
    for (var i = 0; i < 30; i++) {
      c.tick();
    }
    expect(c.phase, RunPhase.loading);
    expect(c.secondsLeft, left);
    expect(c.secondsLeft, greaterThanOrEqualTo(0));
  });

  test('ручной режим: «Старт» запускает раунд, время раунда не отрицательное', () {
    final c = _make(manual: true);
    c.advance(); // → Заряжай
    c.advance(); // → Старт
    expect(c.phase, RunPhase.shooting);
    for (var i = 0; i < 400; i++) {
      c.tick();
    }
    expect(c.roundSeconds, greaterThan(0));
    expect(c.roundLimit - c.roundSeconds, greaterThanOrEqualTo(0));
  });

  test('авторежим: пристрелка сменяется «Заряжай» ровно на нуле', () {
    final c = _make(manual: false);
    for (var i = 0; i < 299; i++) {
      c.tick();
    }
    expect(c.phase, RunPhase.sighting);
    expect(c.secondsLeft, 1);
    c.tick();
    expect(c.phase, RunPhase.loading);
    // 60 с после пристрелки + 5 с «Заряжай» — отсчёт начинается со следующего тика.
    expect(c.secondsLeft, 65);
    expect(c.secondsLeft, greaterThanOrEqualTo(0));
  });
}
