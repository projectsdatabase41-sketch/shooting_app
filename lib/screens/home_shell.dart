import '../gdrive/gdrive_screen.dart';
import '../viewer/step_viewer_screen.dart';
import 'news_screen.dart';
import 'fitness_screen.dart';
import 'health_overview_screen.dart';
import 'health_inbox_screen.dart';
import 'nutrition_screen.dart';
import 'medical_screen.dart';
import '../services/sync_status.dart';
import 'sync_progress_screen.dart';
import 'package:shooting_app/features/knowledge/screens/pdf_tools_screen.dart';
import 'dart:async' show Timer;
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import '../services/screen_buttons.dart';
import '../finals/finals_invite.dart' show FinalsInviteStore;
import '../voice/voice_control.dart';
import '../voice/voice_grammar.dart';
import 'final_room_screens.dart' show offerFinalInvites;
import '../theme/app_transitions.dart';
import '../widgets/tile_backdrop.dart';
import '../widgets/app_backdrop.dart';
import 'package:provider/provider.dart';
import '../logic/ai_context.dart';
import '../models/home_tab_specs.dart';
import '../models/training_session.dart';
import '../services/custom_services_repository.dart';
import '../features/miniapps/mini_app_screen.dart';
import '../features/miniapps/mini_apps_installed_store.dart';
import '../features/home_pc/home_pc_screen.dart';
import '../services/chat_auth_service.dart';
import '../services/chat_background_poll.dart';
import '../services/coach_access_service.dart';
import '../core/module/module_gate.dart';
import '../core/module/spaces.dart';
import '../services/modules_settings.dart';
import '../services/space_settings.dart';
import '../services/whats_new.dart';
import '../services/reminder_service.dart';
import '../state/app_data_store.dart';
import '../state/home_tabs_view_model.dart';
import '../state/personalization_view_model.dart';
import '../widgets/glass_pill.dart';
import '../widgets/home_tabs_bar.dart';
import '../widgets/service_icon_picker.dart';
import '../widgets/assistant_tab.dart';
import '../widgets/role_split.dart';
import 'coach_athletes_screen.dart';
import 'coach_diary_notes_screen.dart';
import 'coach_statistics_screen.dart';
import '../tasks/athlete_tasks_screen.dart';
import '../tasks/coach_tasks_screen.dart';
import 'chat_home_screen.dart';
import '../services/demo_mode.dart';
import 'exercises_screen.dart';
import 'finals_screen.dart';
import 'service_tile_screen.dart';
import 'settings_screen.dart';
import 'settings_services_screen.dart';
import 'statistics_screen.dart';
import 'target_screen.dart';
import 'voice_module_screen.dart';
import '../i18n/i18n.dart';

