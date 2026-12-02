import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/module/spaces.dart';
import '../i18n/i18n.dart';
import '../services/modules_settings.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Экран «Пространства»: домены продукта (Стрельба, Общение, ИИ, Знания) и
/// входящие в них модули. Пресеты меняют только видимость, данные остаются.
class SpacesScreen extends StatelessWidget {
  const SpacesScreen({super.key});

  static String moduleTitle(AppModule m) => switch (m) {
        AppModule.messenger => tr('Мессенджер'),
        AppModule.assistant => tr('Ассистент'),
        AppModule.services => tr('Сервисы'),
        AppModule.finals => tr('Финалы'),
        AppModule.notes => tr('Заметки'),
        AppModule.drive => tr('Google Диск'),
        AppModule.viewer => tr('3D-модели'),
        AppModule.news => tr('Новости'),
        AppModule.pdf => tr('PDF-инструменты'),
        AppModule.voice => tr('Озвучка финалов'),
      };

  static String spaceDescription(AppSpace s) => switch (s) {
        AppSpace.shooting =>
          tr('Тренировки, мишень и статистика — ядро приложения. Финалы и озвучка включаются отдельно.'),
        AppSpace.communication =>
          tr('Чат, звонки, новости. Здесь же приглашение тренера; без общения тренер подключается по токену.'),
        AppSpace.ai =>
          tr('Ассистент по вашим тренировкам и памяти. Работает без остальных пространств, но полезнее с ними.'),
        AppSpace.knowledge =>
          tr('Заметки, справочник, PDF, Google Диск и 3D-каталог.'),
      };

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppDataStore>();
    final theme = Theme.of(context);
    final db = store.db;
    return AnimatedBuilder(
      animation: ModulesSettings.revision,
      builder: (context, _) => Scaffold(
        extendBodyBehindAppBar: true,
        appBar: GlassHeader(
          title: Text(tr('Пространства'),
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
        ),
        body: AppBackdrop(
          kind: 'settings',
          child: ListView(
            padding: EdgeInsets.fromLTRB(
                12, MediaQuery.paddingOf(context).top + GlassHeader.height + 8, 12, 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  tr('Включайте только то, чем пользуетесь. Выключенный раздел не показывает вкладку и не работает в фоне; данные остаются.'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final p in SpacePreset.values)
                  ActionChip(
                    label: Text(tr(p.title)),
                    tooltip: tr(p.description),
                    onPressed: () => applySpacePreset(db, p),
                  ),
              ]),
              const SizedBox(height: 12),
              for (final s in AppSpace.values) ...[
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(_iconFor(s), size: 20),
                        const SizedBox(width: 8),
                        Text(tr(s.title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      ]),
                      const SizedBox(height: 4),
                      Text(spaceDescription(s), style: theme.textTheme.bodySmall),
                      const SizedBox(height: 6),
                      // Встроенные возможности пространства: они уже есть и
                      // не скрываются флагом, но должны быть видны в списке.
                      for (final label in s.builtIn)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(children: [
                            Icon(Icons.check_circle_outline,
                                size: 18, color: theme.colorScheme.primary),
                            const SizedBox(width: 8),
                            Expanded(child: Text(tr(label))),
                            Text(tr('работает'),
                                style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant)),
                          ]),
                        ),
                      if (s.modules.isNotEmpty) ...[
                        const Divider(height: 18),
                        for (final m in s.modules)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(moduleTitle(m)),
                          value: s == AppSpace.shooting || ModulesSettings.isOn(db, m),
                          onChanged: s == AppSpace.shooting
                              ? null
                              : (v) => ModulesSettings.set(db, m, v),
                        ),
                      ],
                    ]),
                  ),
                ),
              ],
              Text(
                tr('Стрельба — ядро: её разделы нельзя выключить, но остальные пространства можно не включать.'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _iconFor(AppSpace s) => switch (s) {
        AppSpace.shooting => Icons.track_changes,
        AppSpace.communication => Icons.forum_outlined,
        AppSpace.ai => Icons.auto_awesome_outlined,
        AppSpace.knowledge => Icons.menu_book_outlined,
      };
}
