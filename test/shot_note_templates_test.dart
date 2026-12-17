import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/services/local_db_service.dart';
import 'package:shooting_app/services/shot_note_templates.dart';

void main() {
  group('направление выстрела для шаблонов отзывов (отзыв 21)', () {
    test('выстрел справа → правее мишени', () {
      expect(ShotNoteTemplatesService.directionForShot(12, 1), 'right');
    });

    test('выстрел слева → левее мишени', () {
      expect(ShotNoteTemplatesService.directionForShot(-9, -2), 'left');
    });

    test('в «яблоке» направления нет', () {
      expect(ShotNoteTemplatesService.directionForShot(1, -2), '');
    });

    test('вертикальное отклонение, когда оно больше горизонтального', () {
      expect(ShotNoteTemplatesService.directionForShot(2, 15), 'up');
      expect(ShotNoteTemplatesService.directionForShot(-1, -15), 'down');
    });
  });

  group('шаблоны в базе: подбор под направление (отзыв 21)', () {
    test('вправо/влево — первыми идут фразы про стойку, кнопок не больше 10', () async {
      final db = LocalDbService();
      await db.open(overridePath: ':memory:');
      final svc = ShotNoteTemplatesService(db);
      final right = svc.suggestions(direction: 'right');
      expect(right.length, lessThanOrEqualTo(10));
      expect(right.first.text, 'Стою правее мишени');
      expect(right.first.direction, 'right');
      final left = svc.suggestions(direction: 'left');
      expect(left.first.text, 'Стою левее мишени');
      // Фраза «правее» не предлагается для левого выстрела.
      expect(left.any((t) => t.text == 'Стою правее мишени'), isFalse);
    });

    test('дубли не плодятся, частота использования поднимает шаблон выше', () async {
      final db = LocalDbService();
      await db.open(overridePath: ':memory:');
      final svc = ShotNoteTemplatesService(db);
      expect(svc.add(text: 'Плавнее нажим'), isFalse, reason: 'уже есть в стартовом наборе');
      expect(svc.add(text: 'Свой шаблон', direction: 'право'), isTrue);
      // «право» нормализуется в right — для правого выстрела шаблон в первой группе.
      expect(svc.list().any((t) => t.text == 'Свой шаблон' && t.direction == 'right'), isTrue);
      expect(svc.add(text: 'Свой шаблон'), isFalse);
      final tpl = svc.list().firstWhere((t) => t.text == 'Плавнее нажим');
      svc.registerUse(tpl.id);
      expect(svc.list().first.text, 'Плавнее нажим');
    });
  });
}
