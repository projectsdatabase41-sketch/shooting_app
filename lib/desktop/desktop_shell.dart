import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/module/module_gate.dart';
import '../features/knowledge/screens/ai_knowledge_screen.dart';
import '../services/modules_settings.dart';
import '../i18n/i18n.dart';
import '../screens/ai_chat_screen.dart';
import '../screens/ai_settings_screen.dart';
import '../screens/diagnostic_screen.dart';
import '../screens/network_diagnostics_screen.dart';
import '../screens/readers_access_screen.dart';
import '../screens/security_settings_screen.dart';
import '../screens/settings_appearance_screen.dart';
import '../screens/settings_data_screen.dart';
import '../services/app_update_service.dart';
import '../services/sync_status.dart';
import '../state/app_data_store.dart';
import '../state/personalization_view_model.dart';
import 'desktop_home.dart';

/// Оболочка для ПК (Windows/macOS/Linux), по образцу «Nexus Desktop —
/// Unified Wireframe» (rail + sidebar + topbar + панель ИИ + statusbar).
/// На телефоне и в вебе остаётся прежний главный экран с плитками.
bool get isDesktopShell {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;
}

/// Раздел пространства: либо существующая вкладка ([tabId]), либо свой экран.
class _DeskSection {
  final String id;
  final String title;
  final String? tabId;
  final WidgetBuilder? builder;
  const _DeskSection(this.id, this.title, {this.tabId, this.builder});
}

class _DeskSpace {
  final String id;
  final String title;
  final IconData icon;
  final List<_DeskSection> sections;
  const _DeskSpace(this.id, this.title, this.icon, this.sections);
}

/// Зависимости из HomeShell: функция открытия вкладки и экран «Модули»
/// (ему нужны та же модель вкладок и спецификации плиток).
class DesktopShellDeps {
  final Widget Function(String tabId) pageBuilder;
  final Widget? modulesPage;
  const DesktopShellDeps({required this.pageBuilder, this.modulesPage});
}

class DesktopShell extends StatefulWidget {
  final DesktopShellDeps deps;
  const DesktopShell({super.key, required this.deps});

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  String _spaceId = 'home';
  String _sectionId = 'home';
  bool _aiOpen = true;

