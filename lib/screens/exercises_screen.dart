import '../widgets/training_transfer_sheet.dart';
import '../logic/friendly_error.dart';
import '../services/starter_exercises.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/exercise.dart';
import '../models/series_spec.dart';
import '../models/target_face.dart';
import '../services/supabase_auth_service.dart';
import '../services/supabase_service.dart';
import '../state/app_data_store.dart';
import '../widgets/empty_state.dart';
import '../theme/app_theme.dart';
import 'finals_screen.dart';
import '../tasks/athlete_tasks_screen.dart';
import 'coach_athletes_screen.dart';
import 'statistics_screen.dart';
import '../widgets/glass_pill.dart';
import '../widgets/stance_icon.dart';
import '../widgets/swipe_to_delete.dart';
import 'exercise_editor_screen.dart';
import 'trainings_history_screen.dart';
import '../i18n/i18n.dart';
import '../services/user_profile.dart';

/// Список упражнений-шаблонов (решение пользователя: "Упражнения" и
/// "Тренировки" объединены визуально в одну плитку) — тап по упражнению
/// открывает список ЕГО тренировок (`TrainingsHistoryScreen`), а не
/// сразу новую тренировку: там же, кнопкой "+", создают следующую по
/// этому упражнению. Приложение стартует пустым — без предустановленного
/// набора упражнений (раздел 10 ТЗ).
class ExercisesScreen extends StatefulWidget {
  const ExercisesScreen({super.key});

  @override
  State<ExercisesScreen> createState() => _ExercisesScreenState();
}