/// Домашняя оболочка с нижней навигацией. Состав вкладок задают включённые
/// модули (режима «спортсмен / тренер» больше нет). Порядок и видимость каждой
/// вкладки пользователь настраивает сам — долгое нажатие на значок в
/// нижней навигации (см. `HomeTabsBar`) и раздел "Рабочие пространства"
/// в настройках.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final HomeTabsViewModel _tabs;
  late final CustomServicesRepository _services;
  late final MiniAppsInstalledStore _miniApps;
  late final PersonalizationViewModel _personalization;
  ChatBackgroundPoll? _chatPoll;
  Timer? _inviteTimer;

  @override
  void initState() {
    super.initState();
    final db = context.read<AppDataStore>().db;
    // Модуль «Озвучка» добавлен позже остальных (владелец 24.11): id дописывается
    // к общему списку, порядок плитки пользователь расставит сам.
    _tabs = HomeTabsViewModel(db, mode: 'all', allIds: [...allTabIds, voiceTabId], unhidable: unhidableTabs);
    _services = CustomServicesRepository(db);
    _miniApps = MiniAppsInstalledStore(db);
    _personalization = context.read<PersonalizationViewModel>();
    _services.addListener(_onServicesChanged);
    _miniApps.addListener(_onServicesChanged);
    _personalization.addListener(_onServicesChanged);
    _onServicesChanged(); // сервисы, добавленные в прошлой сессии
    // Отзыв 17: напоминания не звенели — будильники терялись после
    // переустановки/перезагрузки. Планируем их при каждом запуске, а не
    // только при открытии экрана напоминаний.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        final repo = ReminderRepository(db);
        final items = repo.list();
        await ReminderService(db).rescheduleAll(items);
        // Отзыв 34: бейдж непрочитанных напоминалок на плитке «Напоминания».
        ReminderUnread.refreshAll(db, items);
      } catch (_) {}
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) WhatsNew.maybeShow(context, db);
    });
    _chatPoll = ChatBackgroundPoll(db, shouldPoll: () {
      if (!ModulesSettings.isOn(db, AppModule.messenger) || ChatHomeScreen.isOpen) return false;
      return true;
    });
    _syncChatPoll();
    ModulesSettings.revision.addListener(_syncChatPoll);
    // Голос: «открой настройки / финалы…», «назад».
    VoiceControl.instance.register(this, {
      VoiceAction.open: (i) {
        final store = context.read<AppDataStore>();
        final id = i.target;
        if (id == null) return null;
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => _pageFor(id, store, _tabs)));
        return tr('Открываю');
      },
      VoiceAction.back: (i) {
        Navigator.of(context).maybePop();
        return tr('Назад');
      },
    });
    // Не действующие приглашения в финал (код со ссылкой) из сообщений стираются — ключи не хранятся.
    try {
      FinalsInviteStore.purge(db);
    } catch (_) {}
  }

  /// Фоновый опрос нужен только при включённом мессенджере и входе в него
  /// (новые установки и тесты таймеров не создают).
  void _syncChatPoll() {
    final db = context.read<AppDataStore>().db;
    final on = ModulesSettings.isOn(db, AppModule.messenger) &&
        ChatAuthService(db).isSignedIn;
    on ? _chatPoll?.start() : _chatPoll?.stop();
    // Приглашения в финал предлагаем принять с любого экрана, а не только в мессенджере.
    _inviteTimer?.cancel();
    _inviteTimer = null;
    if (on) {
      _inviteTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        try {
          FinalsInviteStore.purge(context.read<AppDataStore>().db);
        } catch (_) {}
        if (mounted) offerFinalInvites(context, context.read<AppDataStore>());
      });
    }
  }

  @override
  void dispose() {
    VoiceControl.instance.unregister(this);
    ModulesSettings.revision.removeListener(_syncChatPoll);
    _chatPoll?.stop();
    _inviteTimer?.cancel();
    _services.removeListener(_onServicesChanged);
    _miniApps.removeListener(_onServicesChanged);
    _personalization.removeListener(_onServicesChanged);
    super.dispose();
  }

  /// Плитки сервисов добавляются/убираются во время работы — пересчитываем
  /// набор известных id вкладок.
  void _onServicesChanged() {
    final serviceIds = [
      for (final s in _services.list()) '$serviceTabPrefix${s.id}'
    ];
    final miniAppIds = [
      for (final a in _miniApps.list()) '$miniAppTabPrefix${a.id}'
    ];
    _tabs.setAllIds([...allTabIds, ...serviceIds, ...miniAppIds]);
  }

  Map<String, HomeTabSpec> _specsWithServices() => {
        // Плитка модуля «Озвучка» (владелец 24.11): иконка и подпись здесь,
        // а не в home_tab_specs.dart, чтобы остальные экраны не видели вкладку
        // при выключенном модуле.
        voiceTabId: const HomeTabSpec(icon: Icons.record_voice_over, label: 'Озвучка'),
        ...homeTabSpecs,
        for (final s in _services.list())
          '$serviceTabPrefix${s.id}':
              HomeTabSpec(icon: iconForService(s.iconName), label: s.name),
        for (final a in _miniApps.list())
          '$miniAppTabPrefix${a.id}': HomeTabSpec(
            icon: a.icon.isEmpty
                ? Icons.widgets_outlined
                : iconForService(a.icon),
            label: a.title,
          ),
      };

  /// Какие вкладки сейчас убраны из показа без изменения сохранённых
  /// настроек: модуль выключен, нет данных (у тренера без спортсменов
  /// нечего показывать в статистике и заданиях) и т. п.
  Set<String> _suppressedTabs(AppDataStore store) {
    final db = store.db;
    bool on(AppModule m) => ModuleGate.isOn(db, m);
    final noAthletes = CoachAccessService(db).listAthletes().isEmpty;
    AiContext.notesEnabled = on(AppModule.notes);
    final off = {
      for (final sp in AppSpace.values)
        if (!SpaceSettings.isOn(db, sp)) sp
    };
    return {
      // Всё стрелковое живёт в одном пространстве «Стрельба» (решение
      // владельца 11.12): упражнения, финалы, статистика, задания и спортсмены
      // открываются с его экрана. Отдельные плитки убраны из показа, но id и
      // экраны остались — сохранённые порядок и видимость вкладок не ломаются.
      'finals',
      'statistics',
      'tasks',
      'athletes',
      if (off.contains(AppSpace.shooting)) ...{
        'exercises',
      },
      if (off.contains(AppSpace.communication)) ...{'messenger', 'news'},
      if (off.contains(AppSpace.health)) ...{'health', 'fitness', 'nutrition', 'medical'},
      if (off.contains(AppSpace.ai)) ...{'assistant', 'inbox'},
      if (off.contains(AppSpace.knowledge)) ...{
        'notes',
        'drive',
        'pdf',
        'viewer',
        'services',
      },
      if (!store.isAthlete) 'exercises',
      if (!store.isCoach) 'athletes',
      // Статистика и задания: свои — у спортсмена, спортсменов — у тренера;
      // тренеру без подключённых спортсменов показывать нечего.
      if (!store.isAthlete && (!store.isCoach || noAthletes)) ...{'statistics', 'tasks'},
      if (!on(AppModule.assistant)) 'assistant',
      if (!on(AppModule.messenger)) 'messenger',
      if (!on(AppModule.drive)) 'drive',
      if (!on(AppModule.viewer)) 'viewer',
      if (!on(AppModule.news)) 'news',
      if (!on(AppModule.fitness)) 'fitness',
      if (!on(AppModule.nutrition)) 'nutrition',
      if (!on(AppModule.medical)) 'medical',
      // Отзыв 11: отдельные вкладки здоровья дублировали обзор — оставляем
      // только «Здоровье», модули открываются карточками внутри него.
      'fitness',
      'nutrition',
      'medical',
      // Обзор здоровья показываем, пока включено само пространство: пустой
      // обзор объясняет, что включить, и не оставляет «невидимых» вкладок.
      if (!on(AppModule.pdf)) 'pdf',
      if (!on(AppModule.services)) 'services',
      if (!on(AppModule.notes)) 'notes',
      if (!on(AppModule.voice)) voiceTabId,
      // Финалы — только в режиме разработчика и при включённом модуле.
      if (!on(AppModule.finals)) 'finals',
      if (!on(AppModule.services))
        for (final s in _services.list()) '$serviceTabPrefix${s.id}',
      // «Настройки» живут в шапке справа вверху, а не плиткой.
      'settings',
    };
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppDataStore>();
    final tabs = _tabs;
    tabs.suppressed = _suppressedTabs(store);

    return AnimatedBuilder(
      // И сервисы тоже: переименование не меняет набор вкладок (id те же),
      // а подпись плитки должна обновиться сразу.
      animation: Listenable.merge([tabs, _services, _miniApps, ModulesSettings.revision, SpaceSettings.revision]),
      builder: (context, _) {
        tabs.suppressed = _suppressedTabs(store);
        // Главный экран — один рабочий стол из плиток (страничного режима с
        // нижней навигацией нет): вкладки открываются отдельным экраном по
        // тапу, «Настройки» — шестерёнка в шапке справа вверху.
        final specs = _specsWithServices();
        // Для общей кнопки «Кнопки на экране»: какие разделы доступны и как открыть раздел с любой страницы.
        if (!setEquals(ScreenButtons.suppressed, tabs.suppressed)) {
          ScreenButtons.suppressed = {...tabs.suppressed};
          WidgetsBinding.instance.addPostFrameCallback((_) => ScreenButtons.tabs.value = [...ScreenButtons.tabs.value]);
        }
        ScreenButtons.openTab = (id) {
          if (!context.mounted) return;
          DemoMode.tab = id;
          final icon = specs[id]?.icon;
          final page = icon == null
              ? _pageFor(id, store, tabs)
              : TileBackdropPage(id: id, icon: icon, child: _pageFor(id, store, tabs));
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
        };
        return Scaffold(
          extendBodyBehindAppBar: true,
          // Отзыв 30: окно на adjustNothing, клавиатура сама перекрывает низ —
          // не сжимаем body, иначе в зазоре над клавиатурой видна красная
          // полоса фона (цвет темы).
          resizeToAvoidBottomInset: false,
          appBar: GlassHeader(
              title: const Text('Nexus', style: TextStyle(fontWeight: FontWeight.w600)),
              actions: [
                GlassCircleButton(
                  tooltip: tr('Настройки'),
                  icon: const Icon(Icons.settings_outlined),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => _pageFor('settings', store, tabs))),
                ),
              ]),
          body: AppBackdrop(
            kind: 'home',
            child: Stack(
            children: [
              // Синхронизация — просто текст поверх всего: плитки не сдвигаются.
              Column(
            children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + GlassHeader.height),
                  child: HomeTileGrid(
                    vm: tabs,
                    specs: specs,
                    onSelect: (id) {
                      DemoMode.tab = id; // для отзывов в режиме «Демо»
                      final icon = specs[id]?.icon;
                      final page = icon == null
                          ? _pageFor(id, store, tabs)
                          : TileBackdropPage(id: id, icon: icon, child: _pageFor(id, store, tabs));
                      final from = TileOpen.rect;
                      if (AnimSettings.enabled && AnimSettings.type == AnimType.morph && icon != null && from != null) {
                        Navigator.of(context).push(MorphRoute(page: page, icon: icon, from: from));
                      } else {
                        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
              if (store.isBackgroundSyncing)
                Positioned(
                  top: MediaQuery.paddingOf(context).top + GlassHeader.height + 2,
                  left: 0,
                  right: 0,
                  child: const IgnorePointer(child: _SyncBanner()),
                ),
              // Кнопка-индикатор облачной синхронизации: пока идёт — облачко
              // с кольцом по контуру, после завершения — галочка на пару
              // секунд. Тап открывает страницу прогресса (отзыв 18.11, 11:08).
              Positioned(
                right: 16,
                bottom: 24,
                child: ValueListenableBuilder<SyncState>(
                  valueListenable: SyncStatus.state,
                  builder: (context, s, _) => s.visible
                      ? SyncBadge(
                          state: s,
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const SyncProgressScreen())),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
              // Отзыв 30 (Синий): непрозрачная заглушка ровно на область
              // клавиатуры — перекрывает Wallpaper/AppBackdrop (красная
              // полоса внизу над клавиатурой).
              if (MediaQuery.viewInsetsOf(context).bottom > 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: MediaQuery.viewInsetsOf(context).bottom,
                  child: ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor),
                ),
            ],
          ),
          ),
        );
      },
    );
  }

  // `HomeTabsViewModel` передаётся явно, а не через Provider — экран
  // настроек открывается через `Navigator.push` НА КОРНЕВОЙ навигатор
  // приложения (у HomeShell нет своего), а Provider, объявленный внутри
  // поддерева HomeShell, пушнутому поверх всего маршруту не виден
  // (см. `SettingsModulesScreen`).
  Widget _pageFor(String id, AppDataStore store, HomeTabsViewModel tabs) {
    // Контекст «спортсмен / тренер» определяется вкладкой, а не режимом.
    store.setContextSilently(coachTabSet.contains(id) ? WorkMode.coach : WorkMode.athlete);
    if (id.startsWith(serviceTabPrefix)) {
      final service = _services.byId(id.substring(serviceTabPrefix.length));
      if (service != null)
        return ServiceTileScreen(service: service, repo: _services);
    }
    if (id.startsWith(miniAppTabPrefix)) {
      return MiniAppScreen(
        appId: id.substring(miniAppTabPrefix.length),
        store: _miniApps,
        db: store.db,
      );
    }
    return switch (id) {
      // Запущена тренировка — плитка открывает её (мишень), иначе список
      // упражнений (решение пользователя: отдельная «Мишень» без
      // тренировки бесполезна).
      'exercises' => _ActiveTargetTab(key: ValueKey(_activeSessionKey(store))),
      'statistics' => RoleSplit(
          athlete: (top) => StatisticsScreen(top: top),
          coach: (top, id) => CoachStatisticsScreen(key: ValueKey(id), athleteId: id, top: top)),
      'tasks' => RoleSplit(
          perAthlete: false,
          athlete: (top) => AthleteTasksScreen(top: top),
          coach: (top, _) => CoachTasksScreen(top: top)),
      'athletes' => const CoachAthletesScreen(),
      // Чат с ассистентом без привязки к тренировке (решение
      // пользователя: «чат с ИИ без выбора тренировок, на главный
      // экран»). Тот же экран открывается и из шапки мишени, но там —
      // с контекстом конкретной тренировки.
      'assistant' => const AssistantTab(),
  'inbox' => const HealthInboxScreen(),
      'notes' => const CoachDiaryNotesScreen(),
      'finals' => const FinalsScreen(),
      'drive' => const GDriveScreen(),
      // Единый экран 3D-модуля: вьюер + кнопка «Каталог» окошком
      // (владелец 24.11: «не в виде 2 разных страниц»).
      'viewer' => const StepViewerScreen(),
      'news' => const NewsScreen(),
      'health' => const HealthOverviewScreen(),
      'fitness' => const FitnessScreen(),
      'nutrition' => const NutritionScreen(),
      'medical' => const MedicalScreen(),
      'pdf' => const PdfToolsScreen(),
      'services' => SettingsServicesScreen(repo: _services),
      'homepc' => HomePcScreen(db: store.db),
      // Экран модуля озвучки: движок (пакет/ИИ/TTS) и скачивание пакетов.
      voiceTabId => VoiceModuleScreen(db: store.db),
      'messenger' => ChatHomeScreen(
          onClose: null),
      _ => SettingsScreen(homeTabs: tabs, services: _services, miniApps: _miniApps),
    };
  }

  String _activeSessionKey(AppDataStore store) {
    final active = store.sessions.where((s) =>
        s.status == SessionStatus.running || s.status == SessionStatus.paused);
    return active.isEmpty ? 'none' : active.first.id;
  }
}