  @override
  Widget build(BuildContext context) {
    final spaces = _spaces(context);
    final space = spaces.firstWhere((s) => s.id == _spaceId,
        orElse: () => spaces.first);
    final section = space.sections.firstWhere((s) => s.id == _sectionId,
        orElse: () => space.sections.first);

    final Widget content;
    if (space.id == 'home') {
      content = DesktopHome(
        onOpenTab: _openTab,
        onOpenSpace: _goSpace,
      );
    } else if (section.tabId != null) {
      content = KeyedSubtree(
        key: ValueKey('desk-${space.id}-${section.id}'),
        child: widget.deps.pageBuilder(section.tabId!),
      );
    } else if (section.builder != null) {
      content = KeyedSubtree(
        key: ValueKey('desk-${space.id}-${section.id}'),
        child: Builder(builder: section.builder!),
      );
    } else {
      content = const SizedBox.shrink();
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _openSearch,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _openSearch,
      },
      child: Focus(
        autofocus: true,
        // Тёмная тема оболочки задаётся здесь явно: макет ПК тёмный, а
        // основная тема приложения может быть светлой — тогда текст
        // встроенных экранов и ассистента был бы тёмным на тёмном.
        child: Theme(
          data: _deskTheme(),
          child: Scaffold(
          backgroundColor: const Color(0xFF0F1115),
          body: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    _Rail(
                      spaces: spaces,
                      active: _spaceId,
                      onSelect: _goSpace,
                    ),
                    if (space.id != 'home')
                      _Sidebar(
                        space: space,
                        activeSection: section.id,
                        onSelect: (id) => setState(() => _sectionId = id),
                      ),
                    Expanded(
                      child: Column(
                        children: [
                          _Topbar(
                            // Sidebar уже показывает пространство — в верхней
                            // строке только раздел (короче и не дублирует).
                            title: space.id == 'home'
                                ? tr('Главная')
                                : section.title,
                            aiOpen: _aiOpen,
                            onToggleAi: () =>
                                setState(() => _aiOpen = !_aiOpen),
                            onSearch: _openSearch,
                          ),
                          // ClipRect: экраны с AppBackdrop рисуют обои по ширине всего
                          // окна через OverflowBox — без отсечения они залезают на
                          // sidebar и рейку.
                          Expanded(child: ClipRect(child: content)),
                        ],
                      ),
                    ),
                    if (_aiOpen) ...[
                      const VerticalDivider(
                          width: 1, color: Color(0xFF2A2F3A)),
                      SizedBox(
                        width: 340,
                        child: _AiPanel(
                          contextLabel: space.id == 'home'
                              ? tr('Главная')
                              : '${space.title} · ${section.title}',
                          onClose: () => setState(() => _aiOpen = false),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              _Statusbar(
                contextLabel: space.id == 'home' ? tr('Главная') : space.title,
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  ThemeData _deskTheme() => ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F8CFF),
          brightness: Brightness.dark,
          surface: const Color(0xFF171A21),
        ),
        scaffoldBackgroundColor: const Color(0xFF0F1115),
      );

  void _goSpace(String id) {
    final spaces = _spaces(context);
    final space = spaces.firstWhere((s) => s.id == id,
        orElse: () => spaces.first);
    setState(() {
      _spaceId = space.id;
      _sectionId = space.sections.first.id;
    });
  }

  void _openTab(String tabId) {
    final spaces = _spaces(context);
    for (final sp in spaces) {
      for (final sec in sp.sections) {
        if (sec.tabId == tabId) {
          setState(() {
            _spaceId = sp.id;
            _sectionId = sec.id;
          });
          return;
        }
      }
    }
  }

  Future<void> _openSearch() async {
    final spaces = _spaces(context);
    final picked = await showDialog<({String space, String section})>(
      context: context,
      builder: (ctx) => _SearchDialog(spaces: spaces),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _spaceId = picked.space;
      _sectionId = picked.section;
    });
  }

  List<_DeskSpace> _spaces(BuildContext context) {
    final db = context.read<AppDataStore>().db;
    return [
      const _DeskSpace('home', 'Главная', Icons.home_outlined, [
        _DeskSection('home', 'Главная'),
      ]),
      const _DeskSpace('shooting', 'Стрельба', Icons.gps_fixed, [
        _DeskSection('trainings', 'Тренировки', tabId: 'exercises'),
        _DeskSection('shooting-stats', 'Статистика', tabId: 'statistics'),
        _DeskSection('athletes', 'Спортсмены', tabId: 'athletes'),
        _DeskSection('finals', 'Финалы', tabId: 'finals'),
      ]),
      const _DeskSpace('health', 'Здоровье', Icons.favorite_outline, [
        _DeskSection('health-overview', 'Сводка', tabId: 'health'),
        _DeskSection('health-activity', 'Дневник нагрузок', tabId: 'fitness'),
        _DeskSection('health-calories', 'Анализатор калорий', tabId: 'nutrition'),
        _DeskSection('health-medcard', 'Медкарта', tabId: 'medical'),
      ]),
      _DeskSpace('knowledge', 'Знания', Icons.menu_book_outlined, [
        _DeskSection('knowledge-refs', 'Справочники',
            builder: (_) => const AiKnowledgeScreen()),
        const _DeskSection('knowledge-notes', 'Заметки', tabId: 'notes'),
        const _DeskSection('knowledge-drive', 'Google Диск', tabId: 'drive'),
        const _DeskSection('knowledge-pdf', 'PDF-инструменты', tabId: 'pdf'),
        const _DeskSection('knowledge-3d', '3D-модели', tabId: 'viewer'),
      ]),
      const _DeskSpace('communication', 'Общение', Icons.chat_bubble_outline, [
        _DeskSection('comm-chats', 'Чаты', tabId: 'messenger'),
        _DeskSection('comm-news', 'Новости', tabId: 'news'),
      ]),
      _DeskSpace('developer', 'Разработчик', Icons.code, [
        const _DeskSection('dev-services', 'Сервисы', tabId: 'services'),
        _DeskSection('dev-api', 'ИИ-модели',
            builder: (_) => const AiSettingsScreen()),
        _DeskSection('dev-tests', 'Диагностика',
            builder: (_) => const DiagnosticScreen()),
        _DeskSection('dev-network', 'Проверка сети',
            builder: (_) => const NetworkDiagnosticsScreen()),
        _DeskSection('dev-readers', 'Доступ читателям',
            builder: (_) => const ReadersAccessScreen()),
      ]),
      _DeskSpace('settings', 'Настройки', Icons.settings_outlined, [
        _DeskSection('set-appearance', 'Внешний вид',
            builder: (_) => const SettingsAppearanceScreen()),
        _DeskSection('set-ai', 'ИИ-модели',
            builder: (_) => const AiSettingsScreen()),
        _DeskSection('set-data', 'Данные и синхронизация',
            builder: (_) => const SettingsDataScreen()),
        if (widget.deps.modulesPage != null)
          _DeskSection('set-modules', 'Модули',
              builder: (_) => widget.deps.modulesPage!),
        _DeskSection('set-security', 'Безопасность',
            builder: (_) => SecuritySettingsScreen(db: db)),
      ]),
    ];
  }
}

class _Rail extends StatelessWidget {
  final List<_DeskSpace> spaces;
  final String active;
  final void Function(String) onSelect;
  const _Rail({required this.spaces, required this.active, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final top = spaces
        .where((s) => s.id != 'settings' && s.id != 'profile')
        .toList();
    final bottom = spaces.firstWhere((s) => s.id == 'settings',
        orElse: () => spaces.last);
    return Container(
      width: 56,
      color: const Color(0xFF171A21),
      child: Column(children: [
        const SizedBox(height: 10),
        Tooltip(
          message: 'Nexus',
          child: InkWell(
            onTap: () => onSelect('home'),
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                gradient: const LinearGradient(
                    colors: [Color(0xFF4F8CFF), Color(0xFF7CFFB2)]),
              ),
              alignment: Alignment.center,
              child: const Text('N',
                  style: TextStyle(
                      fontWeight: FontWeight.w800, color: Color(0xFF0F1115))),
            ),
          ),
        ),
        const SizedBox(height: 10),
        for (final s in top)
          _railItem(context, s, active == s.id, () => onSelect(s.id)),
        const Spacer(),
        _railItem(context, bottom, active == bottom.id,
            () => onSelect(bottom.id)),
        const SizedBox(height: 10),
      ]),
    );
  }

  Widget _railItem(
      BuildContext context, _DeskSpace s, bool active, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Tooltip(
        message: s.title,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: active ? const Color(0x244F8CFF) : null,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: active
                      ? const Color(0xFF4F8CFF)
                      : const Color(0xFF3A4150)),
            ),
            child: Icon(s.icon,
                size: 19,
                color: active
                    ? const Color(0xFF4F8CFF)
                    : const Color(0xFF9AA0A6)),
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  final _DeskSpace space;
  final String activeSection;
  final void Function(String) onSelect;
  const _Sidebar(
      {required this.space, required this.activeSection, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 240,
      color: const Color(0xFF171A21),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
          child: Text(space.title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        ),
        for (final s in space.sections)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onSelect(s.id),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: activeSection == s.id ? const Color(0x224F8CFF) : null,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(s.title,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: activeSection == s.id
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: activeSection == s.id
                            ? const Color(0xFF4F8CFF)
                            : const Color(0xFFE6E8EC))),
              ),
            ),
          ),
      ]),
    );
  }
}

