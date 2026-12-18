import '../../../logic/friendly_error.dart';
import '../../../widgets/app_loader.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../i18n/i18n.dart';
import '../../../services/push_service.dart';
import '../../../services/supabase_auth_service.dart';
import '../../../services/inbox_service.dart';
import '../../../state/app_data_store.dart';
import '../../../widgets/glass_pill.dart';
import '../../../widgets/press_3d.dart';
import '../../../widgets/swipe_to_delete.dart';
import 'coach_tasks_screen.dart';
import 'task_draft_dialog.dart';
import 'task_drafts.dart';
import 'task_models.dart';
import 'task_run_screen.dart';
import 'task_service.dart';
import 'task_ui.dart';

/// Открыть задание по id (из push) — у спортсмена.
Future<void> openAthleteTask(BuildContext context, String taskId) async {
  final service =
      AthleteTaskService(SupabaseAuthService(context.read<AppDataStore>().db));
  if (!service.available) return;
  final task = await service.byId(taskId);
  if (task == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TaskRunScreen(task: task, service: service)));
}

enum _DoneSort { date, title }

/// «Задания» у спортсмена — что прислал тренер. Две вкладки: активные
/// (можно выполнить/выполнить ещё раз) и выполненные — отдельная вкладка
/// с сортировкой, чтобы не искать итоги среди активных (решение
/// пользователя: "итоги выполненного задания можно хранить во вкладке
/// выполненные, сортировка по дате и названию").
class AthleteTasksScreen extends StatefulWidget {
  /// Общий выбор «чьи данные» (если вы и спортсмен, и тренер).
  final Widget? top;
  const AthleteTasksScreen({super.key, this.top});

  @override
  State<AthleteTasksScreen> createState() => _AthleteTasksScreenState();
}

class _AthleteTasksScreenState extends State<AthleteTasksScreen> {
  late final AthleteTaskService _service =
      AthleteTaskService(SupabaseAuthService(context.read<AppDataStore>().db));
  late final TaskDraftsRepository _draftsRepo =
      TaskDraftsRepository(context.read<AppDataStore>().db);
  TaskDraftsSync get _draftsSync =>
      TaskDraftsSync(SupabaseAuthService(context.read<AppDataStore>().db));
  List<TaskPlan>? _tasks;
  List<TaskDraft> _drafts = const [];
  String? _error;
  _DoneSort _doneSort = _DoneSort.date;

  @override
  void initState() {
    super.initState();
    _load();
    // Адрес устройства — чтобы тренер мог прислать push о новом задании.
    PushService.deviceToken().then((t) {
      if (t != null && _service.available) _service.registerDevice(t);
    });
  }

