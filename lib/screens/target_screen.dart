import '../widgets/glass_route.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../widgets/ai_gate.dart';
import 'focus_training_screen.dart';
import '../voice/clock_shot.dart';
import '../voice/voice_control.dart';
import '../voice/voice_grammar.dart';
import 'package:uuid/uuid.dart';
import 'package:provider/provider.dart';
import '../logic/ai_context.dart';
import '../logic/stance_plan.dart';
import '../logic/display_profile.dart';
import '../logic/series_layout.dart';
import '../logic/shot_photo_detection.dart';
import '../models/exercise.dart';
import '../models/comment.dart';
import '../models/target_face.dart';
import '../models/training_session.dart';
import '../models/workspace_page.dart';
import '../state/app_data_store.dart';
import '../state/target_view_model.dart';
import '../state/workspace_view_model.dart';
import '../widgets/analytics_panel.dart';
import '../widgets/comments_thread.dart';
import '../widgets/finished_edit_exit_dialog.dart';
import '../widgets/glass_pill.dart';
import '../widgets/raised_3d_button.dart';
import '../widgets/shot_list_sheet.dart';
import '../widgets/athlete_coach_chat.dart';
import '../widgets/shot_wheel.dart';
import '../widgets/stance_icon.dart';
import '../services/comments_repository.dart';
import '../core/module/module_gate.dart';
import '../services/modules_settings.dart';
import '../logic/friendly_error.dart' show friendlyError, friendlyErrorDevMode;
import '../services/shot_note_templates.dart';
import '../widgets/target_canvas.dart';
import 'ai_chat_screen.dart';
import 'photo_scan_screen.dart';
import '../i18n/i18n.dart';

part 'target_parts/sections.dart';

part 'target_parts/shot_note_bar.dart';
part 'target_parts/action_bars.dart';
part 'target_parts/side_pill_blink.dart';

part 'target_parts/shots_list_section.dart';
part 'target_parts/statistics_page.dart';
part 'target_parts/series_column.dart';

/// Рабочий стол тренировки.
///
/// Устроен как домашний экран Android (решение пользователя): страницы
/// листаются свайпом, порядок меняется перетаскиванием, лишние
/// прячутся. Мишень — одна из страниц, а не единственный экран.
///
/// Что осталось НЕПОДВИЖНЫМ поверх страниц: название упражнения,
/// пауза/завершение и таймеры. Пользователь просил именно так — эти
/// кнопки нужны в любой момент, независимо от того, на какой странице
/// он сейчас, и уезжать вместе со свайпом им нельзя.
///
/// Имя класса прежнее (`TargetScreen`), чтобы не переписывать три места
/// вызова: снаружи это по-прежнему «открыть тренировку».
class TargetScreen extends StatelessWidget {
  final TrainingSession session;
  final Exercise exercise;
  final bool isOwnSession;
  final bool embedded;

  /// Что сделать по стрелке «назад». Для встроенной вкладки — показать
  /// список упражнений, а не возвращаться в список тренировок.
  final VoidCallback? onExit;

  const TargetScreen({
    super.key,
    required this.session,
    required this.exercise,
    this.isOwnSession = true,
    this.embedded = false,
    this.onExit,
  });

  @override
  Widget build(BuildContext context) {
    final store = context.read<AppDataStore>();
    final face = TargetFace.byCode(exercise.targetFaceCode);
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<TargetViewModel>(
          create: (_) => TargetViewModel(
            store: store,
            session: session,
            exercise: exercise,
            face: face,
            isOwnSession: isOwnSession,
          ),
        ),
        // Раскладка рабочего стола — общая для всех тренировок, но
        // объект создаётся здесь: держать его в корне приложения ради
        // одного экрана незачем, а состояние он читает из базы.
        ChangeNotifierProvider<WorkspaceViewModel>(
          create: (_) => WorkspaceViewModel(store.db),
        ),
      ],
      child: _WorkspaceBody(embedded: embedded, onExit: onExit),
    );
  }
}

/// Мишень этапа задания: только мишень, кнопка выстрела и колесо — без
/// рабочего стола и управления тренировкой. Выстрелы не сохраняются в
/// тренировки ([TargetViewModel.detached]); [onChanged] отдаёт сессию наружу
/// после каждого изменения (задание собирает выстрелы само).
class TaskTargetPanel extends StatelessWidget {
  final TrainingSession session;
  final Exercise exercise;
  final ValueChanged<TrainingSession> onChanged;

  const TaskTargetPanel(
      {super.key,
      required this.session,
      required this.exercise,
      required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final store = context.read<AppDataStore>();
    return ChangeNotifierProvider<TargetViewModel>(
      create: (_) {
        final vm = TargetViewModel(
          store: store,
          session: session,
          exercise: exercise,
          face: TargetFace.byCode(exercise.targetFaceCode),
          detached: true,
        );
        if (vm.session.status != SessionStatus.running) vm.start();
        vm.addListener(() => onChanged(vm.session));
        return vm;
      },
      child: const _TargetPage(),
    );
  }
}

class _WorkspaceBody extends StatefulWidget {
  /// Экран открыт внутри главного экрана (вкладка), а не отдельным маршрутом:
  /// тогда после завершения тренировки его закрывает сам главный экран.
  final bool embedded;
  final VoidCallback? onExit;
  const _WorkspaceBody({this.embedded = false, this.onExit});