/// Центральная вкладка "Мишень" — показывает активную (running/paused)
/// тренировку, если она есть, иначе предлагает начать новую с вкладки
/// "Тренировка" (раздел 5.1 ТЗ: тренер не создаёт тренировки — это
/// действие спортсмена).
class _ActiveTargetTab extends StatefulWidget {
  const _ActiveTargetTab({super.key});

  @override
  State<_ActiveTargetTab> createState() => _ActiveTargetTabState();
}

class _ActiveTargetTabState extends State<_ActiveTargetTab> {

  @override
  Widget build(BuildContext context) {
    // Пока сверху открыт другой экран (в т.ч. тренировка из истории), встроенная
    // вкладка не должна держать второй TargetViewModel: два экземпляра писали
    // одну сессию и теряли выстрелы (отзыв 02.12).
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
      return const ExercisesScreen();
    }
    final store = context.watch<AppDataStore>();
    final active = store.sessions.where(
      (s) =>
          s.status == SessionStatus.running || s.status == SessionStatus.paused,
    );
    if (active.isEmpty) {
      // Тренировку только что завершили прямо здесь: не выбрасываем человека
      // в список тренировок, а возвращаем на главный экран (отзыв 16.11:
      // «нажал финиш, назад-назад — открываются тренировки, так не логично»).
      // Отзыв 01.12: после «Стоп» этот pop вытаскивал наружу ещё одну
      // тренировку. Просто показываем список упражнений, без навигации.
      return const ExercisesScreen();
    }
    final session = active.first;
    final exercise = store.exerciseFor(session);
    if (exercise == null) {
      return Scaffold(body: Center(child: Text(tr('Упражнение не найдено'))));
    }
    // Отзыв 05.12: стрелка «назад» из тренировки вела в список тренировок,
    // а оттуда снова в ту же тренировку. Показываем список упражнений —
    // он выше по дереву.
    return TargetScreen(
      session: session,
      exercise: exercise,
      embedded: true,
      onExit: () => Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const ExercisesScreen()),
      ),
    );
  }
}

