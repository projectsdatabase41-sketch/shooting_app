import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/services/whats_new.dart';

void main() {
  // Отзыв 15: «часто вижу новым одно и то же» — показываем только записи
  // текущей версии, а не весь старый список.
  test('пункты привязаны к версии', () {
    expect(WhatsNew.itemsFor('0.2.0'), isNotEmpty);
    expect(WhatsNew.itemsFor('9.9.9'), isEmpty);
    expect(WhatsNew.items, isEmpty, reason: 'общий список больше не показываем');
  });

  test('показываем только при смене версии', () {
    expect(WhatsNew.needsShow('0.2.0', '0.2.0'), isFalse);
    expect(WhatsNew.needsShow('0.2.0', '0.3.0'), isTrue);
    expect(WhatsNew.needsShow(null, '0.3.0'), isTrue);
    expect(WhatsNew.needsShow('0.3.0', ''), isFalse);
  });
}
