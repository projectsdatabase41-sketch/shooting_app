
part of '../target_screen.dart';

class _Section extends StatelessWidget {
  final String title;
  final double height;
  final Widget child;

  /// Прокрутка всей страницы: вложенные списки сами её не листают, поэтому заголовок раздела
  /// тянется пальцем (двигает страницу), а упор вложенного списка в край передаёт остаток
  /// движения странице. Иначе из нижнего раздела нельзя было вернуться вверх.
  final ScrollController scroll;
  const _Section(
      {required this.title,
      required this.height,
      required this.child,
      required this.scroll});

  void _by(double dy) {
    if (!scroll.hasClients) return;
    final p = scroll.position;
    scroll.jumpTo(
        (p.pixels + dy).clamp(p.minScrollExtent, p.maxScrollExtent).toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Фон раздела — явный и непрозрачный. Раньше секции стояли на
    // прозрачном фоне экрана, и при прокрутке сквозь них выступала цветная
    // маска обоев: «комментарии к тренировке становятся фиолетовыми»
    // (отзывы 22.11, №16). Подсветку нажатия у самой секции снимаем в
    // _bottomSection: у ленты заметок она не нужна.
    return Material(
      color: cs.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: (d) => _by(-d.delta.dy),
            child: Column(children: [
              const Divider(height: 24),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Row(children: [
                  Expanded(
                      child: Text(title,
                          style: Theme.of(context).textTheme.titleMedium)),
                  Icon(Icons.drag_handle,
                      size: 20, color: Theme.of(context).hintColor),
                ]),
              ),
            ]),
          ),
          SizedBox(
            height: height,
            child: NotificationListener<OverscrollNotification>(
              onNotification: (n) {
                if (n.metrics.axis == Axis.vertical && n.overscroll != 0) {
                  _by(n.overscroll);
                }
                return false;
              },
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

/// Раздел «Разбор» без фиксированной высоты: заголовок + содержимое,
/// которое растёт по мере необходимости. Используется вместо _Section,
/// чтобы убрать вложенный скролл (плоский список на странице).
class _StatisticsSection extends StatelessWidget {
  final String title;
  final Widget child;

  const _StatisticsSection({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Тот же непрозрачный фон, что и у _Section: заголовок разбора не должен
    // «краситься» маской обоев при прокрутке (отзывы 22.11, №16).
    return Material(
      color: cs.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Row(children: [
              Expanded(
                  child: Text(title,
                      style: Theme.of(context).textTheme.titleMedium)),
              Icon(Icons.drag_handle,
                  size: 20, color: Theme.of(context).hintColor),
            ]),
          ),
          child,
        ],
      ),
    );
  }
}

/// Полоса-переключатель разделов под мишенью.
///
/// Решение владельца (отзывы 22.11): мишень и «крутилка» остаются на месте, а
/// полоса выбирает, что показать ниже, — вместо длинной ленты всех разделов.
/// Кнопки строятся из уже готового списка доступных страниц, поэтому скрытые
/// в «Разделах» и недоступный «Тренер» сюда не попадают сами собой. Полоса
/// листается вбок: на узком телефоне пять подписей в ширину не влезают, а
/// переносить их на вторую строку нельзя — она отнимает место у раздела.
/// Список выстрелов раздела «Выстрелы» (отзыв 23.11 №1): номер, значение,
/// стрелка направления, заголовок «Серия N» и сумма в конце.
///
/// Раньше владелец просил список рядом с мишенью справа — на широком экране
/// он и так стоит справа от мишени, на телефоне это выбранный раздел под
/// полосой (мишень занимает верхнюю часть).
class _SectionsSwitcher extends StatefulWidget {
  final List<WorkspacePage> pages;
  final WorkspacePage? selected;
  final ValueChanged<WorkspacePage> onSelect;

  const _SectionsSwitcher({
    required this.pages,
    required this.selected,
    required this.onSelect,
  });

  /// Высота кнопки: полоса должна быть компактной (~40 px по макету).
  static const double _height = 40;

  /// Полная высота полосы с отступами — от неё считает раскладка мишени,
  /// поэтому константа одна: раньше в арифметике стояло 48 «на глаз».
  static const double totalHeight = _height + 8;

  @override
  State<_SectionsSwitcher> createState() => _SectionsSwitcherState();
}

class _SectionsSwitcherState extends State<_SectionsSwitcher> {
  /// Ключи кнопок: выбранную надо подтянуть в видимую зону. Полоса
  /// прокручивается вбок, а выбор бывает программным (переход «к разделу»
  /// из обзора), и без подтягивания активная кнопка остаётся за краем.
  final Map<WorkspacePage, GlobalKey> _keys = {};

  @override
  void didUpdateWidget(covariant _SectionsSwitcher old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _revealSelected();
  }

  @override
  void initState() {
    super.initState();
    _revealSelected();
  }

  void _revealSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = widget.selected == null ? null : _keys[widget.selected]?.currentContext;
      if (ctx == null || !mounted) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _SectionsSwitcher._height,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final page in widget.pages)
              Padding(
                key: _keys.putIfAbsent(page, () => GlobalKey()),
                padding: const EdgeInsets.only(right: 8),
                child: _button(context, page),
              ),
          ],
        ),
      ),
    );
  }

  /// Иконка раздела для круглой кнопки (отзыв 23.11 №5: «круглые кнопки
  /// с картинкой, при нажатии превращается в овальную с текстом»).
  static IconData _iconFor(WorkspacePage page) => switch (page) {
        WorkspacePage.target => Icons.adjust,
        WorkspacePage.statistics => Icons.insights_outlined,
        WorkspacePage.shots => Icons.format_list_numbered,
        WorkspacePage.assistant => Icons.auto_awesome_outlined,
        WorkspacePage.notes => Icons.sticky_note_2_outlined,
        WorkspacePage.coach => Icons.person_outline,
      };

  Widget _button(BuildContext context, WorkspacePage page) {
    final cs = Theme.of(context).colorScheme;
    final active = page == widget.selected;
    final radius = BorderRadius.circular(_SectionsSwitcher._height / 2);
    // Выбранная кнопка — овал «иконка + подпись», остальные — круг с иконкой.
    // Анимация размеров и ширины плавная (250 мс), как просил владелец.
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      height: _SectionsSwitcher._height,
      decoration: BoxDecoration(
        color: active ? cs.primary : cs.surfaceContainer,
        borderRadius: radius,
        border: Border.all(color: active ? Colors.transparent : cs.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => widget.onSelect(page),
          borderRadius: radius,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: active ? 14 : 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: _SectionsSwitcher._height,
                  child: Center(
                    child: Icon(
                      _iconFor(page),
                      size: 20,
                      color: active ? cs.onPrimary : cs.onSurface,
                    ),
                  ),
                ),
                // Подпись появляется только у выбранной, с лёгким сдвигом —
                // резкое появление текста рядом с круглой иконкой выглядит
                // как подмена кнопки.
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: active
                      ? Padding(
                          key: const ValueKey('label'),
                          padding: const EdgeInsets.only(right: 6, left: 2),
                          child: Text(
                            page.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: cs.onPrimary,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(key: ValueKey('empty')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Мишень, панель правки и колесо. [height] задан на рабочем столе тренировки (мишень касанием,
/// отметка к выстрелу, кнопка отмены выстрела); без него — мишень этапа задания (прежняя раскладка).
class _TargetPage extends StatelessWidget {
  final double? height;
  /// Компактный режим горизонтали (отзыв 27.11): только мишень и кнопка
  /// отмены — без поля заметки и колеса, их рисует сама раскладка.
  final bool compact;
  const _TargetPage({this.height, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TargetViewModel>();
    final workspace = height != null;
    // Рамка вокруг мишени: ClipRect держит увеличенную мишень внутри отведённой области.
    // Непрозрачная подложка (отзыв 26.11: «сиреневая маска» на мишени):
    // полупрозрачные поверхности темы просвечивали обои, и мишень выглядела
    // залитой цветом. Под мишенью — плотный фон, обои остаются за карточкой.
    final canvas = ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ClipRect(
          child: TargetCanvas(addByTouch: workspace, showCornerValues: false),
        ),
      ),
    );
    if (!workspace) {
      return Column(
        children: [
          Expanded(child: canvas),
          if (vm.isEditing) const _EditActionBar() else const _ShotActionBar(),
          const _ShotWheelBar(),
        ],
      );
    }
    return Column(
      children: [
        SizedBox(
          height: height,
          child: Stack(
            children: [
              Positioned.fill(child: canvas),
              // Отмена последнего выстрела: маленький кружок справа сверху, не зависит от зума
              // мишени и уезжает вместе со страницей при прокрутке.
              //
              // На пристрелочной серии кружок опускается ниже: в правом верхнем
              // углу стоит загнутый уголок пристрелки, и кружок накрывал его
              // собой — уголок выглядел обрезанным, то есть «не верным»
              // (отзыв 22.11, №7). Сдвиг вниз на 30 px = высота уголка с
              // запасом, поэтому они больше не пересекаются ни при каком зуме.
            ],
          ),
        ),
        if (!compact) ...[
          if (vm.isEditing) const _EditActionBar() else const _ShotNoteBar(),
          const _ShotWheelBar(),
        ],
      ],
    );
  }
}

/// Под мишенью: поле «отметка к выстрелу» (заметка уровня выстрела). У мишеней «попал/мимо» —
/// ещё две кнопки; фотоопределение выстрелов — только в режиме разработчика.
