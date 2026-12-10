import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/finals/logic/cheers.dart';
import 'package:shooting_app/features/finals/widgets/audience_ribbon.dart';
import 'package:shooting_app/features/finals/widgets/cheer_overlay.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: Stack(children: [child])));

void main() {
  testWidgets('реакция всплывает поверх табло и гаснет', (tester) async {
    final feed = CheerFeed();
    await tester.pumpWidget(_host(CheerOverlay(feed: feed)));
    await tester.pump();
    expect(find.text('👏'), findsNothing);

    feed.add('Аня', 'clap');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('👏'), findsOneWidget);
    expect(find.text('Аня'), findsOneWidget);

    // Анимация короткая (2,6 с): спустя время эмодзи с экрана уходит.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('👏'), findsNothing);
  });

  testWidgets('оверлей не перехватывает нажатия — кнопка под ним нажимается',
      (tester) async {
    final feed = CheerFeed();
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(children: [
          Center(
            child: ElevatedButton(
                onPressed: () => taps++, child: const Text('мишень')),
          ),
          Positioned.fill(child: CheerOverlay(feed: feed)),
        ]),
      ),
    ));
    feed.add('Борис', 'fire');
    await tester.pump();
    await tester.tap(find.text('мишень'));
    expect(taps, 1);
    // Дать анимации и таймеру жизни реакции закончиться, иначе тест падает
    // на незавершённом таймере (жизнь реакции — 4 с).
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('лента показывает последние сообщения и отправляет набранное',
      (tester) async {
    final feed = AudienceFeed();
    final sent = <String>[];
    await tester.pumpWidget(_host(AudienceRibbon(feed: feed, onSend: sent.add)));

    feed.add('Аня', 'первое');
    feed.add('Борис', 'второе');
    await tester.pump();
    expect(find.textContaining('первое'), findsOneWidget);
    expect(find.textContaining('второе'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '  как дела  ');
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    expect(sent, ['как дела']);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
  });

  testWidgets('без onSend лента только для чтения: поля ввода нет', (tester) async {
    final feed = AudienceFeed()..add('Судья', 'внимание');
    await tester.pumpWidget(_host(AudienceRibbon(feed: feed)));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('внимание'), findsOneWidget);
  });
}
