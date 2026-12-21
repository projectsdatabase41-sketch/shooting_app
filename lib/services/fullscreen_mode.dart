import 'package:flutter/foundation.dart' show kIsWeb, ValueNotifier;
import 'package:flutter/services.dart';

import 'fullscreen_web_stub.dart'
    if (dart.library.js_interop) 'fullscreen_web.dart' as web;

import 'local_db_service.dart';

/// Полноэкранный режим (отзыв 17, п. 6): скрывает системные полосы — шторку
/// уведомлений и панель навигации. Хранится в color_prefs; по умолчанию выключен.
///
/// Само системное подсказывание Android «нажмите Назад, чтобы выйти» приложение
/// убрать не может — это поведение системы; в приложении своих подсказок нет.
class FullscreenMode {
  static const _key = 'fullscreen_mode';

  /// Включён ли полноэкранный режим сейчас — экран сам убирает системные
  /// отступы, чтобы поля занимали всю высоту (отзыв 19).
  static final ValueNotifier<bool> active = ValueNotifier<bool>(false);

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

  /// Отзыв 27/29: в полноэкранном режиме при выезде клавиатуры Android снова
  /// показывает системные полосы (белая полоса внизу/на месте шторки). Зовём
  /// ещё раз immersiveSticky, когда изменились системные отступы.
  static Future<void> reapply() async {
    if (!active.value || kIsWeb) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } catch (_) {}
  }

  static Future<void> apply(bool on) async {
    // Отзыв 19: в вебе SystemChrome не прячет панели браузера — зовём
    // Fullscreen API документа (кнопка в настройках).
    if (kIsWeb) {
      await web.applyWebFullscreen(on);
      return;
    }
    try {
      await SystemChrome.setEnabledSystemUIMode(
          on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    } catch (_) {
      // платформа не поддерживает — ничего страшного
    }
    active.value = on;
  }
}
