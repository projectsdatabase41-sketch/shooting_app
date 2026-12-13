import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import 'app_update_service.dart';
import 'local_db_service.dart';

/// «Что нового» после обновления: простой список изменений, который
/// показывается один раз на новую версию. Версия хранится в color_prefs;
/// тестовые сборки без APP_VERSION ничего не показывают.
class WhatsNew {
  static const _key = 'whats_new_seen_version';
  static bool _shownThisSession = false;

  /// Версия, при которой уже показывали (для теста/отладки).
  static String? seenVersion(LocalDbService db) {
    final rows = db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [_key]);
    return rows.isEmpty ? null : rows.first['hex'] as String?;
  }

  static void markSeen(LocalDbService db, String version) {
    db.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_key, version],
    );
  }

  static bool needsShow(String? seen, String current) =>
      current.isNotEmpty && seen != current;

  /// Изменения по версиям (отзыв 15: «часто вижу новым одно и то же»).
  /// Показываем ТОЛЬКО записи текущей версии; если для неё ничего не заведено —
  /// одна короткая строка вместо старого списка. Добавляя релиз, допишите
  /// сюда пункты под его версию.
  static const itemsByVersion = <String, List<String>>{
    '0.2.0': [
      'Пространства целиком включаются и выключаются; кнопки выключенного пространства пропадают с главного.',
      'Отчёт по тренировке — краткий и подробный, с сохранением в PDF.',
    ],
  };

  /// Пункты именно для этой версии; пусто — значит своих записей нет.
  static List<String> itemsFor(String version) =>
      itemsByVersion[version] ?? const [];

  /// Совместимость: старый список больше не показывается целиком.
  static const items = <String>[];

  static Future<void> maybeShow(BuildContext context, LocalDbService db) async {
    if (_shownThisSession) return;
    final current = AppUpdateService.appVersion;
    if (current.isEmpty) return;
    if (!needsShow(seenVersion(db), current)) return;
    _shownThisSession = true;
    markSeen(db, current);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Что нового'),
                      style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(tr('Версия {v}', {'v': current}),
                      style: Theme.of(ctx).textTheme.bodySmall),
                  if (itemsFor(current).isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(tr('Улучшения и исправления — без новых разделов')),
                    ),
                  const SizedBox(height: 12),
                  for (final item in itemsFor(current))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('•  '),
                        Expanded(child: Text(tr(item))),
                      ]),
                    ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(tr('Понятно')),
                    ),
                  ),
                ]),
          ),
        ),
      );
    });
  }
}
