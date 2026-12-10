import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/reminder.dart';

void main() {
  test('без дней — каждый день', () {
    const r = Reminder(id: 'x', title: 'Пора поесть', hour: 12, minute: 30);
    expect(r.daily, true);
    expect(r.daysLabel, 'каждый день');
    expect(r.scheduleDays, [1, 2, 3, 4, 5, 6, 7]);
  });

  test('выбранные дни: подпись и дни расписания по порядку', () {
    const r = Reminder(
        id: 'x', title: 'Зарядка', hour: 7, minute: 40, weekdays: {5, 1, 3});
    expect(r.daily, false);
    expect(r.daysLabel, 'Пн, Ср, Пт');
    expect(r.scheduleDays, [1, 3, 5]);
  });

  test('дни сохраняются в строку и читаются обратно', () {
    const r = Reminder(
        id: 'x', title: 'Зарядка', hour: 7, minute: 40, weekdays: {2, 7});
    expect(r.toMap()['weekdays'], '2,7');
    final back = Reminder.fromMap(r.toMap());
    expect(back.weekdays, {2, 7});
    expect(back.enabled, true);
  });

  test('мусор в днях не ломает чтение: берём только 1–7', () {
    expect(Reminder.parseWeekdays('1, 9, abc, 7,0,-2'), {1, 7});
    expect(Reminder.parseWeekdays(null), isEmpty);
    expect(Reminder.parseWeekdays(''), isEmpty);
  });

  test('ежедневное напоминание не пишет пустой строки в базу', () {
    const r = Reminder(id: 'x', title: 'Пора поесть', hour: 12, minute: 30);
    expect(r.toMap()['weekdays'], isNull);
  });
}
