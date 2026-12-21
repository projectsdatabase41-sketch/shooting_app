import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/module/spaces.dart';
import '../i18n/i18n.dart';
import '../services/modules_settings.dart';
import '../services/space_settings.dart';
import '../state/home_tabs_view_model.dart';
import '../widgets/home_tabs_bar.dart';
import 'settings_modules_screen.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';
import '../features/miniapps/mini_apps_center_screen.dart';
import '../features/miniapps/mini_apps_installed_store.dart';

/// Экран «Пространства»: домены продукта и входящие в них модули.
/// Пользователь включает нужное вручную; подпись «?» объясняет возможности.
class SpacesScreen extends StatelessWidget {
  final HomeTabsViewModel? tabs;
  final Map<String, HomeTabSpec>? specs;
  const SpacesScreen({super.key, this.tabs, this.specs});

  static String moduleTitle(AppModule m) => switch (m) {
        AppModule.messenger => tr('Мессенджер'),
        AppModule.assistant => tr('Ассистент'),
        AppModule.services => tr('Сервисы и подключения'),
        AppModule.finals => tr('Финалы'),
        AppModule.notes => tr('Заметки'),
        AppModule.drive => tr('Google Диск'),
        AppModule.viewer => tr('3D-модели'),
        AppModule.news => tr('Новости'),
        AppModule.pdf => tr('PDF-инструменты'),
        AppModule.voice => tr('Озвучка финалов'),
        AppModule.fitness => tr('Дневник нагрузки'),
        AppModule.nutrition => tr('Анализатор калорий'),
        AppModule.medical => tr('Медкарта'),
      };

  static String spaceDescription(AppSpace s) => switch (s) {
        AppSpace.shooting =>
          tr('Тренировки, соревнования, спортсмены и тренеры, статистика и задания.'),
        AppSpace.communication =>
          tr('Подключение пользователей-читателей к вашей базе, чаты, звонки и новости.'),
        AppSpace.ai =>
          tr('ИИ получает доступ к вашим данным, помогает их анализировать и упрощает управление другими пространствами.'),
        AppSpace.knowledge =>
          tr('Заметки, справочники, PDF, Google Диск и 3D-модели.'),
        AppSpace.health =>
          tr('Дневник нагрузки: упражнения, подходы, вес и самочувствие. Без медицинских данных.'),
      };

