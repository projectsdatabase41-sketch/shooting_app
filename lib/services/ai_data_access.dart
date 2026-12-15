import 'local_db_service.dart';

/// Отзыв 20: к каким данным пользователя ассистент имеет доступ. Выбор
/// делается понятными категориями в настройках (не сырыми таблицами):
/// здоровье, планы/цели, заметки, неразобранные записи, напоминания.
class AiDataAccess {
  static const List<String> keys = ['health', 'plans', 'notes', 'inbox', 'reminders'];
  static const Map<String, String> labels = {
    'health': 'Здоровье: медкарта, нагрузки, питание, самочувствие',
    'plans': 'Цели, планы и тесты',
    'notes': 'Заметки к тренировкам',
    'inbox': 'Неразобранные записи',
    'reminders': 'Напоминания',
  };

  static String get _keyPrefix => 'ai_access_';

  static bool isOn(LocalDbService db, String key) {
    try {
      final r = db.db.select(
          'SELECT hex FROM color_prefs WHERE key = ?', ['$_keyPrefix$key']);
      if (r.isEmpty) return true; // по умолчанию доступ есть
      return r.first['hex'] == '1';
    } catch (_) {
      return true;
    }
  }

  static void set(LocalDbService db, String key, bool on) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      ['$_keyPrefix$key', on ? '1' : '0'],
    );
  }
}