  @override
  State<_WorkspaceBody> createState() => _WorkspaceBodyState();
}

/// Порог «центрального» выстрела: не ниже этого значения десятых
/// (отзыв 28.11: «центральные — то, что больше определённого габарита»).
const double _centralScore = 10.3;

class _WorkspaceBodyState extends State<_WorkspaceBody> {
  /// Прокрутка мишени. На десктопе листает колонку мишени, на телефоне —
  /// всю страницу целиком: мишень, переключатель и раздел едут вместе
  /// (отзыв 23.11 №2). Отдельно мишень больше не закреплена нигде.
  final _scroll = ScrollController();

  /// Прокрутка выбранного раздела на десктопе. На телефоне не используется —
  /// там страница одна. Отдельный контроллер от [_scroll]: иначе переключение
  /// раздела дёргало бы мишень, а «перейти к мишени» из общего списка
  /// сбрасывало бы позицию раздела.
  final _sectionScroll = ScrollController();

  /// Какой раздел показан под переключателем.
  ///
  /// Хранится в состоянии экрана, а не в базе: это временный вид, а не
  /// настройка рабочего стола. `null` — раздел ещё не выбран, тогда работает
  /// значение по умолчанию (см. [_selectedBottom]).
  WorkspacePage? _bottomPage;

  /// Мобильная раскладка и высота мишени в ней: выставляются в build из
  /// LayoutBuilder, оттуда их читает [_selectBottom].
  bool _mobileLayout = false;
  double _mobileTargetH = 0;

  /// Максимальный размер мишени на десктоп/веб (фиксированный лимит, px).
  // ignore: unused_field
  static const double _maxTargetSizeDesktop = 720.0;


