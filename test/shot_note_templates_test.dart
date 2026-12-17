import 'package:flutter_test/flutter_test.dart';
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
}
