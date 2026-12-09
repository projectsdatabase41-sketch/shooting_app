import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/self_report.dart';

void main() {
  SelfReport r(DateTime d, {int mood = 3}) => SelfReport(
        id: SelfReport.dayKey(d),
        date: d,
        mood: mood,
        energy: 3,
        sleep: 3,
        stress: 3,
        pain: 3,
        appetite: 3,
        focus: 3,
        updatedAt: d,
      );

  test('ключ дня без времени и в локали', () {
    expect(SelfReport.dayKey(DateTime(2026, 1, 5, 23, 59)), '2026-01-05');
    expect(SelfReport.dayKey(DateTime(2026, 12, 9)), '2026-12-09');
  });

  test('средние считаются только по дням периода и знают n', () {
    final now = DateTime(2026, 12, 9);
    final reports = [
      r(now, mood: 5),
      r(now.subtract(const Duration(days: 1)), mood: 3),
      r(now.subtract(const Duration(days: 20)), mood: 1),
    ];
    final avg = SelfReportAverages.of(reports,
        from: now.subtract(const Duration(days: 6)));
    expect(avg.days, 2);
    expect(avg.byScale['mood'], closeTo(4.0, 0.001));
  });

  test('пустой период даёт n = 0 и не делит на ноль', () {
    final avg = SelfReportAverages.of(const [],
        from: DateTime(2026, 12, 1));
    expect(avg.days, 0);
    expect(avg.overall, 0);
  });

  test('toMap/fromMap сохраняют шкалы и заметку', () {
    final back = SelfReport.fromMap({
      'id': 'sr1',
      'day': '2026-12-09',
      'mood': 4,
      'energy': 2,
      'sleep': 5,
      'stress': 1,
      'pain': 3,
      'appetite': 4,
      'focus': 3,
      'note': 'после тренировки',
      'updated_at': '2026-12-09T10:00:00.000Z',
    });
    expect(back.mood, 4);
    expect(back.sleep, 5);
    expect(back.note, 'после тренировки');
    expect(back.values.length, 7);
  });
}