class _Topbar extends StatelessWidget {
  final String title;
  final bool aiOpen;
  final VoidCallback onToggleAi;
  final VoidCallback onSearch;
  const _Topbar(
      {required this.title,
      required this.aiOpen,
      required this.onToggleAi,
      required this.onSearch});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      decoration: const BoxDecoration(
        color: Color(0xFF171A21),
        border: Border(bottom: BorderSide(color: Color(0xFF2A2F3A))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        Expanded(
          child: Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        ),
        InkWell(
          onTap: onSearch,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 200,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF1F232C),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF2A2F3A)),
            ),
            child: const Row(children: [
              Icon(Icons.search, size: 15, color: Color(0xFF6B7280)),
              SizedBox(width: 6),
              Expanded(
                  child: Text('Поиск по разделам · Ctrl+K',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: Color(0xFF6B7280)))),
            ]),
          ),
        ),
        const SizedBox(width: 10),
        TextButton.icon(
          onPressed: onToggleAi,
          icon: Icon(aiOpen ? Icons.auto_awesome : Icons.auto_awesome_outlined,
              size: 16),
          label: const Text('ИИ', style: TextStyle(fontSize: 12)),
        ),
        ValueListenableBuilder<SyncState>(
          valueListenable: SyncStatus.state,
          builder: (_, s, __) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: s.failed
                      ? const Color(0xFFF31260)
                      : s.running
                          ? const Color(0xFFF5A524)
                          : const Color(0xFF3DD68C),
                ),
              ),
              const SizedBox(width: 6),
              Text(s.running ? s.title : 'Синхронизация',
                  style: const TextStyle(
                      fontSize: 12, color: Color(0xFF9AA0A6))),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _AiPanel extends StatelessWidget {
  final String contextLabel;
  final VoidCallback onClose;
  const _AiPanel({required this.contextLabel, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF171A21),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFF2A2F3A)))),
          child: Row(children: [
            const Icon(Icons.auto_awesome, size: 16, color: Color(0xFF4F8CFF)),
            const SizedBox(width: 8),
            const Expanded(
                child: Text('ИИ-ассистент',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              tooltip: tr('Закрыть'),
              onPressed: onClose,
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Контекст экрана',
                style: TextStyle(fontSize: 10, color: Color(0xFF6B7280))),
            const SizedBox(height: 2),
            Text(contextLabel, style: const TextStyle(fontSize: 12)),
          ]),
        ),
        // Модуль ассистента может быть выключен в «Модулях» — тогда вместо
        // пустой панели честно говорим об этом.
        Expanded(
          child: Builder(builder: (ctx) {
            final gate = DbModuleGate(context.read<AppDataStore>().db);
            if (!gate.isEnabled(AppModule.assistant)) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(tr('Ассистент выключен в «Модулях»'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF9AA0A6))),
                ),
              );
            }
            return const AiChatScreen(embedded: true);
          }),
        ),
      ]),
    );
  }
}

