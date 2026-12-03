import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../i18n/i18n.dart';
import '../../services/local_db_service.dart';
import '../../services/modules_settings.dart';
import '../../state/app_data_store.dart';

/// Проверка включённости модуля. Интерфейс нужен, чтобы тесты и будущие
/// модули не зависели от статического `ModulesSettings`.
abstract class ModuleGate {
  bool isEnabled(AppModule module);

  /// Единственная точка проверки для UI и фоновых обработчиков.
  /// Новые кнопки/экраны должны спрашивать здесь, а не звать
  /// `ModulesSettings` напрямую — иначе появляются «забытые» кнопки.
  static bool isOn(LocalDbService db, AppModule module) =>
      ModulesSettings.isOn(db, module);

  static bool isOnContext(BuildContext context, AppModule module) =>
      isOn(context.read<AppDataStore>().db, module);
}

/// Гейт по флагам в локальной базе (настройки модулей).
class DbModuleGate implements ModuleGate {
  final LocalDbService db;
  const DbModuleGate(this.db);

  @override
  bool isEnabled(AppModule module) => ModulesSettings.isOn(db, module);
}

/// Гейт, который всегда всё разрешает: для тестов и «ядра».
class AlwaysOnGate implements ModuleGate {
  const AlwaysOnGate();
  @override
  bool isEnabled(AppModule module) => true;
}

/// Обёртка экрана модуля: если модуль выключен, показывает заглушку вместо
/// содержимого. Так закрываются все пути открытия экрана, включая прямые
/// `Navigator.push` — именованных маршрутов в приложении нет.
class ModuleGuard extends StatelessWidget {
  final AppModule module;
  final Widget child;
  final ModuleGate? gate;
  const ModuleGuard({
    super.key,
    required this.module,
    required this.child,
    this.gate,
  });

  @override
  Widget build(BuildContext context) {
    final g = gate ?? DbModuleGate(context.read<AppDataStore>().db);
    if (g.isEnabled(module)) return child;
    return ModuleDisabledScreen(module: module);
  }
}

/// Экран «модуль отключён» с возвратом. Данные не удаляются.
class ModuleDisabledScreen extends StatelessWidget {
  final AppModule module;
  const ModuleDisabledScreen({super.key, required this.module});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Модуль отключён'))),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.extension_off_outlined,
                  size: 48, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(
                tr('Этот раздел выключен в настройках модулей.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                tr('Включите модуль, чтобы пользоваться им снова. Данные не удалены.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(tr('Назад')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
