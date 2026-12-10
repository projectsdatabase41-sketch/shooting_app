import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/finals/logic/cheers.dart';

void main() {
  group('лента зрителей', () {
    test('пустое и пробелы не отправляются, текст схлопывается', () {
      expect(AudienceFeed.clean('   '), isNull);
      expect(AudienceFeed.clean('\n\t'), isNull);
      expect(AudienceFeed.clean('  привет   всем '), 'привет всем');
    });

    test('длинный текст обрезается до предела', () {
      final long = 'я' * 500;
      final clean = AudienceFeed.clean(long)!;
      expect(clean.length, AudienceFeed.maxText);
    });

    test('в ленте видно только последние три сообщения', () {
      final feed = AudienceFeed();
      for (var i = 0; i < 6; i++) {
        feed.add('Аня', 'сообщение $i');
      }
      expect(feed.items.length, 6);
      expect(feed.last.map((m) => m.text).toList(),
          ['сообщение 3', 'сообщение 4', 'сообщение 5']);
    });

    test('старое сообщение уходит из ленты по времени', () async {
      final feed = AudienceFeed(lifetime: const Duration(milliseconds: 40));
      feed.add('Борис', 'давно');
      expect(feed.last.length, 1);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      feed.prune();
      expect(feed.last, isEmpty);
    });

    test('длинное имя автора подрезается, история не растёт бесконечно', () {
      final feed = AudienceFeed(maxItems: 3);
      for (var i = 0; i < 10; i++) {
        feed.add('ОченьДлинноеИмяСпортсменаИзТира', 'ясно $i');
      }
      expect(feed.items.length, 3);
      expect(feed.items.last.name.length, 24);
    });
  });

  group('смайлики', () {
    test('неизвестный вид реакции игнорируется', () {
      final feed = CheerFeed();
      feed.add('Аня', 'nonsense');
      expect(feed.items, isEmpty);
      expect(feed.revision, 0);
    });

    test('новая реакция поднимает revision — оверлей отличает новое событие', () {
      final feed = CheerFeed();
      feed.add('Аня', 'clap');
      expect(feed.revision, 1);
      feed.add('Борис', 'fire');
      expect(feed.revision, 2);
      expect(feed.items.last.kind, 'fire');
    });
  });
}
