import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/services/ai_settings.dart';
import 'package:shooting_app/services/local_db_service.dart';

void main() {
  test('PC mode uses its own base, token and single model', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final s = AiSettings(db);

    s.apiKey = 'own-secret';
    s.apiBaseUrl = 'https://api.deepseek.com/v1';
    s.models = ['deepseek-flash'];

    s.accessMode = 'pc';
    s.pcBaseUrl = 'http://192.168.1.10:11435/v1///';
    s.pcToken = 'gateway-token';
    s.pcModel = 'qwen-local';

    expect(s.accessMode, 'pc');
    expect(s.usePcMode, isTrue);
    expect(s.apiBaseUrl, 'http://192.168.1.10:11435/v1');
    expect(s.apiKey, 'gateway-token');
    expect(s.hasOwnKey, isTrue);
    expect(s.models, ['qwen-local']);

    // Switching back restores the own-key configuration untouched.
    s.accessMode = 'ownKey';
    expect(s.usePcMode, isFalse);
    expect(s.apiBaseUrl, 'https://api.deepseek.com/v1');
    expect(s.apiKey, 'own-secret');
    expect(s.models, ['deepseek-flash']);
  });

  test('incomplete PC mode never sends builtin keys to the PC URL', () async {
    final db = LocalDbService();
    await db.open(overridePath: ':memory:');
    final s = AiSettings(db);
    s.accessMode = 'pc';
    s.pcBaseUrl = 'http://192.168.1.10:11435/v1';
    s.pcToken = '';
    s.pcModel = 'qwen-local';
    expect(s.usePcMode, isFalse);
    expect(s.hasOwnKey, isFalse);
    expect(s.apiBaseUrl, AiSettings.defaultApiBaseUrl);
    expect(s.apiKey, AiSettings.testApiKey);
  });
}
