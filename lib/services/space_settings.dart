import 'package:flutter/foundation.dart';

import '../core/module/spaces.dart';
import 'local_db_service.dart';

/// Включение/выключение пространства целиком (отзыв 03.12: «пусть будет
/// включение и выключение самого пространства»). Выключение скрывает его
/// вкладки и кнопки, но не удаляет данные. Отдельные кнопки внутри
/// пространства по-прежнему управляются в «Отображении кнопок».
class SpaceSettings {
  SpaceSettings._();

  static String _key(AppSpace s) => 'space_${s.name}';

  static bool isOn(LocalDbService db, AppSpace s) {
    final rows = db.db.select(
        'SELECT hex FROM color_prefs WHERE key = ?', [_key(s)]);
    if (rows.isEmpty) return true;
    return '${rows.first['hex']}' != '0';
  }

  static void set(LocalDbService db, AppSpace s, bool on) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_key(s), on ? '1' : '0'],
    );
    SpaceSettings.revision.value++;
  }

  /// Сигнал для перестройки HomeShell/настроек.
  static final revision = ValueNotifier<int>(0);
}
