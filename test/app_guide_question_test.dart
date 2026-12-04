import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/logic/ai_context.dart';

void main() {
  test('APP GUIDE не ловит стрелковые слова по подстроке', () {
    expect(AiContext.isAppQuestion('дисквалификация на 50 м'), isFalse);
    expect(AiContext.isAppQuestion('спин в плече'), isFalse);
    expect(AiContext.isAppQuestion('базовый курс стрельбы'), isFalse);
    expect(AiContext.isAppQuestion('как подключить Google Диск'), isTrue);
    expect(AiContext.isAppQuestion('что это за приложение Nexus'), isTrue);
  });
}
