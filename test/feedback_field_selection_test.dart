import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Отзыв 32 №6: «тыкаю в слово — выделяет весь текст». Проверяем, что
// TextField с теми же настройками, что в DemoFeedbackOverlay (autofocus,
// minLines 4, maxLines 8, maxLength 4000), по тапу ставит курсор
// (collapsed selection), а не выделяет всё.
void main() {
  testWidgets('тап в TextField ставит курсор, а не выделяет весь текст',
      (tester) async {
    final ctl = TextEditingController(
        text: 'первое слово второе слово третье слово и ещё немного текста');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AlertDialog(
          content: SingleChildScrollView(
            child: TextField(
              controller: ctl,
              autofocus: true,
              minLines: 4,
              maxLines: 8,
              maxLength: 4000,
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final field = find.byType(TextField);
    final rect = tester.getRect(field);
    // Тап по середине поля — примерно в середину текста.
    await tester.tapAt(Offset(rect.left + rect.width / 2, rect.top + 20));
    await tester.pump();

    final sel = ctl.selection;
    expect(sel.isCollapsed, isTrue,
        reason: 'тап должен ставить курсор (collapsed), а не выделять всё');
    expect(sel.baseOffset, greaterThan(0));
    expect(sel.baseOffset, lessThan(ctl.text.length));
    ctl.dispose();
  });
}