class _Statusbar extends StatelessWidget {
  final String contextLabel;
  const _Statusbar({required this.contextLabel});

  @override
  Widget build(BuildContext context) {
    final locale = context.watch<PersonalizationViewModel>().localeCode;
    final ver = AppUpdateService.appVersion;
    final label = ver.isEmpty ? 'dev' : ver;
    return Container(
      height: 32,
      color: const Color(0xFF171A21),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        const Icon(Icons.circle, size: 7, color: Color(0xFF3DD68C)),
        const SizedBox(width: 6),
        const Text('Онлайн · синхронизировано',
            style: TextStyle(fontSize: 11, color: Color(0xFF9AA0A6))),
        const SizedBox(width: 16),
        Text(contextLabel,
            style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280))),
        const Spacer(),
        Text((locale ?? 'ru').toUpperCase(),
            style: const TextStyle(fontSize: 11, color: Color(0xFF9AA0A6))),
        const SizedBox(width: 12),
        Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF9AA0A6))),
      ]),
    );
  }
}

class _SearchDialog extends StatefulWidget {
  final List<_DeskSpace> spaces;
  const _SearchDialog({required this.spaces});

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  String _q = '';
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results =
        <({String space, String section, String title, IconData icon})>[];
    for (final sp in widget.spaces) {
      for (final sec in sp.sections) {
        final label = sp.id == 'home' ? sp.title : '${sp.title} · ${sec.title}';
        if (_q.isEmpty || label.toLowerCase().contains(_q.toLowerCase())) {
          results.add(
              (space: sp.id, section: sec.id, title: label, icon: sp.icon));
        }
      }
    }
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.only(top: 80, left: 24, right: 24),
      child: SizedBox(
        width: 460,
        height: 420,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: TextField(
              controller: _ctl,
              autofocus: true,
              onChanged: (v) => setState(() => _q = v),
              decoration: const InputDecoration(
                hintText: 'Поиск по разделам…',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: results.length,
              itemBuilder: (ctx, i) => ListTile(
                dense: true,
                leading: Icon(results[i].icon, size: 18),
                title: Text(results[i].title),
                onTap: () => Navigator.pop(
                    ctx, (space: results[i].space, section: results[i].section)),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
