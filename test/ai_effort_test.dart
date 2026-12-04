import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/logic/ai_context.dart';

void main() {
  test('уровень усилия задаёт лимит токенов', () {
    expect(AiEffort.fast.maxTokens, 800);
    expect(AiEffort.standard.maxTokens, 2000);
    expect(AiEffort.deep.maxTokens, 4000);
  });
}
