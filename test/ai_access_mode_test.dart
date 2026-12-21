import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/services/ai_settings.dart';
import 'package:shooting_app/services/local_db_service.dart';

/// Отзыв 27: после переключения на бесплатный доступ пропадал свой ключ
/// («его перевыпускать теперь»), а в бесплатном режиме оставался чужой
/// адрес API/одна модель. Теперь режимы доступа хранятся раздельно: свой
/// ключ, его адрес и его цепочка моделей сохраняются; бесплатный доступ
/// всегда идёт на OpenRouter со своей бесплатной цепочкой.
Future<AiSettings> _fresh() async {
  final db = LocalDbService();
  await db.open(overridePath: ':memory:');
  return AiSettings(db);
}

void main() {
  test('свой ключ не стирается при переключении на бесплатный доступ', () async {
    final s = await _fresh();
    s.accessMode = 'ownKey';
    s.apiKey = 'sk-own-key';
    s.apiBaseUrl = 'https://api.deepseek.com/v1';
    s.models = ['deepseek-flash'];
    expect(s.hasOwnKey, isTrue);
    expect(s.apiKey, 'sk-own-key');
    expect(s.apiBaseUrl, 'https://api.deepseek.com/v1');
    expect(s.models, ['deepseek-flash']);

    // Переключились на бесплатный доступ.
    s.accessMode = 'builtin';
    expect(s.useOwnKeyMode, isFalse);
    expect(s.hasOwnKey, isFalse, reason: 'используется встроенный ключ');
    expect(s.apiKey, isNot('sk-own-key'));
    expect(s.apiBaseUrl, AiSettings.defaultApiBaseUrl,
        reason: 'адрес своего провайдера не должен ломать бесплатные модели');
    expect(s.models, AiSettings.defaultModels,
        reason: 'бесплатная цепочка по умолчанию, а не deepseek-flash');

    // Свой ключ и его настройки на месте.
    expect(s.hasSavedOwnKey, isTrue);
    expect(s.savedOwnKey, 'sk-own-key');
    expect(s.savedOwnBaseUrl, 'https://api.deepseek.com/v1');
    expect(s.rawOwnModels, 'deepseek-flash');

    // Вернулись на свой ключ — всё как было.
    s.accessMode = 'ownKey';
    expect(s.apiKey, 'sk-own-key');
    expect(s.apiBaseUrl, 'https://api.deepseek.com/v1');
    expect(s.models, ['deepseek-flash']);
  });

  test('бесплатная цепочка хранится отдельно и не перетирает модели своего ключа', () async {
    final s = await _fresh();
    s.accessMode = 'ownKey';
    s.apiKey = 'sk-own';
    s.models = ['my-own-model'];
    s.accessMode = 'builtin';
    s.builtinModels = ['free-model-a', 'free-model-b'];
    expect(s.models, ['free-model-a', 'free-model-b']);
    expect(s.rawOwnModels, 'my-own-model');

    s.accessMode = 'ownKey';
    expect(s.models, ['my-own-model']);
    s.accessMode = 'builtin';
    expect(s.models, ['free-model-a', 'free-model-b']);
  });

  test('режим «Свой ключ» без ключа не шлёт встроенные ключи на адрес DeepSeek (401)', () async {
    final s = await _fresh();
    s.accessMode = 'ownKey';
    s.apiBaseUrl = 'https://api.deepseek.com/v1';
    s.models = ['deepseek-flash'];
    expect(s.hasSavedOwnKey, isFalse);
    // Эффективный доступ — бесплатный: OpenRouter, встроенный ключ, бесплатная цепочка.
    expect(s.useOwnKeyMode, isFalse);
    expect(s.apiBaseUrl, AiSettings.defaultApiBaseUrl);
    expect(s.models, AiSettings.defaultModels);
    expect(s.hasOwnKey, isFalse);
  });

  test('в бесплатной цепочке не остаётся deepseek-модель от прошлого провайдера', () async {
    final s = await _fresh();
    s.accessMode = 'builtin';
    s.builtinModels = ['deepseek-flash', 'liquid/lfm-2.5-2.6b:free'];
    expect(s.models, isNot(contains('deepseek-flash')));
    expect(s.models, contains('liquid/lfm-2.5-2.6b:free'));
    // Целиком «deepseek-flash» → бесплатный список по умолчанию.
    s.builtinModels = ['deepseek-flash'];
    expect(s.models, AiSettings.defaultModels);
  });

  test('ручной выбор модели чата не остаётся от чужого провайдера (400 deepseek-flash)', () async {
    final s = await _fresh();
    s.accessMode = 'ownKey';
    s.apiKey = 'sk-own';
    s.apiBaseUrl = 'https://api.deepseek.com/v1';
    s.models = ['deepseek-flash'];
    s.chatModelChoice = 'deepseek-flash';
    expect(s.chatModelChoice, 'deepseek-flash', reason: 'свой провайдер — выбор в силе');

    // Вернулись на бесплатный OpenRouter: deepseek-flash не в его цепочке.
    s.accessMode = 'builtin';
    expect(s.models, isNot(contains('deepseek-flash')));
    expect(s.chatModelChoice, 'auto', reason: 'устаревший выбор не должен уходить одним onlyModel');

    // Явный выбор из действующей цепочки работает как раньше.
    final first = s.models.first;
    s.chatModelChoice = first;
    expect(s.chatModelChoice, first);
    s.chatModelChoice = 'auto';
    expect(s.chatModelChoice, 'auto');
  });

  test('старая установка: есть сохранённый ключ — режим свой ключ', () async {
    final s = await _fresh();
    s.apiKey = 'sk-legacy';
    s.apiBaseUrl = 'https://api.deepseek.com/v1';
    expect(s.accessMode, 'ownKey');
    expect(s.hasOwnKey, isTrue);
    expect(s.apiKey, 'sk-legacy');
    expect(s.apiBaseUrl, 'https://api.deepseek.com/v1');
  });

  test('старая установка после сбоя: ключ стёрт, но остался адрес DeepSeek — бесплатный доступ идёт на OpenRouter', () async {
    final s = await _fresh();
    // Так выглядели настройки после прежнего переключения на бесплатный доступ.
    s.apiBaseUrl = 'https://api.deepseek.com/v1';
    s.models = ['deepseek-flash'];
    expect(s.accessMode, 'builtin');
    expect(s.apiBaseUrl, AiSettings.defaultApiBaseUrl);
    expect(s.models, AiSettings.defaultModels);
  });
}
