import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/fitness_workout.dart';

FitnessWorkout w({
  required DateTime at,
  int sets = 3,
  int reps = 10,
  double weight = 50,
}) =>
    FitnessWorkout(
      id: 'id-${at.millisecondsSinceEpoch}',
      occurredAt: at,
      title: 'Присед',
      sets: sets,
      reps: reps,
      weightKg: weight,
    );

void main() {
  test('объём = подходы × повторы × вес', () {
    final x = w(at: DateTime(2026, 12, 1), sets: 4, reps: 8, weight: 60);
    expect(x.volumeKg, 4 * 8 * 60);
  });

  test('недельный итог считает только записи с даты и не берёт будущее-до', () {
    final from = DateTime(2026, 12, 2);
    final list = [
      w(at: DateTime(2026, 12, 1), sets: 3, reps: 10, weight: 50), // до
      w(at: DateTime(2026, 12, 2), sets: 4, reps: 10, weight: 50), // на границе
      w(at: DateTime(2026, 12, 8), sets: 2, reps: 5, weight: 100), // после
    ];
    final s = FitnessWeekSummary.of(list, from: from);
    expect(s.workouts, 2);
    expect(s.sets, 6);
    expect(s.volumeKg, 4 * 10 * 50 + 2 * 5 * 100);
  });

  test('пустой список даёт нулевой итог', () {
    final s = FitnessWeekSummary.of(const [], from: DateTime(2026, 12, 1));
    expect(s.workouts, 0);
    expect(s.sets, 0);
    expect(s.volumeKg, 0);
  });

  test('toMap/fromMap сохраняют поля', () {
    final x = FitnessWorkout(
      id: 'a',
      occurredAt: DateTime(2026, 12, 5, 18, 30),
      title: 'Жим',
      sets: 3,
      reps: 12,
      weightKg: 40.5,
      rpe: 8,
      note: 'легко',
    );
    final y = FitnessWorkout.fromMap(x.toMap());
    expect(y.id, 'a');
    expect(y.title, 'Жим');
    expect(y.sets, 3);
    expect(y.reps, 12);
    expect(y.weightKg, 40.5);
    expect(y.rpe, 8);
    expect(y.note, 'легко');
  });
}
