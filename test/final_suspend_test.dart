import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/finals/bot.dart';
import 'package:shooting_app/finals/final_engine.dart';
import 'package:shooting_app/finals/final_run.dart';
import 'package:shooting_app/models/target_face.dart';

/// Отзыв 26 №3: «выйти из финала с возможностью продолжения — просто обрыв с
/// потерей результата такой себе вариант». Выход ставит финал на паузу и
/// кладёт контроллер в `suspendedFinals`; «Продолжить финал» возвращает его
/// с тем же счётом, временем и раундом.
FinalRunController _make() {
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
  );
}

void main() {
  setUp(suspendedFinals.clear);
  tearDown(suspendedFinals.clear);

  test('выход ставит финал на паузу, продолжение возвращает тот же ход', () {
    final c = _make();
    // Пристрелка → «Заряжай» → серия.
    c.skipSighting();
    while (c.phase != RunPhase.shooting) {
      c.tick();
    }
    c.submitUserShot(0, 0);
    c.tick();
    final shots = c.shots.length;
    final staged = c.staged.length;
    final round = c.roundIndex;
    final clock = c.clock;

    // «Выйти»: пауза без расхода лимита ISSF (как в _confirmLeave).
    final pausesBefore = c.pausesLeft;
    c.pause(counted: false, long: true);
    suspendedFinals[c.format.id] = SuspendedFinal(c, custom: false);
    for (var i = 0; i < 20; i++) {
      c.tick();
    }
    expect(c.roundSeconds, isNot(0));
    final roundSecondsAtSuspend = c.roundSeconds;
    expect(c.paused, isTrue, reason: 'на паузе время и боты стоят');
    expect(c.pausesLeft, pausesBefore, reason: 'выход не тратит лимит пауз');

    // «Продолжить финал»: тот же контроллер, с того же места.
    final s = suspendedFinals.remove(c.format.id)!;
    s.controller.resume();
    expect(s.controller.shots.length, shots);
    expect(s.controller.roundIndex, round);
    expect(s.controller.clock, clock);
    expect(s.controller.roundSeconds, roundSecondsAtSuspend);
    expect(s.controller.staged.length, staged, reason: 'отмеченный выстрел на месте');
    for (var i = 0; i < 5; i++) {
      s.controller.tick();
    }
    expect(s.controller.roundSeconds, roundSecondsAtSuspend + 5);
    expect(s.controller.shots.length, shots, reason: 'результат не потерян');
  });
}
