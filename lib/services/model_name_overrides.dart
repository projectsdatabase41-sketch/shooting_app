import 'package:shared_preferences/shared_preferences.dart';

/// Переименования 3D-моделей каталога (отзыв 34): пользователь может
/// дать модели своё имя — оригинальное название из ассета каталога
/// при этом не меняется, переименование живёт отдельно.
///
/// Хранилище — SharedPreferences: ключ `model_name_override/<id модели>`,
/// значение — новое имя. Загрузка один раз ([load]), дальше карта
/// живёт в памяти; запись сразу уходит в хранилище.
class ModelNameOverrides {
  ModelNameOverrides._();

  static const _prefix = 'model_name_override/';

  static final Map<String, String> _overrides = <String, String>{};

  static bool _loaded = false;

  /// Читает сохранённые переименования из хранилища. Идемпотентно:
  /// повторные вызовы ничего не перечитывают.
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(_prefix)) continue;
        final value = prefs.getString(key);
        if (value == null || value.isEmpty) continue;
        _overrides[key.substring(_prefix.length)] = value;
      }
    } catch (_) {
      // Хранилище недоступно (первый запуск, битые данные) — работаем
      // без переименований, каталог показывается с исходными именами.
      _overrides.clear();
    }
  }

  /// Переименование по стабильному ключу модели (id). null/пусто —
  /// сбросить переименование и показывать исходное имя из каталога.
  static Future<void> set(String modelId, String? name) async {
    final key = '$_prefix$modelId';
    final value = name?.trim();
    if (value == null || value.isEmpty) {
      _overrides.remove(modelId);
    } else {
      _overrides[modelId] = value;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value == null || value.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, value);
      }
    } catch (_) {
      // Хранилище недоступно — переименование остаётся в памяти сессии.
    }
  }

  /// Переименование для модели, null — исходное имя из каталога.
  static String? get(String modelId) => _overrides[modelId];
}