  static const _developerDescription =
      'Подключение своих серверов, локальных ИИ на компьютере и других внешних сервисов.';

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppDataStore>();
    final theme = Theme.of(context);
    final db = store.db;
    return AnimatedBuilder(
      animation: Listenable.merge([ModulesSettings.revision, SpaceSettings.revision]),
      builder: (context, _) => Scaffold(
        extendBodyBehindAppBar: true,
        appBar: GlassHeader(
          title: Text(tr('Пространства'),
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
        ),
        body: AppBackdrop(
          kind: 'settings',
          child: ListView(
            padding: EdgeInsets.fromLTRB(
                12,
                MediaQuery.paddingOf(context).top + GlassHeader.height + 8,
                12,
                24),
            children: [
              for (final s in AppSpace.values) ...[
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Icon(_iconFor(s), size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(tr(s.title),
                                  style: theme.textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700)),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: tr('Что это'),
                              icon: const Icon(Icons.help_outline, size: 20),
                              onPressed: () => _explain(context, s),
                            ),
                            Switch(
                              value: SpaceSettings.isOn(db, s),
                              // Отзыв 22 (п.14): один выключатель на пространство.
                              // Включаем пространство — включаются и все его
                              // модули (ниже их можно снять галочками).
                              onChanged: (v) {
                                SpaceSettings.set(db, s, v);
                                if (v) {
                                  for (final m in s.modules) {
                                    if (m != AppModule.voice) {
                                      ModulesSettings.set(db, m, true);
                                    }
                                  }
                                }
                              },
                            ),
                          ]),
                          const SizedBox(height: 2),
                          Text(spaceDescription(s),
                              style: theme.textTheme.bodySmall),
                          const SizedBox(height: 6),
                          if (SpaceSettings.isOn(db, s)) for (final label in s.builtIn)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(children: [
                                Icon(Icons.check_circle_outline,
                                    size: 18,
                                    color: theme.colorScheme.primary),
                                const SizedBox(width: 8),
                                Expanded(child: Text(tr(label))),
                              ]),
                            ),
                          if (SpaceSettings.isOn(db, s) && s.modules.isNotEmpty) ...[
                            const Divider(height: 18),
                            // Озвучка финалов живёт в настройках финала,
                            // отдельной кнопкой (отзыв 02.12).
                            // Отзыв 22 (п.14): внутри пространства — галочки
                            // (не отдельные выключатели); включаются вместе с
                            // пространством, любую можно снять.
                            for (final m in s.modules)
                              if (m != AppModule.voice)
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  title: Text(moduleTitle(m)),
                                  value: ModulesSettings.isOn(db, m),
                                  onChanged: (v) =>
                                      ModulesSettings.set(db, m, v ?? false),
                                ),
                          ],
                        ]),
                  ),
                ),
              ],
              // «Разработчик» — отдельный блок, не пространство стрельбы.
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Icon(Icons.build_outlined, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(tr('Разработчик'),
                                style: theme.textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700)),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: tr('Что это'),
                            icon: const Icon(Icons.help_outline, size: 20),
                            onPressed: () => _explainDeveloper(context),
                          ),
                        ]),
                        Text(tr(_developerDescription),
                            style: theme.textTheme.bodySmall),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(moduleTitle(AppModule.services)),
                          value: ModulesSettings.isOn(db, AppModule.services),
                          onChanged: (v) =>
                              ModulesSettings.set(db, AppModule.services, v),
                        ),
                        // Отзыв 30: мини-приложения — в пространстве «Разработчик».
                        const Divider(height: 12),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: const Icon(Icons.widgets_outlined, size: 20),
                          title: Text(tr('Мини-приложения')),
                          subtitle: Text(tr(
                              'Загрузка и обновление мини-приложений из вашей базы')),
                          trailing: const Icon(Icons.chevron_right, size: 20),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => MiniAppsCenterScreen(
                                store: MiniAppsInstalledStore(db),
                                db: db,
                              ),
                            ),
                          ),
                        ),
                      ]),
                ),
              ),
              if (tabs != null && specs != null)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: const Icon(Icons.apps_outlined),
                    title: Text(tr('Отображение кнопок на главном экране')),
                    subtitle: Text(tr('Какие плитки видны и в каком порядке')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => SettingsModulesScreen(
                          tabs: tabs!, specs: specs!),
                    )),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _explain(BuildContext context, AppSpace s) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr(s.title), style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(spaceDescription(s),
                    style: Theme.of(ctx).textTheme.bodyMedium),
                const SizedBox(height: 12),
                Text(tr('Возможности:'),
                    style: Theme.of(ctx).textTheme.titleSmall),
                for (final label in s.builtIn)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('• ${tr(label)}',
                        style: Theme.of(ctx).textTheme.bodySmall),
                  ),
                const SizedBox(height: 12),
                Text(tr('Можно подключить:'),
                    style: Theme.of(ctx).textTheme.titleSmall),
                for (final m in s.modules)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('• ${moduleTitle(m)}',
                        style: Theme.of(ctx).textTheme.bodySmall),
                  ),
                const SizedBox(height: 12),
                Text(
                  tr('Выключение пространства скрывает его вкладки и кнопки, но не удаляет данные. Отдельные кнопки можно скрыть в «Отображении кнопок на главном экране».'),
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ]),
        ),
      ),
    );
  }

  void _explainDeveloper(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Text(tr(_developerDescription),
              style: Theme.of(ctx).textTheme.bodyMedium),
        ),
      ),
    );
  }

  static IconData _iconFor(AppSpace s) => switch (s) {
        AppSpace.shooting => Icons.track_changes,
        AppSpace.communication => Icons.forum_outlined,
        AppSpace.ai => Icons.auto_awesome_outlined,
        AppSpace.knowledge => Icons.menu_book_outlined,
        AppSpace.health => Icons.monitor_heart_outlined,
      };
}
