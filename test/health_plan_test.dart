import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/health_plan.dart';

void main() {
  test('план переживает toMap/fromMap и знает вид', () {
    final plan = HealthPlan(
      id: 'p1',
      kind: 'loss',
      start: DateTime(2026, 12, 1),
      end: DateTime(2027, 3, 1),
      target: 'минус 6 кг',
      createdAt: DateTime(2026, 12, 9),
    );
    final back = HealthPlan.fromMap(plan.toMap());
    expect(back.kind, 'loss');
    expect(back.kindTitle, 'Похудение');
    expect(back.target, 'минус 6 кг');
    expect(back.done, isFalse);
    expect(back.end, isNotNull);
  });

  test('отметка выполнения сохраняется', () {
    final back = HealthPlan.fromMap(HealthPlan(
      id: 'p2',
      kind: 'gain',
      start: DateTime(2026, 12, 1),
      done: true,
      createdAt: DateTime(2026, 12, 9),
    ).toMap());
    expect(back.done, isTrue);
  });

  test('результат теста: вид из списка и свободные значение/единица', () {
    final t = TestResult(
      id: 't1',
      kind: 'Планка',
      value: 95.5,
      unit: 'с',
      occurredAt: DateTime(2026, 12, 9),
      note: 'после разминки',
    );
    final back = TestResult.fromMap(t.toMap());
    expect(back.kind, 'Планка');
    expect(back.value, 95.5);
    expect(back.unit, 'с');
    expect(back.note, 'после разминки');
    expect(TestResult.kinds, contains('Подтягивания'));
    expect(TestResult.kinds, contains('Другое'));
  });
}
