import 'package:flutter/services.dart';

import 'local_db_service.dart';

/// Полноэкранный режим (отзыв 17, п. 6): скрывает системные полосы — шторку
/// уведомлений и панель навигации. Хранится в color_prefs; по умолчанию выключен.
///
/// Само системное подсказывание Android «нажмите Назад, чтобы выйти» приложение
/// убрать не может — это поведение системы; в приложении своих подсказок нет.
class FullscreenMode {
  static const _key = 'fullscreen_mode';

  static bool isOn(LocalDbService db) {
    final rows = db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [_key]);
    return rows.isNotEmpty && rows.first['hex'] == '1';
  }

  static Future<void> set(LocalDbService db, bool on) async {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_key, on ? '1' : '0'],
    );
    await apply(on);
  }

  static Future<void> apply(bool on) async {
    try {
      await SystemChrome.setEnabledSystemUIMode(
          on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    } catch (_) {
      // платформа не поддерживает — ничего страшного
    }
  }
}