class _ExercisesScreenState extends State<ExercisesScreen> {
  @override
  void initState() {
    super.initState();
    // Первое открытие: типовые упражнения по профилю (вид стрельбы, пол).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) StarterExercises.seedIfNeeded(context.read<AppDataStore>());
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = context.watch<AppDataStore>();
    // Считаем один раз: activeExercises каждый раз строит новый список,
    // а itemBuilder вызывается на каждую строку.
    // Только спортсмену: упражнения, подходящие по данным профиля (вид стрельбы, пол) либо уже с тренировками.
    final list = store.isCoach
        ? store.activeExercises
        : [
            for (final e in store.activeExercises)
              if (UserProfile.exerciseRelevant(store.db, e.targetFaceCode, e.gender.name) || store.sessions.any((s) => s.exerciseId == e.id)) e
          ];
    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Стрельба'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
        actions: [
          // Отзыв 13: вместо четырёх кнопок — одна с тремя точками; внутри всё,
          // что раньше висело в шапке, плюс остальные разделы стрельбы.
          PopupMenuButton<String>(
            tooltip: tr('Ещё'),
            // Отзыв 21: «три точки» — та же стеклянная круглая кнопка, что и
            // «назад» рядом (раньше был отдельный серый кружок с рамкой и
            // другим размером). Иконка с той же обводкой, что у стрелки.
            child: GlassCircleButton(
              icon: BoldIcon(Icons.more_vert),
              size: 48,
            ),
            onSelected: (v) {
              switch (v) {
                case 'exercise':
                  _showCreateExerciseDialog(context);
                case 'finals':
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const FinalsScreen()));
                case 'stats':
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const StatisticsScreen()));
                case 'tasks':
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const AthleteTasksScreen()));
                case 'athletes':
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const CoachAthletesScreen()));
                case 'transfer':
                  showTrainingTransferSheet(context);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'exercise', child: Text(tr('Новое упражнение'))),
              PopupMenuItem(value: 'finals', child: Text(tr('Финалы'))),
              PopupMenuItem(value: 'stats', child: Text(tr('Статистика'))),
              if (store.isCoach || store.isAthlete)
                PopupMenuItem(value: 'tasks', child: Text(tr('Задания'))),
              if (store.isCoach)
                PopupMenuItem(value: 'athletes', child: Text(tr('Спортсмены'))),
              PopupMenuItem(
                  value: 'transfer', child: Text(tr('Импорт и экспорт'))),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _pullFromCloud(context),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
              16, topInset + GlassHeader.height + 8, 16, 32),
          children: [
            // Порядок разделов задан владельцем 11.12: сначала упражнения
            // списком, потом разделитель, дальше финалы и остальное стрелковое.
            Text(tr('Упражнения'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            // Отзыв 23: подсказку «С чего начать» убрали — список упражнений
            // начинается сразу, без текста-инструкции сверху.
            if (list.isEmpty)
              EmptyState(
                icon: Icons.fitness_center,
                text: tr(
                    'Упражнений пока нет — приложение стартует полностью пустым.'),
                action: FilledButton.icon(
                  icon: const Icon(Icons.add),
                  label: Text(tr('Создать первое')),
                  onPressed: () => _showCreateExerciseDialog(context),
                ),
              )
            else
              for (final ex in list) ...[
                _exerciseTile(context, store, ex),
                const SizedBox(height: 10),
              ],
            const SizedBox(height: 6),
            const Divider(),
            const SizedBox(height: 6),
            Text(tr('Финалы'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            _shootingEntry(
              context,
              icon: Icons.emoji_events_outlined,
              title: tr('Провести финал и итоги'),
              subtitle: tr(
                  'Настройки финала, приглашения, судья и жюри, протоколы — на одном экране'),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const FinalsScreen())),
            ),
            _shootingEntry(
              context,
              icon: Icons.bar_chart,
              title: tr('Статистика стрельбы'),
              subtitle: tr('Срезы по упражнениям, сессиям и периодам'),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const StatisticsScreen())),
            ),
            if (store.isCoach || store.isAthlete) ...[
              const SizedBox(height: 10),
              Text(tr('Задания'),
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              _shootingEntry(
                context,
                icon: Icons.assignment_outlined,
                title: tr('Задания спортсменам'),
                subtitle: tr('Что сделать: список и отметки выполнения'),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const AthleteTasksScreen())),
              ),
            ],
            if (store.isCoach) ...[
              const SizedBox(height: 10),
              Text(tr('Спортсмены'),
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              _shootingEntry(
                context,
                icon: Icons.groups_outlined,
                title: tr('Мои спортсмены'),
                subtitle: tr('Подключения, дневники и статистика по каждому'),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const CoachAthletesScreen())),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Строка упражнения в списке «Стрельбы»: свайп на удаление, тап открывает
  /// историю тренировок этого упражнения.
  Widget _exerciseTile(BuildContext context, AppDataStore store, Exercise ex) {
    final face = TargetFace.byCode(ex.targetFaceCode);
    final used = store.sessions.where((s) => s.exerciseId == ex.id).length;
    return SwipeToDelete(
      itemKey: ex.id,
      title: tr('Удалить упражнение?'),
      message: used == 0
          ? tr(
              '«{name}» будет удалено насовсем — или можно просто скрыть его из списка.',
              {'name': ex.shownName})
          : tr(
              '«{name}»: {used} {p} останутся в истории. «Скрыть» — можно вернуть кнопкой «Восстановить всё из облака»; «Удалить навсегда» — стирает упражнение без возможности восстановить, тренировки останутся без его названия.',
              {
                'name': ex.shownName,
                'used': used,
                'p': _sessionsWord(used)
              }),
      confirmLabel: tr('Удалить навсегда'),
      localOnlyLabel: tr('Скрыть'),
      onConfirmed: () => store.deleteExerciseForever(ex.id),
      onConfirmedLocalOnly: () => _deleteExercise(context, ex),
      child: _ExerciseCard(
        onRename: () => _rename(context, ex),
        onMerge: () => _merge(context, ex),
        name: ex.shownName,
        faceName: face.name,
        totalShots: ex.totalShots,
        seriesSize: ex.seriesSize,
        series: ex.series,
        stance: _stanceFor(ex),
        weapon: _weaponFor(face),
        official: ex.isOfficial,
        calcForBots: ex.calcForBots,
        onCalcToggle: () => store.setExerciseCalcForBots(ex.id, !ex.calcForBots),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => TrainingsHistoryScreen(exercise: ex))),
      ),
    );
  }

  /// Строка-переход внутри «Стрельбы» (финалы, статистика, задания, спортсмены).
  Widget _shootingEntry(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(icon, color: cs.primary),
        title: Text(title,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
        trailing: Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
        onTap: onTap,
      ),
    );
  }

  Future<void> _pullFromCloud(BuildContext context) async {
    final store = context.read<AppDataStore>();
    final sync = SupabaseSyncService(SupabaseAuthService(store.db));
    try {
      await sync.pull(store);
    } catch (e) {
      if (context.mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  /// Склонение для «3 тренировки останутся».
  static String _sessionsWord(int n) {
    final n100 = n % 100;
    if (n100 >= 11 && n100 <= 14) return tr('тренировок');
    return switch (n % 10) {
      1 => tr('тренировка'),
      2 || 3 || 4 => tr('тренировки'),
      _ => tr('тренировок'),
    };
  }

  /// Официальные упражнения ISSF/нормативов защищены от правок: боты и
  /// нормативы опираются на эталон (отзыв 02.12).
  bool _blockOfficial(BuildContext context, Exercise ex) {
    if (!ex.isOfficial) return false;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr(
          'Официальное упражнение ISSF: изменить можно только своё. Создайте копию через «+».')),
    ));
    return true;
  }

  Future<void> _rename(BuildContext context, Exercise ex) async {
    if (_blockOfficial(context, ex)) return;
    final store = context.read<AppDataStore>();
    final ctl = TextEditingController(text: ex.shownName);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Название упражнения')),
        content: TextField(controller: ctl, autofocus: true, textCapitalization: TextCapitalization.sentences),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: Text(tr('Сохранить'))),
        ],
      ),
    );
    ctl.dispose();
    if (name != null && name.isNotEmpty) store.renameExercise(ex.id, name);
  }

  /// Объединение: все тренировки выбранного упражнения переходят в другое, выбранное — скрывается.
  Future<void> _merge(BuildContext context, Exercise ex) async {
    if (_blockOfficial(context, ex)) return;
    final store = context.read<AppDataStore>();
    final others = [for (final e in store.activeExercises) if (e.id != ex.id) e]
      ..sort((a, b) => (a.targetFaceCode == ex.targetFaceCode ? 0 : 1).compareTo(b.targetFaceCode == ex.targetFaceCode ? 0 : 1));
    if (others.isEmpty) return;
    final target = await showDialog<Exercise>(
      context: context,
      builder: (ctx) => SimpleDialog(
        // Отзыв 09.12: окно было полупрозрачным и нечитаемым на обоях —
        // плотный фон и ограничение высоты, чтобы список не уезжал за экран.
        backgroundColor: Theme.of(ctx).colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        title: Text(tr('Перенести тренировки «{name}» в…', {'name': ex.shownName})),
        children: [
          for (final e in others)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, e),
              child: Text(e.shownName + (e.targetFaceCode == ex.targetFaceCode ? '' : ' · ${TargetFace.byCode(e.targetFaceCode).name}')),
            ),
        ],
      ),
    );
    if (target == null || !context.mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Объединить упражнения?')),
        content: Text(tr('Тренировки «{a}» перейдут в «{b}», а «{a}» будет скрыто.', {'a': ex.shownName, 'b': target.shownName})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Объединить'))),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    final n = store.mergeExercises(ex.id, target.id);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Перенесено тренировок: {n}', {'n': n}))));
  }

  void _deleteExercise(BuildContext context, Exercise ex) {
    if (_blockOfficial(context, ex)) return;
    final store = context.read<AppDataStore>();
    final messenger = ScaffoldMessenger.of(context);
    store.deleteExercise(ex.id);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(tr('Упражнение «{name}» удалено', {'name': ex.shownName})),
        action: SnackBarAction(
          label: tr('Отменить'),
          onPressed: () => store.restoreExercise(ex.id),
        ),
      ),
    );
  }

  /// Создание упражнения — отдельный экран, а не диалог.
  ///
  /// Структура серий бывает из шести пунктов по три поля в каждом, и в
  /// диалог такое не помещается.
  void _showCreateExerciseDialog(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ExerciseEditorScreen()),
    );
  }
}

