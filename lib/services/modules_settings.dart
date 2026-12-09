import 'package:flutter/foundation.dart';

import 'local_db_service.dart';

/// Необязательные модули приложения (решение пользователя: базовое — заметки
/// тренировок спортсмена и тренера; остальное включается в настройках и по
/// умолчанию спрятано).
enum AppModule {
  messenger('module_messenger'),
  assistant('module_assistant'),
  services('module_services'),
  finals('module_finals'),
  notes('module_notes'),
  drive('module_drive'),
  // Просмотр STEP/GLB: сама страница вьюера лежит в web/viewer и
  // публикуется вместе с сайтом, модуль лишь открывает её вкладкой.
  viewer('module_viewer'),
  // Новости и PDF — отдельные модули: на главный экран выводятся плитками,
  // включаются и выключаются в настройках (отзыв 19.11, 09:36).
  news('module_news'),
  pdf('module_pdf'),
  // Модуль озвучки финалов (владелец 24.11: «можно даже добавить модуль
  // озвучки отдельно»): выбор движка (готовый пакет / ИИ в реальном времени
  // со своим ключом / TTS телефона) и скачивание готовых пакетов с Google
  // Диска. Выключен на новых установках, плитка на главном — «Озвучка».
  voice('module_voice'),
  // Дневник нагрузки пространства «Здоровье»: обычные персональные
  // записи, не медицинские данные. Выключен на новых установках.
  fitness('module_fitness'),
  // Анализатор калорий пространства «Здоровье»: приёмы пищи и КБЖУ.
  nutrition('module_nutrition'),
  // Медкарта: медицинские записи с дисциплинами. Только устройство.
  medical('module_medical');

  final String key;
  const AppModule(this.key);
}

/// Включённость модулей. У тех, кто уже пользовался приложением до появления
/// настройки (есть сохранённые вкладки), всё остаётся включённым — вкладки не
/// должны внезапно пропасть; у новых установок модули выключены.
class ModulesSettings {
  ModulesSettings._();

  /// Меняется при каждом переключении — на него подписан главный экран.
  static final revision = ValueNotifier<int>(0);

  static const _initKey = 'modules_initialized';

  static String? _read(LocalDbService db, String key) {
    final rows =
        db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['hex'] as String?;
  }

  static void _write(LocalDbService db, String key, String value) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [key, value],
    );
  }

  /// Один раз определяет начальные значения.
  static void ensureInitialized(LocalDbService db) {
    if (_read(db, _initKey) != null) return;
    final existingUser = _read(db, 'home_tabs_visible_athlete') != null ||
        _read(db, 'home_tabs_visible_coach') != null;
    for (final m in AppModule.values) {
      _write(db, m.key, existingUser ? '1' : '0');
    }
    _write(db, _initKey, '1');
  }

  static bool isOn(LocalDbService db, AppModule m) {
    ensureInitialized(db);
    var v = _read(db, m.key);
    if (v == null) {
      // Модуль, появившийся позже установки: у прежних пользователей включён
      // (вкладка не должна пропасть), у новых — выключен.
      final existingUser = _read(db, 'home_tabs_visible_athlete') != null ||
          _read(db, 'home_tabs_visible_coach') != null ||
          _read(db, 'home_tabs_visible_all') != null;
      v = existingUser ? '1' : '0';
      _write(db, m.key, v);
    }
    return v == '1';
  }

  static void set(LocalDbService db, AppModule m, bool on) {
    ensureInitialized(db);
    _write(db, m.key, on ? '1' : '0');
    revision.value++;
  }
}