  @override
  void initState() {
    super.initState();
    // Голос: команды тренировки действуют, пока открыт этот экран.
    final vm = context.read<TargetViewModel>();
    VoiceControl.instance.register(this, mode: VoiceMode.training, {
      VoiceAction.placeShot: (i) {
        if (!vm.canAddShotNow) return tr('Сначала начните тренировку');
        final (x, y) = pointForScore(vm.face, i.score!, i.hour!);
        vm.addShotAt(x, y);
        final note = i.text;
        if (note != null && note.isNotEmpty) {
          final store = context.read<AppDataStore>();
          final shot = vm.session.shots.last;
          CommentsRepository(store.db).add(Comment(
            id: const Uuid().v4(),
            sessionId: vm.session.id,
            level: CommentLevel.shot,
            shotId: shot.id,
            authorRole: store.workMode == WorkMode.coach
                ? AuthorRole.coach
                : AuthorRole.athlete,
            text: note,
            createdAt: DateTime.now(),
          ));
          vm.noteExternalEdit();
        }
        return tr('Выстрел {s} на {h} ч',
                {'s': (i.score!).toStringAsFixed(1), 'h': i.hour!.round()}) +
            (note == null || note.isEmpty ? '' : tr(' — заметка сохранена'));
      },
      VoiceAction.trainingStart: (i) {
        if (!vm.canEdit) return tr('Тренировку сейчас начать нельзя');
        vm.start();
        return tr('Тренировка начата');
      },
      VoiceAction.trainingPause: (i) {
        vm.pause();
        return tr('Пауза');
      },
      VoiceAction.trainingResume: (i) {
        vm.resume();
        return tr('Продолжаем');
      },
      VoiceAction.trainingFinish: (i) async {
        // Завершение подтверждается на экране: ошибка распознавания не должна закрыть тренировку.
        final ok = await showGlassDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('Завершить тренировку?')),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(tr('Отмена'))),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(tr('Завершить'))),
            ],
          ),
        );
        if (ok == true) {
          vm.finish();
          if (!widget.embedded && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(tr('Тренировка завершена'))));
            Navigator.of(context).maybePop();
          }
        }
        return ok == true ? tr('Тренировка завершена') : tr('Отменено');
      },
      VoiceAction.undoShot: (i) {
        if (vm.session.shots.isEmpty) return tr('Выстрелов нет');
        vm.undoLastShot();
        return tr('Последний выстрел отменён');
      },
      VoiceAction.focusMode: (i) {
        FocusTrainingScreen.open(context);
        return tr('Режим концентрации');
      },
      VoiceAction.addNote: (i) {
        final text = i.text;
        if (text == null || text.isEmpty) {
          return tr('Скажите: «заметка» и текст');
        }
        final store = context.read<AppDataStore>();
        final shot = vm.selectedShot ??
            (vm.session.shots.isEmpty ? null : vm.session.shots.last);
        CommentsRepository(store.db).add(Comment(
          id: const Uuid().v4(),
          sessionId: vm.session.id,
          level: shot == null ? CommentLevel.session : CommentLevel.shot,
          shotId: shot?.id,
          authorRole: store.workMode == WorkMode.coach
              ? AuthorRole.coach
              : AuthorRole.athlete,
          text: text,
          createdAt: DateTime.now(),
        ));
        vm.noteExternalEdit();
        return tr('Заметка сохранена');
      },
    });
  }

  @override
  void dispose() {
    VoiceControl.instance.unregister(this);
    _scroll.dispose();
    _sectionScroll.dispose();
    super.dispose();
  }

  /// Выбранный раздел под переключателем.
  ///
  /// По умолчанию — «Статистика», если она доступна и в тренировке есть
  /// зачётные выстрелы: сразу после серии стрелок смотрит разбор, а не
  /// пустой список (решение владельца, отзывы 22.11). Иначе — первый
  /// доступный раздел; нет ни одного — `null`, тогда показываем подсказку.
  WorkspacePage? _selectedBottom(
      List<WorkspacePage> bottomPages, TargetViewModel vm) {
    final picked = _bottomPage;
    if (picked != null && bottomPages.contains(picked)) return picked;
    if (bottomPages.isEmpty) return null;
    if (bottomPages.contains(WorkspacePage.statistics) &&
        vm.session.countingShots.isNotEmpty) {
      return WorkspacePage.statistics;
    }
    return bottomPages.first;
  }

  /// Выбрать раздел полосой-переключателем.
  void _selectBottom(WorkspacePage page) {
    if (_bottomPage == page) return;
    setState(() => _bottomPage = page);
    // Раздел открывается сверху: без сброса он появлялся бы на середине
    // прокрутки предыдущего, и казалось бы, что открылось не то.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_mobileLayout) {
        // Мобильный: страница одна (отзыв 23.11 №2), поэтому «открыть
        // раздел целиком» — прокрутить мишень за верх экрана; раздел стоит
        // сразу под ней и виден с самого начала.
        if (_scroll.hasClients) {
          _scroll.animateTo(
              math.min(_mobileTargetH, _scroll.position.maxScrollExtent),
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut);
        }
      } else if (_sectionScroll.hasClients) {
        _sectionScroll.jumpTo(0);
      }
    });
  }

  /// Тело одного выбранного раздела — то же, что раньше было в общей ленте.
  /// [scroll] — куда передаётся перетаскивание за заголовок раздела: на
  /// десктопе это внутренний скролл раздела, на телефоне — общая прокрутка
  /// страницы (отзыв 23.11 №2).
  Widget _bottomSection(
      WorkspacePage page, TargetViewModel vm, double sectionH,
      {required ScrollController scroll}) {
    // Статистика — плоский блок без вложенного скролла (решение владельца:
    // разбор листается одной страницей, а не окошком внутри окошка).
    if (page == WorkspacePage.statistics) {
      return _StatisticsSection(
        title: page.title,
        child: _pageBody(page, vm),
      );
    }
    // Выстрелы — тоже плоский: список строк по сериям сам тянется вниз,
    // внутренней прокрутки ему не нужно (отзыв 23.11 №1 — «список выстрелов
    // / номер, значение, стрелочкой, серия n, сумма»).
    if (page == WorkspacePage.shots) {
      return _StatisticsSection(
        title: page.title,
        child: SingleChildScrollView(reverse: true, padding: const EdgeInsets.only(top: 24, bottom: 32), child: _ShotsListSection(vm: vm)),
      );
    }
    // Остальные разделы — в рамке фиксированной высоты: у ассистента,
    // заметок и чата с тренером своя внутренняя прокрутка.
    Widget body = _pageBody(page, vm);
    if (page == WorkspacePage.notes) {
      // У ленты заметок подсветку нажатия гасим: сама лента — не кнопка, а
      // «блик» от касания на полупрозрачных пузырях читался ровно как жалоба
      // «комментарии к тренировке становятся фиолетовыми при пролистывании»
      // (отзывы 22.11, №16). Фон под лентой уже непрозрачный — см. _Section.
      body = Theme(
        data: Theme.of(context).copyWith(
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
        ),
        child: body,
      );
    }
    return _Section(
      title: page.title,
      height: sectionH,
      scroll: scroll,
      child: body,
    );
  }

  /// Прокрутка одного выбранного раздела.
  ///
  /// Индикатор перетаскивания за край выключен намеренно: при коротком
  /// разделе он «заливал» его просвечивающим цветом темы — отзыв 22.11
  /// «комментарии к тренировке становятся фиолетовыми при пролистывании».
  // ignore: unused_element
  Widget _sectionScrollView({required Widget child}) => ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
        child: SingleChildScrollView(
          controller: _sectionScroll,
          physics: const ClampingScrollPhysics(),
          child: child,
        ),
      );

  /// Подсказка вместо раздела: все разделы скрыты в «Разделах», а пустое
  /// место под мишенью выглядело бы поломкой.
  Widget _noSectionsHint() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            tr('Разделы скрыты. Включите нужные в меню «Разделы».'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );

  void _jumpTo(WorkspacePage page) {
    // «Перейти к мишени» — прокрутить страницу в начало: мишень первая
    // колонка/блок, и на обеих раскладках она открывается прокруткой вверх
    // (на телефоне страница одна — отзыв 23.11 №2).
    if (page == WorkspacePage.target) {
      if (_scroll.hasClients) {
        _scroll.animateTo(0,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut);
      }
      return;
    }
    // Остальные разделы показывает переключатель — «перейти» значит выбрать.
    _selectBottom(page);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TargetViewModel>();
    final workspace = context.watch<WorkspaceViewModel>();
    // Страница «Тренер» нужна, только если кому-то выдан доступ (есть тренер).
    final hasCoach =
        context.watch<AppDataStore>().shareGrants.any((g) => g.isActive);
    final pages = [
      for (final p in workspace.visible)
        if (p != WorkspacePage.coach || hasCoach) p
    ];
    // ShotListSheet живёт в своём разделе и не видит нашу прокрутку — просит перейти к мишени
    // через вью-модель.
    vm.onJumpToTargetRequested = () => _jumpTo(WorkspacePage.target);

    // Отзыв владельца 26.11: горизонтальный режим — как в финале. Шапку
    // убираем, мишень слева, вертикальное колесо между мишенью и списком
    // выстрелов, выстрелы справа, серии — снизу.
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;


    return PopScope(
      // Если завершённая тренировка была разблокирована и что-то поправили, выход спрашивает —
      // применить правки или вернуть как было (решение пользователя, часть 12).
      canPop: !vm.hasUnsavedFinishedEdits,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleFinishedEditExit(context, vm);
      },
      child: Scaffold(
        // Отзыв владельца 26.11: в горизонтали шапку убираем (как в финале),
        // управление — круглыми кнопками слева.
        appBar: null,
        // Плотный фон экрана (отзыв по фото 15:27): полупрозрачные карточки
        // раздела просвечивали обои, и вся область от мишени до «Тренера»
        // выглядела сиреневой маской. Мишень и списки теперь на своём фоне.
        body: ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: Column(
          children: [
            // Управление тренировкой — над разделами и неподвижно.
            // В горизонтали шапки нет вовсе (отзыв 27.11): время внизу слева.
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  // Определяем, десктоп/веб ли это (широкий экран).
                  // Профиль отображения (28.11): веб с телефона идёт по
                  // мобильной вёрстке, как Android; десктоп — по широкой.
                  final isDesktopOrWeb = Display.isDesktopLayout;

                  // Разделы под переключателем. Мишень в список кнопок не
                  // попадает — она закреплена сверху. Пустую статистику не
                  // рисуем даже кнопкой: зачётных выстрелов нет, показывать
                  // нечего (правило было и в длинной ленте).
                  final bottomPages = <WorkspacePage>[
                    for (final p in pages)
                      if (p != WorkspacePage.target &&
                          !(p == WorkspacePage.statistics &&
                              vm.session.countingShots.isEmpty))
                        p,
                  ];
                  final selected = _selectedBottom(bottomPages, vm);
                  // Рамке раздела нужна фиксированная высота: у выстрелов,
                  // ассистента, заметок и чата с тренером своя прокрутка.
                  final sectionH = math.max(380.0, box.maxHeight * 0.75);

                  // Горизонталь на телефоне/планшете — как финал (отзыв 26.11).
                  if (!isDesktopOrWeb && landscape && box.maxWidth >= 600) {
                    return _wideTraining(context, vm, box);
                  }

                  // Портрет телефона — своя раскладка из макета 28.11.
                  if (Display.isPhoneLayout && !landscape) {
                    return _portraitTraining(context, vm, box);
                  }

                  // Веб/десктоп (отзыв 28.11): та же раскладка, что на
                  // Android в горизонтали — справа список выстрелов, а не
                  // выбранный раздел.
                  if (isDesktopOrWeb) {
                    return _wideTraining(context, vm, box);
                  }

                  // Мобильный (отзыв 23.11 №2): ОДНА общая прокрутка —
                  // мишень, переключатель и выбранный раздел едут вместе.
                  // Раньше мишень была закреплена, а раздел листался отдельной
                  // лентой: после фиксации мишени под ним оставалось ~30%
                  // экрана и листать было нельзя («ничего не видно»). Теперь
                  // мишень при листании уходит вверх, и раздел открывается
                  // целиком — как в прежнем режиме длинной ленты, только
                  // показывается один выбранный раздел.
                  const double switcherH = _SectionsSwitcher.totalHeight;
                  const double barsSlack = 24; // запас на высоту панелей
                  final double barsH = vm.face.hitMiss ? 190 : 130;
                  // База высоты мишени — видимая область без панелей и
                  // полосы переключателя (раздел больше не резервирует место:
                  // страница листается целиком).
                  final double available =
                      box.maxHeight - switcherH - barsH - barsSlack;
                  // В узкой альбомной ориентации (высота ~360–430) даже без
                  // раздела места мало, потому базой служит доля высоты.
                  final double baseH =
                      available < 160 ? box.maxHeight * 0.55 : available;
                  // Отзыв 23.11 №1: блок мишени меньше на 30% (× 0.7), с
                  // жёсткими границами 160…720, чтобы мишень не исчезала
                  // совсем и не разрасталась на планшете.
                  final double targetH = (baseH * 0.7).clamp(160.0, 720.0);
                  _mobileLayout = true;
                  _mobileTargetH = targetH;
                  return SingleChildScrollView(
                    controller: _scroll,
                    physics: vm.isEditing || vm.multiTouch
                        ? const NeverScrollableScrollPhysics()
                        : const ClampingScrollPhysics(),
                    child: Column(
                      children: [
                        _TargetPage(height: targetH),
                        if (bottomPages.isNotEmpty)
                          _SectionsSwitcher(
                            pages: bottomPages,
                            selected: selected,
                            onSelect: _selectBottom,
                          ),
                        if (selected == null)
                          _noSectionsHint()
                        else
                          _bottomSection(selected, vm, sectionH,
                              scroll: _scroll),
                        const SizedBox(height: 24),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
        ),
    );
  }

  /// Горизонтальная раскладка тренировки (отзыв владельца 26.11): мишень
  /// слева, вертикальное колесо выстрелов между мишенью и списком, выстрелы
  /// справа, серии — снизу. Управление — круглыми кнопками слева.
  /// Обратный отсчёт упражнения. После нуля останавливается на 0:00
  /// (раньше уходил в минус: отзыв 26 «Время уходит в минус»).
  String _landscapeTimeLabel(TargetViewModel vm) {
    Duration? total;
    for (final spec in vm.exercise.series) {
      final limit = spec.timeLimit;
      if (limit != null) total = (total ?? Duration.zero) + limit;
    }
    String fmt(Duration d) {
      final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
      final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
      return '${d.inHours > 0 ? '${d.inHours}:' : ''}$m:$s';
    }
    if (total == null) return fmt(vm.elapsed);
    final left = total - vm.elapsed;
    return fmt(left.isNegative ? Duration.zero : left);
  }

  Widget _wideTraining(BuildContext context, TargetViewModel vm, BoxConstraints box) {
    final top = MediaQuery.paddingOf(context).top;
    final bottom = MediaQuery.paddingOf(context).bottom;
    const headerH = 44.0;
    final wheelH =
        math.max(140.0, box.maxHeight - top - bottom - headerH - 8).toDouble();
    final showSeries = box.maxWidth >= 700;
    final pillsW = box.maxWidth >= 900 ? 124.0 : 104.0;
    // Макет 30.11: мишень слева на всю высоту, справа сверху шапка, под ней
    // колесо, список выстрелов, серии и колонка «пилюль».
    return Stack(children: [
      Padding(
      padding: EdgeInsets.fromLTRB(6, top + 4, 6, bottom + 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          flex: 46,
          child: Align(
            // Отзыв 26: мишень всегда по центру по вертикали горизонтали,
            // без рамки-панели — она кажется безграничной, но не залезает
            // на соседние части интерфейса (ограничена своей колонкой).
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.82),
              child: AspectRatio(
                aspectRatio: 1,
                child: _TargetPage(height: wheelH, compact: true),
              ),
            ),
          ),
        ),
        const SizedBox(width: 3),
        Expanded(
          flex: 54,
          child: Column(children: [
            SizedBox(height: headerH, child: _wideHeader(context, vm)),
            const SizedBox(height: 6),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(
                  width: 40,
                  child: Center(
                    child: SizedBox(
                      height: wheelH,
                      child: RotatedBox(
                        quarterTurns: 1,
                        child: SizedBox(
                          width: wheelH,
                          height: 40,
                          child: const _ShotWheelBar(),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  flex: 5,
                  child: _panel(
                    context,
                    radius: 12,
                    child: LayoutBuilder(builder: (ctx2, c2) {
                      final scale = (c2.maxWidth / 280 * 1.1).clamp(1.0, 1.7);
                      return MediaQuery(
                        data: MediaQuery.of(ctx2).copyWith(
                          textScaler: TextScaler.linear(scale),
                        ),
                        child: SingleChildScrollView(
                          reverse: true,
                          child: _ShotsListSection(vm: vm),
                        ),
                      );
                    }),
                  ),
                ),
                if (showSeries) ...[
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 66,
                    child:
                        _panel(context, radius: 12, child: _SeriesColumn(vm: vm)),
                  ),
                ],
                const SizedBox(width: 6),
                SizedBox(width: pillsW, child: _wideRail(context, vm)),
              ]),
            ),
          ]),
        ),
      ]),
      ),
      // Пауза и стоп — отдельные круглые кнопки у правого края, как в
      // мессенджере (отзыв 02.12), а не внутри шапки.
      Positioned(
        top: top + 2,
        right: 6,
        child: Row(children: [
          GlassCircleButton(
            icon: BoldIcon(vm.session.status == SessionStatus.running
                ? Icons.pause
                : Icons.play_arrow),
            tooltip: vm.session.status == SessionStatus.running
                ? tr('Пауза')
                : tr('Продолжить'),
            onTap: vm.session.status == SessionStatus.finished
                ? null
                : () {
                    if (vm.session.status == SessionStatus.notStarted) {
                      vm.start();
                    } else if (vm.session.status == SessionStatus.running) {
                      vm.pause();
                    } else {
                      vm.resume();
                    }
                  },
          ),
          const SizedBox(width: 4),
          GlassCircleButton(
            icon: const BoldIcon(Icons.stop),
            tooltip: tr('Завершить тренировку'),
            onTap: () {
              vm.finish();
              _exitAfterFinish(context);
            },
          ),
        ]),
      ),
    ]);
  }

  /// Выход после завершения: поднимаемся на один уровень (история/список),
  /// а не прыгаем в корень. Встроенная вкладка (canPop == false) остаётся на
  /// главном и сама покажет список, когда сессия станет завершённой.
  void _exitAfterFinish(BuildContext context) {
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.pop();
  }

  /// Шапка тренировки: название + изготовка слева, таймер, пауза и выход.
  Widget _wideHeader(BuildContext context, TargetViewModel vm) {
    final cs = Theme.of(context).colorScheme;
    final plan = StancePlan.forExercise(vm.exercise);
    final stance = plan.stanceFor(vm.currentSeriesNo);
    void back() {
      if (vm.session.status == SessionStatus.finished) {
        _exitAfterFinish(context);
        return;
      }
      vm.pause();
      if (widget.onExit != null) {
        widget.onExit!();
        return;
      }
      Navigator.of(context).maybePop();
    }

    Widget box({required Widget child, double? width}) => Container(
          width: width,
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outlineVariant),
            boxShadow: const [
              BoxShadow(
                  color: Colors.black26, blurRadius: 10, offset: Offset(0, 3)),
            ],
          ),
          child: Center(child: child),
        );

    return Row(children: [
      SizedBox(
        width: 40,
        height: 40,
        child: GlassCircleButton(
          icon: const BoldIcon(Icons.arrow_back),
          tooltip: tr('Назад'),
          onTap: back,
        ),
      ),
      const SizedBox(width: 6),
      box(
        width: 42,
        child: StanceIcon(
          size: 24,
          stance: stance,
          weapon: plan.weapon,
          color: cs.onSurfaceVariant,
          semanticLabel: tr(StancePlan.label(stance)),
        ),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: box(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              vm.exercise.shownName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
            ),
          ),
        ),
      ),
      const SizedBox(width: 6),
      // Отзыв 13: время не должно заходить под кнопку плей/пауза —
      // даём пилюле гибкую ширину и уменьшаем зарезервированное место.
      Flexible(child: vm.session.status == SessionStatus.paused
          ? _Blink(child: _timePill(context, vm))
          : _timePill(context, vm)),
      const SizedBox(width: 84),
    ]);
  }

  Widget _timePill(BuildContext context, TargetViewModel vm) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          _landscapeTimeLabel(vm),
          maxLines: 1,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  /// Панель-карточка: одинаковая рамка и тень для мишени, списка и серий.
  Widget _panel(BuildContext context,
      {required Widget child, double radius = 12, EdgeInsets? padding}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 3)),
        ],
      ),
      child: child,
    );
  }

  /// Левая колонка: кнопки одного размера, равные промежутки.
  /// Правая колонка подписанных «пилюль» (макет 30.11, правки 01.12:
  /// зум после правки, удаление — последним и через пустое место).
  Widget _wideRail(BuildContext context, TargetViewModel vm) {
    void panel(WorkspacePage page) => _openSectionPanel(context, vm, page);
    final fav = _currentFavorite(vm);
    return SingleChildScrollView(
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SidePill(
              icon: fav ? Icons.star : Icons.star_border,
              label: tr('В избранное'),
              onTap: () {
                final shots = vm.session.shots;
                if (shots.isEmpty) return;
                final idx =
                    vm.selectedIndex >= 0 && vm.selectedIndex < shots.length
                        ? vm.selectedIndex
                        : shots.length - 1;
                vm.toggleFavorite(shots[idx].id);
              },
            ),
            if (_moduleOn(context, AppModule.notes))
              _SidePill(
                icon: Icons.sticky_note_2_outlined,
                label: tr('Отметка'),
                onTap: () => panel(WorkspacePage.notes),
              ),
            if (aiModuleOn(context))
              _SidePill(
                icon: Icons.auto_awesome_outlined,
                label: tr('Чат с ИИ'),
                onTap: () => panel(WorkspacePage.assistant),
              ),
            if (_moduleOn(context, AppModule.messenger))
              _SidePill(
                icon: Icons.support_agent,
                label: tr('Чат с тренером'),
                onTap: () => panel(WorkspacePage.coach),
              ),
            _SidePill(
              icon: Icons.center_focus_strong,
              label: tr('Упростить'),
              onTap: () => FocusTrainingScreen.open(context),
            ),
            if (vm.canEditShots)
              _SidePill(
                icon: vm.isEditing
                    ? Icons.remove_red_eye_outlined
                    : Icons.edit_outlined,
                label: vm.isEditing ? tr('Просмотр') : tr('Правка'),
                onTap: () => _toggleEditMode(vm),
              ),
            _SidePill(
              icon: Icons.zoom_in,
              label: tr('Ближе'),
              onTap: () => vm.applyScale(1.25, 0, 0),
            ),
            _SidePill(
              icon: Icons.zoom_out,
              label: tr('Дальше'),
              onTap: () => vm.applyScale(0.8, 0, 0),
            ),
            // Отзыв 27: кнопка «Пропустить пристрелку» — для любой
            // пристрелки (по времени и по готовности), а не только «Match».
            if (vm.isSightingSeries)
              _SidePill(
                icon: Icons.skip_next,
                label: tr('Пропустить пристрелку'),
                onTap: vm.skipSighting,
              ),
            // Пустое место высотой с кнопку, чтобы «Удалить» не нажималось
            // случайно (просьба 01.12).
            const SizedBox(height: 24),
            _SidePill(
              icon: Icons.delete_outline,
              label: tr('Удалить'),
              onTap: () => _confirmUndo(context, vm),
            ),
          ]),
    );
  }

  Future<void> _confirmUndo(BuildContext context, TargetViewModel vm) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Удалить выстрел?')),
        content: Text(tr('Последний выстрел будет удалён. Это действие нельзя отменить.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Удалить'))),
        ],
      ),
    );
    if (ok == true) vm.undoLastShot();
  }

  bool _moduleOn(BuildContext context, AppModule m) =>
      ModuleGate.isOnContext(context, m);

  /// Избран ли текущий (или последний) выстрел — от этого зависит вид звезды
  /// (отзыв 15: «не понятно, активирована ли она»).
  bool _currentFavorite(TargetViewModel vm) {
    final shots = vm.session.shots;
    if (shots.isEmpty) return false;
    final idx = vm.selectedIndex >= 0 && vm.selectedIndex < shots.length
        ? vm.selectedIndex
        : shots.length - 1;
    return shots[idx].isFavorite;
  }

  void _openSectionPanel(
      BuildContext context, TargetViewModel vm, WorkspacePage page) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      // Панель не должна закрываться от прокрутки содержимого и не должна
      // просвечивать обоями (отзывы 02.12: статистика «открывается и
      // закрывается», фиолетовый фильтр в чате тренера).
      enableDrag: false,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (ctx) => ChangeNotifierProvider.value(
        value: vm,
        child: Padding(
          // Отзыв 30.11: клавиатура не перекрывает поле ввода — панель
          // поднимается вместе с ней.
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: FractionallySizedBox(
            heightFactor: 0.92,
            child: Column(children: [
              // Отзыв 15: подпись раздела и стрелку «свернуть» из таких окон
              // убрали — остаётся только ручка перетаскивания и содержимое.
              Expanded(child: _pageBody(page, vm)),
            ]),
          ),
        ),
      ),
    );
  }


  /// Портрет: мишень сверху, горизонтальное колесо, список выстрелов слева,
  /// серии и таймер справа, кнопки — правой колонкой (макет 28.11).
  Widget _portraitTraining(
      BuildContext context, TargetViewModel vm, BoxConstraints box) {
    final top = MediaQuery.paddingOf(context).top;
    final bottom = MediaQuery.paddingOf(context).bottom;
    const headerH = 44.0;
    final targetH = math.max(180.0, (box.maxHeight - top - bottom - headerH - 40) * 0.42);
    final railW = 44.0;
    return Stack(children: [
      Padding(
        padding: EdgeInsets.fromLTRB(6, top + 4, 6, bottom + 4),
        child: Column(children: [
          SizedBox(height: headerH, child: _wideHeader(context, vm)),
          const SizedBox(height: 6),
          Center(
            child: SizedBox(
              height: targetH,
              child: AspectRatio(
                aspectRatio: 1,
                child: _panel(context,
                    radius: 14,
                    child: _TargetPage(height: targetH, compact: true)),
              ),
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(height: 32, child: const _ShotWheelBar()),
          const SizedBox(height: 4),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                flex: 6,
                child: _panel(
                  context,
                  radius: 12,
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: const TextScaler.linear(1.25),
                    ),
                    child: SingleChildScrollView(reverse: true, padding: const EdgeInsets.only(top: 24, bottom: 32), child: _ShotsListSection(vm: vm)),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 3,
                child: _panel(context, radius: 12, child: _SeriesColumn(vm: vm)),
              ),
              const SizedBox(width: 4),
              SizedBox(width: railW, child: _portraitRail(context, vm)),
            ]),
          ),
        ]),
      ),
      Positioned(
        top: top + 2,
        right: 6,
        child: Row(children: [
          GlassCircleButton(
            icon: BoldIcon(vm.session.status == SessionStatus.running
                ? Icons.pause
                : Icons.play_arrow),
            tooltip: vm.session.status == SessionStatus.running
                ? tr('Пауза')
                : tr('Продолжить'),
            onTap: vm.session.status == SessionStatus.finished
                ? null
                : () {
                    if (vm.session.status == SessionStatus.notStarted) {
                      vm.start();
                    } else if (vm.session.status == SessionStatus.running) {
                      vm.pause();
                    } else {
                      vm.resume();
                    }
                  },
          ),
          const SizedBox(width: 4),
          GlassCircleButton(
            icon: const BoldIcon(Icons.stop),
            tooltip: tr('Завершить тренировку'),
            onTap: () {
              vm.finish();
              _exitAfterFinish(context);
            },
          ),
        ]),
      ),
    ]);
  }

  /// Правая колонка кнопок портрета: выровнена, без «сброса зума».
  /// Правая колонка кнопок портрета (макет 30.11): избранное, отметка к
  /// выстрелу, статистика, тренер, ассистент, упростить, удалить, Match.
  Widget _portraitRail(BuildContext context, TargetViewModel vm) {
    void panel(WorkspacePage page) => _openSectionPanel(context, vm, page);
    final fav = _currentFavorite(vm);
    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(height: 2),
        GlassCircleButton(
          icon: BoldIcon(fav ? Icons.star : Icons.star_border),
          tooltip: tr('В избранное'),
          onTap: () {
            final shots = vm.session.shots;
            if (shots.isEmpty) return;
            final idx = vm.selectedIndex >= 0 && vm.selectedIndex < shots.length
                ? vm.selectedIndex
                : shots.length - 1;
            vm.toggleFavorite(shots[idx].id);
          },
        ),
        const SizedBox(height: 4),
        if (vm.canEditShots)
          GlassCircleButton(
            icon: BoldIcon(vm.isEditing
                ? Icons.remove_red_eye_outlined
                : Icons.edit_outlined),
            tooltip: vm.isEditing ? tr('Просмотр') : tr('Правка'),
            onTap: () => _toggleEditMode(vm),
          ),
        const SizedBox(height: 4),
        if (_moduleOn(context, AppModule.notes))
          GlassCircleButton(
            icon: const BoldIcon(Icons.sticky_note_2_outlined),
            tooltip: tr('Отметка к выстрелу'),
            onTap: () => panel(WorkspacePage.notes),
          ),
        const SizedBox(height: 4),
        GlassCircleButton(
          icon: const BoldIcon(Icons.insights_outlined),
          tooltip: tr('Статистика'),
          onTap: () => panel(WorkspacePage.statistics),
        ),
        const SizedBox(height: 4),
        if (_moduleOn(context, AppModule.messenger))
          GlassCircleButton(
            icon: const BoldIcon(Icons.support_agent),
            tooltip: tr('Чат с тренером'),
            onTap: () => panel(WorkspacePage.coach),
          ),
        const SizedBox(height: 4),
        if (aiModuleOn(context))
          GlassCircleButton(
            icon: const BoldIcon(Icons.auto_awesome_outlined),
            tooltip: tr('Чат с ИИ'),
            onTap: () => panel(WorkspacePage.assistant),
          ),
        const SizedBox(height: 4),
        GlassCircleButton(
          icon: const BoldIcon(Icons.center_focus_strong),
          tooltip: tr('Упростить'),
          onTap: () => FocusTrainingScreen.open(context),
        ),
        const SizedBox(height: 4),
        GlassCircleButton(
          icon: const BoldIcon(Icons.delete_outline),
          tooltip: tr('Удалить выстрел'),
          onTap: () => _confirmUndo(context, vm),
        ),
        if (vm.isSightingSeries) ...[
          const SizedBox(height: 4),
          GlassCircleButton(
            icon: const BoldIcon(Icons.skip_next),
            tooltip: tr('Пропустить пристрелку'),
            onTap: vm.skipSighting,
          ),
        ],
        const SizedBox(height: 2),
      ]),
    );
  }

  Widget _pageBody(WorkspacePage page, TargetViewModel vm) {
    // Фон непрозрачный для всех разделов: на десктопе страницы отображаются
    // поверх обоев с цветной маской, и сквозь полупрозрачные виджеты
    // просвечивал фиолетовый цвет — «синяя накладывается на синюю».
    Widget pageChild;
    switch (page) {
      case WorkspacePage.target:
        pageChild = const _TargetPage();
      case WorkspacePage.statistics:
        // Отзыв 15: страница не листалась — родитель давал Expanded без
        // прокрутки, а сама страница Column. Оборачиваем в скролл.
        pageChild = SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: _StatisticsPage(
            session: vm.session,
            face: vm.face,
            exerciseName: vm.exercise.shownName,
            exercise: vm.exercise,
          ),
        );
      case WorkspacePage.shots:
        pageChild = const ShotListSheet();
      case WorkspacePage.assistant:
        if (!aiModuleOn(context)) pageChild = const SizedBox.shrink();
        else {
          pageChild = AiChatScreen(
            scope: AiScope.session,
            session: vm.session,
            exercise: vm.exercise,
            face: vm.face,
            shot: vm.selectedShot,
            embedded: true,
          );
        }
      case WorkspacePage.notes:
        // Отзыв 15 (9, 14): заметка к выстрелу — отдельная и по умолчанию
        // открывается для выбранного выстрела; без выбора — заметка к
        // тренировке.
        final sel = vm.selectedShot;
        pageChild = sel != null
            ? CommentsThreadSheet(level: CommentLevel.shot, shotId: sel.id)
            : const CommentsThreadSheet(level: CommentLevel.session);
      case WorkspacePage.coach:
        pageChild = const AthleteCoachChat();
    }
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: pageChild,
    );
  }


  void _toggleEditMode(TargetViewModel vm) {
    if (vm.isEditing) {
      vm.cancelEditing();
    } else if (vm.selectedShot != null) {
      vm.beginMoveSelected();
    } else {
      vm.beginAddNew();
    }
  }

  /// Выход с экрана мишени, когда завершённая тренировка была
  /// разблокирована и в ней что-то поменяли (часть 12 списка).
  Future<void> _handleFinishedEditExit(
      BuildContext context, TargetViewModel vm) async {
    final keep = await confirmFinishedEditExit(context);
    // null — диалог закрыли, не выбрав ничего (тап мимо/системное
    // "назад" внутри диалога): остаёмся на экране, ничего не решаем.
    if (keep == null) return;
    vm.resolveFinishedEditExit(keep: keep);
    if (context.mounted) Navigator.of(context).pop();
  }

}

/// Раздел длинной страницы тренировки: заголовок и содержимое фиксированной высоты.
