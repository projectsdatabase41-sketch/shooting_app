import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/reminder.dart';

void main() {
  test('время форматируется с ведущими нулями', () {
    expect(
        const Reminder(id: 'r', title: 'Еда', hour: 9, minute: 5).time, '09:05');
    expect(
        const Reminder(id: 'r', title: 'Сон', hour: 23, minute: 0).time,
        '23:00');
  });

  test('toMap/fromMap сохраняют включённость', () {
    const r = Reminder(id: 'r1', title: 'Зарядка', hour: 7, minute: 30, enabled: false);
    final back = Reminder.fromMap(r.toMap());
    expect(back.title, 'Зарядка');
    expect(back.hour, 7);
    expect(back.minute, 30);
    expect(back.enabled, isFalse);
  });
}
