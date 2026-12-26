import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show DeviceOrientation, SystemChrome;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../i18n/i18n.dart';
import '../models/comment.dart';
import '../services/comments_repository.dart';
import '../services/shot_note_tags.dart';
import '../state/app_data_store.dart';
import '../state/personalization_view_model.dart';
import '../state/target_view_model.dart';
import '../widgets/shot_note_tag_chips.dart';
import 'final_run_screen.dart' show ShotPad;

/// Режим концентрации: чёрный экран («как будто экран выключен»), по центру круг мишени без бумажного листа,
/// выстрел ставится касанием с лупой. Только яркие кнопки: справа вверху «свернуть», под мишенью «заметка»,
/// в самом низу «отмена выстрела».
class FocusTrainingScreen extends StatefulWidget {
  const FocusTrainingScreen({super.key});

  /// Открывает режим поверх экрана тренировки, передавая ему её вью-модель.
  static Future<void> open(BuildContext context) {
    final vm = context.read<TargetViewModel>();
    return Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (_, __, ___) => ChangeNotifierProvider<TargetViewModel>.value(value: vm, child: const FocusTrainingScreen()),
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  @override
  State<FocusTrainingScreen> createState() => _FocusTrainingScreenState();
}

class _FocusTrainingScreenState extends State<FocusTrainingScreen> {
  bool _holding = false;

  @override
  void initState() {
    super.initState();
    // Отзыв 21: упрощённый (концентрационный) вид — только вертикальный.
    // Круг мишени и кнопки рассчитаны на портрет; в альбомной ориентации
    // поле и подписи сжимались. Как в диктофоне: фиксируем портрет на время
    // режима и отпускаем ориентацию при выходе.
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  Future<void> _note(TargetViewModel vm) async {
    final shot = vm.selectedShot ?? (vm.session.shots.isEmpty ? null : vm.session.shots.last);
    if (shot == null) return;
    final store = context.read<AppDataStore>();
    // Теги-подсказки — частые фразы из прошлых заметок к выстрелам
    // (запрос 26.12.2026).
    final tags = shotNoteTags(store.db);
    final ctl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111111),
        title: Text(tr('Заметка к выстрелу'), style: const TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tags.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ShotNoteTagChips(
                  tags: tags,
                  // Тап по тегу — то же, что «Сохранить» с этим текстом.
                  onTag: (tag) => Navigator.pop(ctx, tag),
                ),
              ),
            TextField(
              controller: ctl,
              autofocus: true,
              minLines: 1,
              maxLines: 4,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(hintText: tr('Что почувствовали?'), hintStyle: const TextStyle(color: Colors.white54)),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: Text(tr('Сохранить'))),
        ],
      ),
    );
    ctl.dispose();
    if (text == null || text.isEmpty || !mounted) return;
    CommentsRepository(store.db).add(Comment(
      id: const Uuid().v4(),
      sessionId: vm.session.id,
      level: CommentLevel.shot,
      shotId: shot.id,
      authorRole: store.workMode == WorkMode.coach ? AuthorRole.coach : AuthorRole.athlete,
      text: text,
      createdAt: DateTime.now(),
    ));
    vm.noteExternalEdit();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TargetViewModel>();
    // Мишень в теме, выбранной в настройках (на чёрном фоне круг вырезается по краю мишени).
    final scheme = context.watch<PersonalizationViewModel>().scheme;
    final series = vm.session.shots.where((s) => s.seriesNo == vm.currentSeriesNo).toList();
    final canShoot = vm.canAddShotNow && !vm.isEditing;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(children: [
          Column(children: [
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                final side = (box.maxWidth < box.maxHeight ? box.maxWidth : box.maxHeight) - 24;
                return Center(
                  child: SizedBox(
                    width: side,
                    height: side,
                    // Круг мишени без квадратного листа: всё за кольцами чёрное.
                    child: ClipOval(
                      child: ColoredBox(
                        color: Colors.black,
                        child: ShotPad(
                          face: vm.face,
                          colors: scheme,
                          lockCenter: true,
                          marks: [for (final s in series) Offset(s.xMm, s.yMm)],
                          enabled: canShoot,
                          onHold: (v) => setState(() => _holding = v),
                          onShot: (mm) => vm.addShotAt(mm.dx, mm.dy),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
            // Кнопки снизу — маленькие, круглые, со значком действия.
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    disabledBackgroundColor: Colors.white24,
                    minimumSize: const Size(52, 52),
                  ),
                  tooltip: tr('Заметка'),
                  onPressed: vm.session.shots.isEmpty ? null : () => _note(vm),
                  icon: const Icon(Icons.edit_note),
                ),
                const SizedBox(width: 28),
                IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    disabledBackgroundColor: Colors.white24,
                    minimumSize: const Size(52, 52),
                  ),
                  tooltip: tr('Отменить выстрел'),
                  onPressed: vm.session.shots.isEmpty || !vm.canEditShots ? null : vm.undoLastShot,
                  icon: const Icon(Icons.undo),
                ),
              ]),
            ),
          ]),
          // Отзыв 28 №3: номер выстрела, который сейчас будет поставлен, —
          // крупно на чёрной области (не на мишени). В пристрелке — P{n},
          // в зачётных — очередной номер.
          if (canShoot)
            Positioned(
              left: 18,
              top: 10,
              child: Semantics(
                label: tr('Номер следующего выстрела'),
                child: Text(
                  vm.nextShotLabel,
                  key: const ValueKey('focus-next-shot-label'),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 40,
                      fontWeight: FontWeight.w800,
                      height: 1.1),
                ),
              ),
            ),
          // Свернуть режим — круглая яркая кнопка справа вверху.
          Positioned(
            top: 8,
            right: 8,
            child: IgnorePointer(
              ignoring: _holding,
              child: IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, minimumSize: const Size(52, 52)),
                tooltip: tr('Свернуть'),
                icon: const Icon(Icons.close_fullscreen),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
          if (!vm.canAddShotNow)
            Positioned(
              left: 16,
              right: 80,
              top: 18,
              child: Text(tr('Начните тренировку, чтобы ставить выстрелы'), style: const TextStyle(color: Colors.white70)),
            ),
        ]),
      ),
    );
  }
}
