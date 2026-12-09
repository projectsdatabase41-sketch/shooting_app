import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/fitness_template.dart';
import 'package:shooting_app/models/fitness_workout.dart';

void main() {
  test('шаблон сохраняет упражнения и тип', () {
    final t = FitnessTemplate(
      id: 't1',
      name: 'Ноги',
      activityType: FitnessActivityType.strength,
      exercises: const ['Присед', 'Выпад'],
      createdAt: DateTime(2026, 12, 9),
    );
    final back = FitnessTemplate.fromMap(t.toMap());
    expect(back.name, 'Ноги');
    expect(back.activityType, FitnessActivityType.strength);
    expect(back.exercises, ['Присед', 'Выпад']);
  });

  test('битый JSON упражнений не роняет шаблон', () {
    final back = FitnessTemplate.fromMap({
      'id': 'x',
      'name': 'Йога',
      'activity': 'stretch',
      'exercises': 'не json',
      'created_at': '2026-12-09T10:00:00.000Z',
    });
    expect(back.exercises, isEmpty);
    expect(back.activityType, FitnessActivityType.stretch);
  });
}