  Future<void> _load() async {
    // Отзыв 23: черновики заданий. Сначала забираем изменения из личной базы
    // (внешний ИИ мог собрать черновик в готовое задание), затем догружаем
    // туда свои новые черновики.
    try {
      final sync = _draftsSync;
      if (sync.available) await sync.pull(_draftsRepo);
      final local = _draftsRepo.list();
      if (sync.available) {
        for (final d in local) {
          if (!d.converted && d.error.isEmpty) await sync.push(d);
        }
      }
      if (mounted) setState(() => _drafts = _draftsRepo.list());
    } catch (_) {}
    if (!_service.available) return;
    try {
      final list = await _service.list();
      if (mounted) setState(() => (_tasks = list, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _open(TaskPlan t) async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => TaskRunScreen(task: t, service: _service)));
    _load();
  }

  Future<void> _remove(TaskPlan t) async {
    final id = t.id;
    if (id == null) return;
    try {
      await _service.deleteForever(id);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
    _load();
  }

  /// Отзыв 24.11: «если выберу чьи данные — я, то кнопка + задание
  /// отсутствует» — на экране «Я» создаём задание себе тем же редактором,
  /// что и у тренера (получатель — один чип «Себе»).
  Future<void> _create() async {
    final sent = await openSelfTaskEditor(context);
    if (sent) _load();
  }

  /// Отзыв 23: «+ Задание» → выбрать: черновик (текст/фото/файл/голос) или
  /// готовое задание в редакторе.
  Future<void> _createMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.edit_note),
            title: Text(tr('Черновик задания')),
            subtitle: Text(tr(
                'Текст, фото, файл или голос — как есть. Соберём позже — здесь с ИИ или на ПК/ChatGPT')),
            onTap: () => Navigator.pop(ctx, 'draft'),
          ),
          ListTile(
            leading: const Icon(Icons.task_alt),
            title: Text(tr('Готовое задание')),
            subtitle: Text(tr('Редактор задания: вручную или «Собрать с ИИ»')),
            onTap: () => Navigator.pop(ctx, 'task'),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    if (choice == 'draft') await _addDraft();
    if (choice == 'task') await _create();
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Новый черновик задания (решения 18.12.2026): сырьё идёт в общий inbox
  /// (`inbox_items`) личной базы, файл/фото — в Supabase Storage
  /// (`inbox_files`), чтобы его увидел и мог разметить ИИ. Приложение сразу
  /// размечает строку на `task_drafts` (target_table) — SQL-триггер
  /// `inbox_apply()` переносит её в таблицу черновиков; файл затем
  /// перемещает воркер (`drive_archive_queue`) на Google Диск или обратно на
  /// устройство. Без подключённой базы черновик остаётся локально.
  Future<void> _addDraft() async {
    final db = context.read<AppDataStore>().db;
    final auth = SupabaseAuthService(db);
    final d = await showDialog<TaskDraft>(
        context: context, builder: (_) => const TaskDraftDialog());
    if (d == null || !mounted) return;
    if (!auth.hasBase || !auth.isSignedIn) {
      _draftsRepo.save(d);
      if (mounted) setState(() => _drafts = _draftsRepo.list());
      _snack(tr('Черновик сохранён на устройстве (личная база не подключена)'));
      return;
    }
    final svc = InboxService(db);
    String? fileId;
    String? fileError;
    if (d.filePath.isNotEmpty) {
      try {
        fileId =
            await svc.uploadFileToStorage(d.filePath, originalName: d.fileName);
      } catch (e) {
        fileError = friendlyError(e);
      }
    }
    try {
      final itemId = await svc.addItem(
        rawText: d.text,
        transcript: d.transcript,
        source: d.filePath.isNotEmpty
            ? 'file'
            : (d.transcript.isNotEmpty ? 'voice' : 'text'),
        fileId: fileId,
      );
      await svc.classify(
        itemId,
        targetTable: 'task_drafts',
        payload: {
          'text': d.text,
          'transcript': d.transcript,
          'file_name': d.fileName,
          'audio_ms': d.audioMs,
          'status': 'new',
        },
        title: d.fileName.isNotEmpty ? d.fileName : null,
        folder: 'shooting.tasks',
        confidence: 1.0,
        note: 'черновик задания из приложения',
        model: 'app',
      );
      // Строку task_drafts создал SQL-триггер — забираем её в локальный кэш.
      await _draftsSync.pull(_draftsRepo);
      if (!mounted) return;
      setState(() => _drafts = _draftsRepo.list());
      InboxArchiveWorker.kick(db);
      _snack(fileError != null
          ? tr('Черновик сохранён, но файл не загружен в базу: {e}',
              {'e': fileError})
          : tr('Черновик сохранён'));
    } catch (e) {
      // База не приняла — не теряем: сохраняем локально.
      _draftsRepo.save(d);
      if (mounted) setState(() => _drafts = _draftsRepo.list());
      _snack(tr('Черновик сохранён на устройстве, но не отправлен в базу: {e}',
          {'e': friendlyError(e)}));
    }
  }

  /// Открыть черновик в редакторе задания (с его текстом). Если задание
  /// отправлено — черновик считается собранным (status = converted).
  Future<void> _openDraft(TaskDraft d) async {
    final sent =
        await openSelfTaskEditor(context, initialText: d.combinedText);
    if (sent == true) {
      _draftsRepo.setStatus(d.id, 'converted');
      final upd = _draftsRepo
          .list()
          .where((e) => e.id == d.id)
          .toList();
      if (upd.isNotEmpty) await _draftsSync.push(upd.first);
    }
    if (mounted) await _load();
  }

  Future<void> _removeDraft(TaskDraft d) async {
    _draftsRepo.delete(d.id);
    if (mounted) setState(() => _drafts = _draftsRepo.list());
    await _draftsSync.remove(d.id);
  }

  static String _shortDateTime(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  /// Вкладка «Черновики»: сырые идеи заданий. Тап — редактор задания
  /// (вручную или «Собрать с ИИ»); свайп — удалить.
  Widget _draftsList(ThemeData theme, List<TaskDraft> items) {
    if (items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              tr('Черновиков пока нет. Нажмите «Задание» → «Черновик задания»: опишите идею словами, надиктуйте голосом или приложите фото/файл. Потом её соберёт ИИ здесь или на ПК/ChatGPT.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.hintColor),
            ),
          ),
        ],
      );
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(12),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            tr('Черновики хранятся в вашей базе (task_drafts). Нажмите на черновик, чтобы открыть его в редакторе — вручную или «Собрать с ИИ». Внешний ИИ (ChatGPT и др.), подключённый к этой базе, тоже видит их и может собрать задание.'),
            style: theme.textTheme.bodySmall,
          ),
        ),
        for (final d in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SwipeToDelete(
              itemKey: 'draft-${d.id}',
              title: tr('Удалить черновик?'),
              message: tr('Черновик будет удалён. Отменить нельзя.'),
              confirmLabel: tr('Удалить'),
              onConfirmed: () => _removeDraft(d),
              child: Press3D(
                padding: EdgeInsets.zero,
                accent: theme.colorScheme.tertiary,
                onTap: () => _openDraft(d),
                child: ListTile(
                  leading: Icon(Icons.edit_note,
                      color: theme.colorScheme.tertiary),
                  title: Text(d.displayText,
                      maxLines: 3, overflow: TextOverflow.ellipsis),
                  subtitle: Text([
                    _shortDateTime(d.createdAt),
                    if (d.fileName.isNotEmpty) d.fileName,
                    if (d.audioMs > 0)
                      tr('голос {s} с', {
                        's': (d.audioMs / 1000).toStringAsFixed(0)
                      }),
                  ].join(' · ')),
                  trailing: const Icon(Icons.chevron_right),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget body;
    if (!_service.available) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
              tr('Задания приходят в вашу базу — войдите в неё: Настройки → Данные и синхронизация → Учётная запись.'),
              textAlign: TextAlign.center),
        ),
      );
    } else if (_tasks == null) {
      body = Center(
          child: _error == null
              ? const AppLoader()
              : Text(_error!));
    } else if (_tasks!.isEmpty &&
        _drafts.where((d) => !d.converted).isEmpty) {
      // Отзыв 24.11: пустой экран — не только подсказка, но и кнопка
      // «+ задание» (создать задание себе).
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('Заданий пока нет'),
                style: TextStyle(color: theme.hintColor)),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: _createMenu,
              icon: const Icon(Icons.add),
              label: Text(tr('Задание')),
            ),
          ],
        ),
      );
    } else {
      final active = [..._tasks!]..sort((a, b) {
          int rank(TaskPlan t) =>
              t.removed ? 2 : (t.done && (t.repeatRule ?? '').isEmpty ? 1 : 0);
          return rank(a).compareTo(rank(b));
        });
      final done = _tasks!.where((t) => t.done).toList()
        ..sort((a, b) => _doneSort == _DoneSort.title
            ? a.title.compareTo(b.title)
            : (_lastDoneAt(b) ?? DateTime(0))
                .compareTo(_lastDoneAt(a) ?? DateTime(0)));
      final pendingDrafts = [for (final d in _drafts) if (!d.converted) d];

      body = DefaultTabController(
        length: 3,
        child: Column(
          children: [
            TabBar(
              tabs: [
                Tab(text: tr('Активные')),
                Tab(text: tr('Выполненные ({n})', {'n': done.length})),
                Tab(text: tr('Черновики ({n})', {'n': pendingDrafts.length})),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  RefreshIndicator(
                    onRefresh: _load,
                    child: _list(theme, active, showDoneBadge: false),
                  ),
                  Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: SegmentedButton<_DoneSort>(
                            segments: [
                              ButtonSegment(
                                  value: _DoneSort.date,
                                  label: Text(tr('По дате'))),
                              ButtonSegment(
                                  value: _DoneSort.title,
                                  label: Text(tr('По названию'))),
                            ],
                            selected: {_doneSort},
                            showSelectedIcon: false,
                            onSelectionChanged: (s) =>
                                setState(() => _doneSort = s.first),
                          ),
                        ),
                      ),
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: _load,
                          child: done.isEmpty
                              ? ListView(
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(32),
                                      child: Center(
                                        child: Text(
                                            tr('Выполненных заданий пока нет'),
                                            style: TextStyle(
                                                color: theme.hintColor)),
                                      ),
                                    ),
                                  ],
                                )
                              : _list(theme, done, showDoneBadge: true),
                        ),
                      ),
                    ],
                  ),
                  RefreshIndicator(
                    onRefresh: _load,
                    child: _draftsList(theme, pendingDrafts),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: GlassHeader(
        title: Text(tr('Задания'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
        actions: [
          GlassCircleButton(
              icon: const Icon(Icons.refresh),
              tooltip: tr('Обновить'),
              onTap: _load)
        ],
      ),
      // Отзыв 24.11: в режиме «Я» кнопка «+ задание» должна быть — создаём
      // задание себе. Пока нет своей базы — кнопки нет (создавать некуда).
      // Появляется также и при пустом списке заданий.
      floatingActionButton: _service.available
          ? FloatingActionButton.extended(
              onPressed: _createMenu,
              icon: const Icon(Icons.add),
              label: Text(tr('Задание')))
          : null,
      body: widget.top == null
          ? body
          : Column(children: [
              Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: widget.top!),
              Expanded(child: body),
            ]),
    );
  }

  /// Дата последнего завершённого прохождения — для сортировки
  /// вкладки "Выполненные" по дате.
  DateTime? _lastDoneAt(TaskPlan t) {
    final finished = [
      for (final r in t.runs)
        if (r.status == 'done' && r.finishedAt != null) r.finishedAt!
    ];
    if (finished.isEmpty) return null;
    return finished.reduce((a, b) => a.isAfter(b) ? a : b);
  }

  Widget _list(ThemeData theme, List<TaskPlan> items,
      {required bool showDoneBadge}) {
    return ListView(
      padding: const EdgeInsets.all(12),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        for (final t in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SwipeToDelete(
              itemKey: '${showDoneBadge ? 'done-' : ''}${t.id ?? t.title}',
              title: tr('Удалить задание?'),
              message: tr(
                  '«{title}» будет удалено вместе с результатами. Отменить нельзя.',
                  {'title': t.title}),
              confirmLabel: tr('Удалить'),
              onConfirmed: () => _remove(t),
              child: Press3D(
                padding: EdgeInsets.zero,
                accent: t.removed
                    ? theme.colorScheme.error
                    : (t.done ? Colors.green : theme.colorScheme.primary),
                onTap: () => _open(t),
                child: ListTile(
                  leading: Icon(
                    t.removed
                        ? Icons.block
                        : (t.done ? Icons.task_alt : Icons.assignment_outlined),
                    color: t.removed
                        ? theme.colorScheme.error
                        : (t.done ? Colors.green : theme.colorScheme.primary),
                  ),
                  title: Text(t.title),
                  subtitle: Text([
                    tr('{n} ступ., {m} этап.',
                        {'n': t.stages.length, 'm': t.stepCount}),
                    if (t.removed) tr('снято тренером'),
                    if (showDoneBadge && _lastDoneAt(t) != null)
                      tr('выполнено {d}', {'d': _shortDate(_lastDoneAt(t)!)})
                    else if (t.done)
                      tr('выполнено: {n}', {
                        'n': t.runs.where((r) => r.status == 'done').length
                      }),
                    if (t.dueAt != null)
                      tr('до {d}', {
                        'd':
                            '${t.dueAt!.day}.${t.dueAt!.month.toString().padLeft(2, '0')}'
                      }),
                    if ((t.repeatRule ?? '').isNotEmpty)
                      repeatLabel(t.repeatRule),
                  ].join(' · ')),
                  trailing: const Icon(Icons.chevron_right),
                ),
              ),
            ),
          ),
      ],
    );
  }

  static String _shortDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
}
