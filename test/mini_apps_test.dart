import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/features/miniapps/mini_app_models.dart';

void main() {
  test('мини-приложение переживает JSON-сериализацию', () {
    const app = MiniApp(id: 'm1', name: 'Тренировка', blocks: [
      MiniBlock(type: MiniBlockType.heading, text: 'Разминка'),
      MiniBlock(type: MiniBlockType.timer, seconds: 90),
      MiniBlock(type: MiniBlockType.checklist, items: ['Дыхание', 'Изготовка']),
      MiniBlock(type: MiniBlockType.button, text: 'Открыть', tabId: 'exercises'),
    ]);
    final restored = MiniApp.decodeList(MiniApp.encodeList([app]));
    expect(restored, hasLength(1));
    expect(restored.first.name, 'Тренировка');
    expect(restored.first.blocks, hasLength(4));
    expect(restored.first.blocks[1].seconds, 90);
    expect(restored.first.blocks[2].items, ['Дыхание', 'Изготовка']);
  });
}