/// Карточка упражнения в списке "Тренировка".
///
/// Вместо прежнего `ListTile` с одной строкой-подписью: название,
/// мишень отдельной строкой и два числовых параметра чипами — по ним
/// упражнение и опознаётся, а в слитной подписи они терялись.
class _ExerciseCard extends StatelessWidget {
  final String name;
  final String faceName;
  final int totalShots;
  final int seriesSize;

  /// Описание серий. Пустой список — упражнение старого вида.
  final List<SeriesSpec> series;
  final StanceKind stance;
  final WeaponKind weapon;
  final bool official;

  /// Эмблема «учитывать в расчёте сложности ботов» (решение владельца 10.12).
  final bool calcForBots;
  final VoidCallback onCalcToggle;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onMerge;

  const _ExerciseCard({
    required this.onRename,
    required this.onMerge,
    required this.name,
    required this.faceName,
    required this.totalShots,
    required this.seriesSize,
    required this.series,
    required this.stance,
    required this.weapon,
    required this.onTap,
    required this.onCalcToggle,
    this.calcForBots = false,
    this.official = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    // Отзыв 23: одинаковые пронумерованные серии («Серия 1» … «Серия 12» по
    // 10 выстрелов) показываем одной строкой «12 серий по 10 выстрелов»
    // вместо двенадцати одинаковых чипов. Пристрелка/серии с временем и
    // разноимённые серии (лёжа/стоя) остаются отдельными чипами.
    final counted = [for (final s in series) if (s.shotCount != null) s];
    final numbered = RegExp(r'^Серия\s+\d+$');
    final compactSeries = counted.length >= 2 &&
        counted.every((s) =>
            s.shotCount == counted.first.shotCount &&
            s.counts == counted.first.counts &&
            numbered.hasMatch(s.name.trim()));

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          // Вертикальный отступ -10% (решение пользователя) — высота
          // строки, не ширина.
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12.6),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 44,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: StanceIcon(
                    size: 30,
                    stance: stance,
                    weapon: weapon,
                    color: cs.onPrimaryContainer,
                    semanticLabel: tr('Изготовка'),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(faceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (official) _MiniChip(text: tr('ISSF')),
                        ...(series.isEmpty
                          // Старое упражнение описывается парой чисел.
                          ? [
                              _MiniChip(
                                  text: tr('{totalShots} выстр.',
                                      {'totalShots': totalShots})),
                              _MiniChip(
                                  text: tr('серия {seriesSize}',
                                      {'seriesSize': seriesSize})),
                            ]
                          // У свободной структуры важны сами серии, а не
                          // сумма: «Пристрелка 15 мин · Лёжа 10 · Стоя
                          // 10» — это и есть задание.
                          : [
                              if (compactSeries)
                                _MiniChip(
                                  text: tr('{n} серий по {size} выстрелов', {
                                    'n': counted.length,
                                    'size': counted.first.shotCount!,
                                  }),
                                  muted: !counted.first.counts,
                                ),
                              for (final spec in series)
                                if (!(compactSeries && spec.shotCount != null))
                                  _MiniChip(
                                    text: spec.shotCount != null
                                        ? '${spec.name} ${spec.shotCount}'
                                        : spec.timeLimit != null
                                            ? tr('{name} {p} мин', {
                                                'name': spec.name,
                                                'p': spec.timeLimit!.inMinutes
                                              })
                                            : spec.name,
                                    muted: !spec.counts,
                                  ),
                            ]),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: tr('Действия'),
                icon: Icon(Icons.more_vert, color: cs.onSurfaceVariant),
                onSelected: (v) {
                  switch (v) {
                    case 'rename':
                      onRename();
                    case 'merge':
                      onMerge();
                    case 'bots':
                      onCalcToggle();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'rename', child: Text(tr('Переименовать'))),
                  PopupMenuItem(value: 'merge', child: Text(tr('Объединить с другим…'))),
                  // Отзыв 22 (п.3): кнопка «учитывать для ботов» спрятана в
                  // меню «⋮» — название упражнения стало шире. Подпись прямо
                  // говорит, видят ли боты результаты этого упражнения.
                  PopupMenuItem(
                    value: 'bots',
                    child: Row(children: [
                      Icon(
                        calcForBots
                            ? Icons.military_tech
                            : Icons.military_tech_outlined,
                        size: 20,
                        color: calcForBots ? AppTheme.accentFor(cs) : cs.outline,
                      ),
                      const SizedBox(width: 8),
                      Text(calcForBots ? tr('Боты видят') : tr('Боты не видят')),
                    ]),
                  ),
                ],
              ),
              // Стрелка справа убрана: тап по всей плитке и так открывает
              // упражнение (отзыв 16.11 «убрать её, и так понятно»).
            ],
          ),
        ),
      ),
    );
  }
}

