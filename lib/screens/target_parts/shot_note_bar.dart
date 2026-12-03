
part of '../target_screen.dart';

class _ShotNoteBar extends StatefulWidget {
  const _ShotNoteBar();

  @override
  State<_ShotNoteBar> createState() => _ShotNoteBarState();
}

class _ShotNoteBarState extends State<_ShotNoteBar> {
  final _ctl = TextEditingController();
  bool _scanning = false;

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
    if (text.isEmpty || shot == null) {
      return;
    }
    final store = context.read<AppDataStore>();
    CommentsRepository(store.db).add(Comment(
      id: const Uuid().v4(),
      sessionId: vm.session.id,
      level: CommentLevel.shot,
      shotId: shot.id,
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
    final notes = shot == null
        ? const <Comment>[]
        : CommentsRepository(store.db).forShot(vm.session.id, shot.id);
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
          Row(children: [
            Expanded(
              child: TextField(
                controller: _ctl,
                enabled: shot != null,
                minLines: 1,
                maxLines: 3,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _save(vm),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: shot == null
                      ? tr('Сначала сделайте выстрел')
                      : tr('Отметка к выстрелу'),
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
                  suffixIcon: IconButton(
                    icon: Icon(Icons.send, color: cs.primary),
                    onPressed: shot == null ? null : () => _save(vm),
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
