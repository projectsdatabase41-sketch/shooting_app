import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/services/ai_settings.dart';
import 'package:shooting_app/services/local_db_service.dart';

void main() {
  test('мёртвые модели не возвращаются из сохранённой цепочки', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final s = AiSettings(db);
    s.accessMode = 'ownKey';
    s.apiKey = 'sk-test-own'; // без ключа режим «свой ключ» не действует (отзыв 28 №4)
    s.models = [
      'nvidia/nemotron-3-super-120b-a12b:free',
      'inclusionai/ling-3.0-flash-fin:free',
      'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free',
    ];
    expect(s.models, ['nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free']);
    db.close();
  });
}
