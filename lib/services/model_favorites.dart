import 'package:shared_preferences/shared_preferences.dart';

/// Избранные 3D-модели каталога: пользователь отмечает модели звёздочкой
/// на карточке, избранные показываются в каталоге первыми и доступны
/// фильтром «Избранные».
///
/// Хранилище — SharedPreferences: ключ `model_favorite/<id модели>`,
/// значение — '1' (избранна) / '0' (снята). Загрузка один раз ([load]),
/// дальше набор живёт в памяти; запись сразу уходит в хранилище.
class ModelFavorites {
  ModelFavorites._();

  static const _prefix = 'model_favorite/';

  static final Set<String> _favorites = <String>{};

  static bool _loaded = false;

  /// Читает сохранённые избранные из хранилища. Идемпотентно:
  /// повторные вызовы ничего не перечитывают.
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(_prefix)) continue;
        if (prefs.getString(key) == '1') {
          _favorites.add(key.substring(_prefix.length));
        }
      }
    } catch (_) {
      // Хранилище недоступно (первый запуск, битые данные) — работаем
      // без избранных, каталог показывается без пометок.
      _favorites.clear();
    }
  }

  /// Отметить/снять модель. Запись сразу уходит в хранилище ('1'/'0').
  static Future<void> set(String modelId, bool favorite) async {
    final key = '$_prefix$modelId';
    if (favorite) {
      _favorites.add(modelId);
    } else {
      _favorites.remove(modelId);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, favorite ? '1' : '0');
    } catch (_) {
      // Хранилище недоступно — отметка остаётся в памяти сессии.
    }
  }

  /// Избранна ли модель, true — показывать звёздочку залитой.
  static bool get(String modelId) => _favorites.contains(modelId);

  /// Сколько моделей в избранном (для подписи на чипе фильтра).
  static int get count => _favorites.length;
}
