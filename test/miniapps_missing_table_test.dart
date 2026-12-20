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
    // Нет КОЛОНКИ (PGRST204) или связи (PGRST200) — таблица есть; это не «таблицы нет».
    expect(
        MiniAppsCloud.isMissingTable(Exception(
            'PGRST204 Could not find the \'code_hash\' column of \'miniapps\' in the schema cache')),
        isFalse);
    expect(
        MiniAppsCloud.isMissingTable(Exception(
            'PGRST200 Could not find a relationship in the schema cache')),
        isFalse);
  });
}
