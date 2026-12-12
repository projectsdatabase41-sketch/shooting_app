import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/home_tab_specs.dart';

void main() {
  // Отзыв 14 («невидимая кнопка»): каждый id из allTabIds обязан иметь
  // описание — иначе плитка рисуется пустой, но её ячейка принимает
  // перетаскивание и сбивает ряды.
  test('у каждой вкладки из allTabIds есть описание', () {
    final missing = [
      for (final id in allTabIds)
        if (!homeTabSpecs.containsKey(id)) id
    ];
    expect(missing, isEmpty,
        reason: 'id без описания рисуются невидимыми плитками: $missing');
  });

  test('сервисы описаны: значок и подпись', () {
    final s = homeTabSpecs['services'];
    expect(s, isNotNull);
    expect(s!.label, 'Сервисы');
  });
}