/// Изготовка для значка карточки упражнения (отзыв a69f8d83).
///
/// Признаки, которые реально есть в данных упражнения:
/// - три положения по названию: «3 положения», «три положения», «3П»,
///   «3×40»/«3x20» (стартовый набор: «Винтовка 50 м, 3 положения — …»,
///   нормативы: «МВ-3×40»); либо свободная структура серий, где по названиям
///   серий встречаются все три изготовки («лёжа», «с колена», «стоя» —
///   слова те же, что в `stanceFromName` из finals/bot.dart);
/// - одиночная изготовка — теми же словами в названии, затем в названиях серий.
/// Признаков не хватает — характерное значение по умолчанию: standing.
StanceKind _stanceFor(Exercise ex) {
  final name = '${ex.name} ${ex.shownName}'.toLowerCase();
  if (name.contains('3 полож') ||
      name.contains('три полож') ||
      name.contains('3п') ||
      RegExp(r'3\s*[×x]').hasMatch(name)) {
    return StanceKind.allThree;
  }
  var prone = false, kneeling = false, standing = false;
  for (final spec in ex.series) {
    final s = spec.name.toLowerCase();
    if (s.contains('лёж')) prone = true;
    if (s.contains('колен')) kneeling = true;
    if (s.contains('стоя') || s.contains('стойк')) standing = true;
  }
  if (prone && kneeling && standing) return StanceKind.allThree;
  // Одиночная изготовка — по названию упражнения, затем по названиям серий.
  return _stanceOfWord(name) ?? _stanceOfSeries(ex.series) ?? StanceKind.standing;
}

