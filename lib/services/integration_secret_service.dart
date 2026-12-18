import '../features/knowledge/drive/gdrive_service.dart';
import 'local_db_service.dart';
import 'supabase_auth_service.dart';

/// Решения владельца 18.12.2026: зашифрованный резерв ключей интеграций в
/// личной базе. Локально ключи Google Диска лежат как раньше (SecretBox), и
/// резервно — в таблице `integration_secrets` (шифрует сама база:
/// pgp_sym_encrypt, RPC save/get/delete_integration_secret). Телефонный
/// воркер и Edge Function взаимозаменяемы: при отказе одного работает второй.
class IntegrationSecretService {
  final LocalDbService db;
  const IntegrationSecretService(this.db);

  SupabaseAuthService get auth => SupabaseAuthService(db);

  bool get _can => auth.hasBase && auth.isSignedIn;

  /// Сохранить резерв настроек Google Диска (URL моста + пароль моста).
  Future<bool> backupDrive() async {
    try {
      if (!_can || !GDriveService.configured(db)) return false;
      await auth.rest('POST', 'rpc/save_integration_secret', body: {
        'p_kind': 'gdrive',
        'p_value': {
          'url': GDriveService.url(db),
          'secret': GDriveService.secret(db),
        },
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Удалить резерв (при отключении Диска).
  Future<void> forgetDrive() async {
    try {
      if (!_can) return;
      await auth.rest('POST', 'rpc/delete_integration_secret',
          body: {'p_kind': 'gdrive'});
    } catch (_) {}
  }

  /// Восстановить настройки Диска из резерва, если локально их нет
  /// (новое устройство / сброс). Возвращает true, если восстановили.
  Future<bool> restoreDriveIfMissing() async {
    try {
      if (!_can || GDriveService.configured(db)) return false;
      final data = await auth.rest('POST', 'rpc/get_integration_secret',
          body: {'p_kind': 'gdrive'});
      if (data is Map) {
        final url = '${data['url'] ?? ''}';
        final secret = '${data['secret'] ?? ''}';
        if (url.startsWith('https://') && secret.isNotEmpty) {
          GDriveService.save(db, url: url, secret: secret);
          return true;
        }
      }
    } catch (_) {}
    return false;
  }
}
