import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/services/news_service.dart';

void main() {
  group('HTML из RSS → текст для карточки новости (отзыв 21)', () {
    test('теги убираются, текст остаётся', () {
      expect(
        NewsService.plainText('<p>Сборная <b>России</b> выиграла <a href="x">этап</a>.</p>'),
        'Сборная России выиграла этап.',
      );
    });

    test('сущности раскрываются, пробелы схлопываются', () {
      expect(
        NewsService.plainText('Цена&nbsp;— 100&nbsp;&laquo;руб&raquo; &amp; &#8364;5'),
        'Цена — 100 «руб» & €5',
      );
    });

    test('CDATA, комментарии и script/style не попадают в текст', () {
      expect(
        NewsService.plainText('<![CDATA[<p>Новость</p>]]><!-- ads --><script>alert(1)</script><style>.x{}</style>'),
        'Новость',
      );
    });

    test('оборванный тег на конце обрезанного summary не показывается кодом', () {
      expect(NewsService.plainText('Текст новости <a href="https://exa'), 'Текст новости');
    });
  });
}
