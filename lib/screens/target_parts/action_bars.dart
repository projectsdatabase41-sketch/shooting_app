
part of '../target_screen.dart';

class _EditActionBar extends StatelessWidget {
  const _EditActionBar();

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TargetViewModel>();
    final cs = Theme.of(context).colorScheme;
    // Заметка и удаление — только у уже существующего выстрела (id
    // есть, и CommentsThreadSheet/deleteSelected могут к нему
    // обратиться). У черновика новой пробоины id появится только после
    // "Сохранить" — до этого ни комментировать, ни удалять нечего.
    final existingShot = vm.isAddingNew ? null : vm.selectedShot;

    return Material(
      color: cs.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          // До четырёх кнопок сразу (Сохранить/Заметка/Удалить/
          // Отменить) на узком экране в Row с spaceEvenly не помещаются
          // — та же ошибка, что уже была с нижней навигацией. Горизон-
          // тальная прокрутка не даёт им обрезаться или перенестись.
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Raised3DButton(
                  dense: true,
                  icon: Icons.check,
                  label: tr('Сохранить'),
                  baseColor: cs.primary,
                  onTap: vm.confirmEdit,
                ),
                if (existingShot != null) ...[
                  const SizedBox(width: 12),
                  Raised3DButton(
                    dense: true,
                    icon: Icons.comment_outlined,
                    label: tr('Заметка'),
                    baseColor: cs.secondary,
                    onTap: () => CommentsThreadSheet.showForShot(
                        context, existingShot.id),
                  ),
                  const SizedBox(width: 12),
                  Raised3DButton(
                    dense: true,
                    icon: Icons.delete_outline,
                    label: tr('Удалить'),
                    baseColor: cs.error,
                    onTap: vm.deleteSelected,
                  ),
                ],
                const SizedBox(width: 12),
                Raised3DButton(
                  dense: true,
                  icon: Icons.close,
                  label: tr('Отменить'),
                  // Не error: эта кнопка ничего не удаляет и не портит,
                  // просто отбрасывает несохранённую правку — сильный
                  // красный здесь спорил бы с настоящим "Удалить" рядом.
                  baseColor: cs.outline,
                  onTap: vm.cancelEditing,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Кнопки под мишенью в режиме просмотра: «плюс» и «править».
///
/// Пришли на смену удержанию пальцем. Удержание ставило пробоину и
/// конфликтовало со всем сразу — с щипком, со свайпом страницы, с
/// прокруткой выстрелов; заплатки ловили часть случаев, но на рабочем
/// экране «часть» не годится. Кнопка не срабатывает сама, и это её
/// главное достоинство.
///
/// «Плюс» ставит новую пробоину в центре — дальше её тащат пальцем,
/// доводят компасом или колесом. «Править» берёт последний выстрел:
/// поправляют почти всегда именно его, и лишний выбор в списке ради
/// этого не нужен.
///
/// Обе — ОТДЕЛЬНЫЕ кнопки с объёмным ("3D") нажатием (решение
/// пользователя), а не два тапа внутри одной общей плашки: рельеф и
/// просадка при нажатии видны как раз потому, что у каждой кнопки
/// свой собственный контур и тень, а не общий фон на двоих.
class _ShotActionBar extends StatefulWidget {
  const _ShotActionBar();

  @override
  State<_ShotActionBar> createState() => _ShotActionBarState();
}

class _ShotActionBarState extends State<_ShotActionBar> {
  bool _scanning = false;

  Future<void> _scanPhoto(BuildContext context, TargetViewModel vm) async {
    setState(() => _scanning = true);
    try {
      final knownHolesMm = [
        for (final s in [...vm.session.shots, ...vm.session.trash])
          PixelPoint(s.xMm, s.yMm),
      ];
      final points = await Navigator.of(context).push<List<PixelPoint>>(
        MaterialPageRoute(
          builder: (_) =>
              PhotoScanScreen(face: vm.face, knownHolesMm: knownHolesMm),
        ),
      );
      if (points == null || points.isEmpty || !context.mounted) return;
      final added = vm.addScannedShots(points);
      if (added < points.length && context.mounted) showPauseAddHint(context);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TargetViewModel>();
    if (!vm.canEditShots) return const SizedBox.shrink();

    final hasShots = vm.session.shots.isNotEmpty;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        // Три полноразмерные 3D-кнопки впритык помещаются на широких
        // телефонах, но на узких (360dp и меньше — обычные Android)
        // рискуют обрезаться. Прокрутка — тот же приём, что и в панели
        // правки, вместо угадывания, скольким телефонам хватит места.
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (vm.face.hitMiss) ...[
                Raised3DButton(
                  icon: Icons.check_circle_outline,
                  label: tr('Попал'),
                  baseColor: Colors.green.shade700,
                  onTap: () => vm.canAddShotNow
                      ? vm.addHitMiss(true)
                      : showPauseAddHint(context),
                ),
                const SizedBox(width: 16),
                Raised3DButton(
                  icon: Icons.highlight_off,
                  label: tr('Мимо'),
                  baseColor: Colors.red.shade700,
                  onTap: () => vm.canAddShotNow
                      ? vm.addHitMiss(false)
                      : showPauseAddHint(context),
                ),
                const SizedBox(width: 16),
              ] else
                Raised3DButton(
                  icon: Icons.add_circle_outline,
                  label: tr('Выстрел'),
                  baseColor: Theme.of(context).colorScheme.primary,
                  onTap: () {
                    // На паузе позже минутного окна выстрел не добавляется.
                    // Молча ничего не делать нельзя — кнопка выглядела бы
                    // сломанной, поэтому объясняем, что надо продолжить.
                    if (!vm.canAddShotNow) {
                      showPauseAddHint(context);
                      return;
                    }
                    vm.beginAddNew();
                  },
                ),
              const SizedBox(width: 16),
              Raised3DButton(
                icon: Icons.edit_location_alt_outlined,
                label: tr('Править'),
                baseColor: Theme.of(context).colorScheme.secondary,
                // Правит ВЫБРАННЫЙ выстрел (см. selectedShot) — не всегда
                // последний: выбор мог прийти со свайпа по мишени или из
                // списка выстрелов (shot_list_sheet).
                onTap: hasShots ? vm.beginMoveSelected : null,
              ),
              if (friendlyErrorDevMode) ...[
                const SizedBox(width: 16),
                Raised3DButton(
                  icon: Icons.photo_camera_outlined,
                  label: tr('Фото'),
                  baseColor: Theme.of(context).colorScheme.tertiary,
                  onTap: _scanning ? null : () => _scanPhoto(context, vm),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Колесо под мишенью — единственный постоянный элемент под ней после
/// того, как нижняя панель значений уехала на углы бланка.
///
/// Один и тот же барабан работает в двух режимах (решение пользователя:
/// «пусть этот слайдер будет и без редактирования, но отвечает за
/// переход к предыдущему и следующему выстрелу»):
///
/// - **правка** — подбор десятой доли результата у черновика;
/// - **просмотр** — перелистывание выстрелов.
///
/// Направление в обоих случаях одинаковое: слева направо — назад,
/// справа налево — вперёд.
