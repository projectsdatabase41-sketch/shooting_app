import '../../services/local_db_service.dart';
import 'mini_app_models.dart';

/// Хранение мини-приложений в существующей key-value таблице `color_prefs`
/// (без миграции схемы).
class MiniAppsRepository {
  final LocalDbService db;
  static const _key = 'mini_apps_json';

  MiniAppsRepository(this.db);

  List<MiniApp> list() {
    final rows =
        db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [_key]);
    if (rows.isEmpty) return const [];
    return MiniApp.decodeList('${rows.first['hex'] ?? ''}');
  }

  void saveAll(List<MiniApp> apps) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_key, MiniApp.encodeList(apps)],
    );
  }

  void save(MiniApp app) {
    final apps = [...list()];
    final i = apps.indexWhere((a) => a.id == app.id);
    if (i == -1) {
      apps.insert(0, app);
    } else {
      apps[i] = app;
    }
    saveAll(apps);
  }

  void delete(String id) {
    saveAll([...list()..removeWhere((a) => a.id == id)]);
  }
}
