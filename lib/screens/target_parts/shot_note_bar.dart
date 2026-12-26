
part of '../target_screen.dart';

class _ShotNoteBar extends StatefulWidget {
  const _ShotNoteBar();

  @override
  State<_ShotNoteBar> createState() => _ShotNoteBarState();
}

class _ShotNoteBarState extends State<_ShotNoteBar> {
  final _ctl = TextEditingController();
  bool _scanning = false;

  /// Отзыв 21: поле заметки пишет то к тренировке (вся сессия), то к
  /// выстрелу. Переключатель — кнопка внутри поля; по умолчанию — к выстрелу.
  bool _sessionMode = false;

  /// Идёт запрос к ИИ за новыми шаблонами (отзыв 21).
  bool _generating = false;

  /// Стартовый набор уже отправлен в личную базу (один раз на экран).
  bool _templatesQueued = false;

  /// Пополнить шаблоны отзывов по истории заметок к выстрелам (отзыв 21).
  Future<void> _generateTemplates() async {
    if (_generating) return;
    setState(() => _generating = true);
    try {
      final svc = ShotNoteTemplatesService(context.read<AppDataStore>().db);
      final n = await svc.generateFromHistory();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(n == 0
                ? tr('Новых шаблонов не появилось')
                : tr('Добавлено шаблонов: {n}', {'n': n}))));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(friendlyError(e))));
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  /// Скругление рамки поля «отметка к выстрелу».
  ///
  /// Владелец просил скруглить сильнее («поле ввода с текстом. сначала сделай
  /// выстрел нужно больше округлить рамку», отзывы 22.11, №4): обычные 12 из
  /// темы на этом поле читались как почти прямой угол. 20 — заметное
  /// скругление, но ещё не «таблетка».
  static const _noteBorder = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(20)),
  );

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _save(TargetViewModel vm) {
    final text = _ctl.text.trim();
    final shot = vm.selectedShot;
    if (text.isEmpty) return;
    if (!_sessionMode && shot == null) {
      return;
    }
    final store = context.read<AppDataStore>();
    CommentsRepository(store.db).add(Comment(
      id: const Uuid().v4(),
      sessionId: vm.session.id,
      level: _sessionMode ? CommentLevel.session : CommentLevel.shot,
      shotId: _sessionMode ? null : shot?.id,
      authorRole: store.workMode == WorkMode.coach
          ? AuthorRole.coach
          : AuthorRole.athlete,
      text: text,
      createdAt: DateTime.now(),
    ));
    vm.noteExternalEdit();
    _ctl.clear();
    FocusScope.of(context).unfocus();
    setState(() {});
  }

  Future<void> _scanPhoto(TargetViewModel vm) async {
    setState(() => _scanning = true);
    try {
      final knownHolesMm = [
        for (final s in [...vm.session.shots, ...vm.session.trash])
          PixelPoint(s.xMm, s.yMm)
      ];
      final points = await Navigator.of(context).push<List<PixelPoint>>(
        MaterialPageRoute(
            builder: (_) =>
                PhotoScanScreen(face: vm.face, knownHolesMm: knownHolesMm)),
      );
      if (points == null || points.isEmpty || !mounted) return;
      final added = vm.addScannedShots(points);
      if (added < points.length && mounted) showPauseAddHint(context);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TargetViewModel>();
    final shot = vm.selectedShot;
    final store = context.watch<AppDataStore>();
    final notes = _sessionMode
        ? CommentsRepository(store.db).forSession(vm.session.id)
        : (shot == null
            ? const <Comment>[]
            : CommentsRepository(store.db).forShot(vm.session.id, shot.id));
    final templateService = ShotNoteTemplatesService(store.db);
    final direction =
        (_sessionMode || shot == null) ? '' : ShotNoteTemplatesService.directionForShot(shot.xMm, shot.yMm);
    final templates = templateService.suggestions(direction: direction, limit: 10);
    // Теги-подсказки — частые фразы из прошлых заметок к выстрелам
    // (запрос 26.12.2026); в режиме отзыва к тренировке не показываем.
    final tags = _sessionMode ? const <(String, int)>[] : shotNoteTags(store.db);
    // Отзыв 21: шаблоны синхронизируются с личной базой. Стартовый набор
    // (засеян при первом показе) отправляем один раз в фоне.
    if (!_templatesQueued) {
      _templatesQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(templateService.syncTemplates());
      });
    }
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (vm.canEditShots && vm.face.hitMiss)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Expanded(
                  child: Raised3DButton(
                    icon: Icons.check_circle_outline,
                    label: tr('Попал'),
                    baseColor: Colors.green.shade700,
                    onTap: () => vm.canAddShotNow
                        ? vm.addHitMiss(true)
                        : showPauseAddHint(context),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Raised3DButton(
                    icon: Icons.highlight_off,
                    label: tr('Мимо'),
                    baseColor: Colors.red.shade700,
                    onTap: () => vm.canAddShotNow
                        ? vm.addHitMiss(false)
                        : showPauseAddHint(context),
                  ),
                ),
              ]),
            ),
          if (notes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(notes.last.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall),
            ),
          // Отзыв 21: готовые шаблоны-кнопки (не больше 10). Для выстрела
          // вправо/влево первой идёт фраза про стойку правее/левее мишени.
          // «Шаблоны ИИ» — попросить ИИ дополнить набор по истории заметок.
          if (vm.canEditShots || _sessionMode)
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final t in templates)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(t.text, style: const TextStyle(fontSize: 12)),
                        onPressed: () {
                          _ctl.value = TextEditingValue(
                            text: t.text,
                            selection: TextSelection.collapsed(offset: t.text.length),
                          );
                          templateService.registerUse(t.id);
                          unawaited(templateService.syncTemplates());
                          setState(() {});
                        },
                      ),
                    ),
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.auto_awesome, size: 14),
                    label: Text(_generating ? tr('Подбираю…') : tr('Шаблоны ИИ')),
                    onPressed: _generating ? null : _generateTemplates,
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          // Теги-подсказки: тап вставляет текст и сохраняет тем же путём,
          // что кнопка send (_save).
          if (tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: ShotNoteTagChips(
                tags: tags,
                onTag: (tag) {
                  _ctl.value = TextEditingValue(
                    text: tag,
                    selection: TextSelection.collapsed(offset: tag.length),
                  );
                  _save(vm);
                },
              ),
            ),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _ctl,
                enabled: _sessionMode || shot != null,
                minLines: 1,
                maxLines: 3,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _save(vm),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: _sessionMode
                      ? tr('Отзыв к тренировке')
                      : (shot == null
                          ? tr('Сначала сделайте выстрел')
                          : tr('Отметка к выстрелу')),
                  // Крупное скругление у рамки и подсказки «Сначала сделайте
                  // выстрел» (отзывы 22.11, №4) — см. _noteBorder.
                  border: _noteBorder,
                  enabledBorder: _noteBorder,
                  disabledBorder: _noteBorder,
                  focusedBorder: _noteBorder,
                  // Явная заливка: без неё сквозь поле просвечивал фон экрана
                  // с маской обоев, и подсказка «меняла цвет» при прокрутке
                  // (отзывы 22.11, №16).
                  filled: true,
                  fillColor: cs.surfaceContainer,
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: _sessionMode
                            ? tr('Отзыв к тренировке — переключить на отзыв к выстрелу')
                            : tr('Отзыв к выстрелу — переключить на отзыв к тренировке'),
                        icon: Icon(
                            _sessionMode
                                ? Icons.flag_outlined
                                : Icons.my_location_outlined,
                            color: cs.primary),
                        onPressed: () =>
                            setState(() => _sessionMode = !_sessionMode),
                      ),
                      IconButton(
                        icon: Icon(Icons.send, color: cs.primary),
                        onPressed:
                            (_sessionMode || shot != null) ? () => _save(vm) : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Фотоопределение выстрелов — только для разработчика (потом отдельным модулем).
            if (friendlyErrorDevMode && vm.canEditShots) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: tr('Фото мишени'),
                icon: const Icon(Icons.photo_camera_outlined),
                onPressed: _scanning ? null : () => _scanPhoto(vm),
              ),
            ],
          ]),
        ],
      ),
    );
  }
}

/// Страница «Статистика» рабочего стола — разбор текущей тренировки с
/// переключателем серий.
///
/// Раньше это была шторка поверх мишени. Теперь — обычная страница, на
/// которую переходят свайпом: пользователь просил листать между
/// мишенью, разбором и ассистентом, а шторка поверх экрана листаться не
/// умеет и закрывает мишень целиком.
