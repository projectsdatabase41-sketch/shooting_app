import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/miniapps/mini_apps_cloud.dart';

/// Отзыв 28 №6: ошибка `PGRST205 Could not find the table public.miniapps`
/// в настройках мини-приложений. Признак «таблицы ещё нет» распознаётся,
/// чтобы показать подсказку про sql/miniapps.sql вместо ошибки.
void main() {
  test('PGRST205 / Could not find the table распознаются как отсутствие таблицы', () {
    expect(
        MiniAppsCloud.isMissingTable(Exception(
            'Сервер ответил 404: {"code":"PGRST205","message":"Could not find the table \'public.miniapps\' in the schema cache"}')),
        isTrue);
    expect(MiniAppsCloud.isMissingTable(Exception('Could not find the table public.miniapps')),
        isTrue);
    expect(MiniAppsCloud.isMissingTable(Exception('network down')), isFalse);
    expect(MiniAppsCloud.isMissingTable(Exception('Сервер ответил 500: boom')), isFalse);
  });
}