/// Тонкая полоса поверх любой вкладки, пока идёт автосинхронизация после
/// завершения тренировки — предупреждает не выключать телефон посреди
/// записи (пункт 7 списка правок).
class _SyncBanner extends StatelessWidget {
  const _SyncBanner();

  @override
  Widget build(BuildContext context) => Center(
        child: Text(
          tr('Синхронизация с облаком…'),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).hintColor,
            shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
          ),
        ),
      );
}

/// Кнопка-индикатор облачной синхронизации: во время работы — облачко с
/// кольцом по контуру, после завершения — галочка на пару секунд. Тап
/// открывает страницу прогресса; сама синхронизация от экрана не зависит.
class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key, required this.state, required this.onTap});

  final SyncState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final icon = state.failed
        ? Icons.error_outline
        : state.running
            ? (state.kind == 'push'
                ? Icons.cloud_upload_outlined
                : Icons.cloud_download_outlined)
            : Icons.check;
    return Material(
      color: cs.primary.withValues(alpha: 0.9),
      shape: const CircleBorder(),
      elevation: 4,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 52,
          height: 52,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (state.running)
                const SizedBox(
                  width: 44,
                  height: 44,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              Icon(icon, size: 24, color: cs.onPrimary),
            ],
          ),
        ),
      ),
    );
  }
}