StanceKind? _stanceOfWord(String s) {
  if (s.contains('лёж')) return StanceKind.prone;
  if (s.contains('колен')) return StanceKind.kneeling;
  if (s.contains('стоя') || s.contains('стойк')) return StanceKind.standing;
  return null;
}

StanceKind? _stanceOfSeries(List<SeriesSpec> series) {
  for (final spec in series) {
    if (spec.counts) {
      final found = _stanceOfWord(spec.name.toLowerCase());
      if (found != null) return found;
    }
  }
  return null;
}

/// Оружие для значка — по коду мишени, как и во всём приложении
/// (`UserProfile.exerciseRelevant` различает дисциплины префиксом «pistol»);
/// IPSC тоже считается пистолетом (`TargetFace.isIpsc` —
/// «пистолет/ружьё»). Не пистолетная мишень — по умолчанию rifle.
WeaponKind _weaponFor(TargetFace face) =>
    face.code.startsWith('pistol') || face.isIpsc
        ? WeaponKind.pistol
        : WeaponKind.rifle;

class _MiniChip extends StatelessWidget {
  final String text;

  /// Приглушённый вид — для серий без зачёта.
  final bool muted;

  const _MiniChip({required this.text, this.muted = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: muted ? cs.surfaceContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
        border: muted ? Border.all(color: cs.outlineVariant) : null,
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: muted ? cs.outline : cs.onSurfaceVariant,
          fontWeight: FontWeight.w600,
          fontStyle: muted ? FontStyle.italic : null,
        ),
      ),
    );
  }
}
