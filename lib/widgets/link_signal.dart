import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import 'glass_route.dart';

/// Как сейчас идут сообщения этой переписки:
/// SB — через базу сервера мессенджера (записываются и читаются по опросу);
/// RT — Realtime: живой канал через сервер, в базу не пишутся;
/// P2P — прямое соединение WebRTC между устройствами, сервер не видит текст.
enum LinkMode { sb, rt, p2p }

LinkMode linkMode({required bool direct, required bool live}) => direct
    ? LinkMode.p2p
    : live
        ? LinkMode.rt
        : LinkMode.sb;

extension LinkModeInfo on LinkMode {
  /// Техническое сокращение; по умолчанию в интерфейсе не показывается
  /// (спрятано за режим разработчика, отзыв владельца 22.11, 19:13).
  String get label => switch (this) {
        LinkMode.sb => 'SB',
        LinkMode.rt => 'RT',
        LinkMode.p2p => 'P2P'
      };

  /// Старый фиксированный цвет (вариант для тёмной темы). Оставлен для
  /// совместимости: на светлой теме эти оттенки не читаются на белом,
  /// поэтому в интерфейсе цвет берётся через [colorOn].
  Color get color => switch (this) {
        LinkMode.sb => const Color(0xFFFFB300),
        LinkMode.rt => const Color(0xFF8BC34A),
        LinkMode.p2p => const Color(0xFF3DDC84),
      };

  /// Цвет щита под текущую тему (отзыв владельца 22.11, 19:13): серый — в сети
  /// и работает SB (низкий уровень шифрования), жёлтый — RT (средний),
  /// зелёный — P2P (максимальный). В светлой теме жёлтый и зелёный берём
  /// затемнённые из схемы: светлый янтарь/салатовый на белом не читается.
  Color colorOn(ColorScheme cs) => switch (this) {
        LinkMode.sb => cs.onSurfaceVariant,
        LinkMode.rt => cs.secondary,
        LinkMode.p2p => cs.brightness == Brightness.dark
            ? const Color(0xFF3DDC84)
            : cs.tertiary,
      };

  IconData get icon => switch (this) {
        LinkMode.sb => Icons.storage_outlined,
        LinkMode.rt => Icons.bolt,
        LinkMode.p2p => Icons.verified_user_outlined,
      };

  String get title => switch (this) {
        LinkMode.sb => tr('SB — нет связи с собеседником'),
        LinkMode.rt => tr('RT — через сервер мессенджера'),
        LinkMode.p2p => tr('P2P — напрямую с собеседником'),
      };

  String get description => switch (this) {
        LinkMode.sb => tr(
            'Сообщения хранятся в базе мессенджера, пока собеседник их не прочитает. Работает, если собеседник не в сети и другие способы связи недоступны.'),
        LinkMode.rt => tr(
            'Соединение с собеседником через сервер мессенджера. Включается, если прямое соединение (P2P) недоступно.'),
        LinkMode.p2p => tr(
            'Соединение напрямую с собеседником. Подключается автоматически.'),
      };

  /// Уровень шифрования простыми словами (отзыв владельца 22.11, 19:13:
  /// «объяснения написать коротко, уровень шифрования, низкий, средний
  /// и максимальный»). Ровно эти три слова — для tooltip и диалога.
  String get encryptionLevel => switch (this) {
        LinkMode.sb => tr('низкий'),
        LinkMode.rt => tr('средний'),
        LinkMode.p2p => tr('максимальный'),
      };

  /// Одна строка пояснения к уровню: что именно значит на практике.
  String get encryptionNote => switch (this) {
        LinkMode.sb => tr(
            'Сообщение лежит в базе сервера, пока собеседник его не заберёт.'),
        LinkMode.rt => tr(
            'Сервер видит текст в момент доставки, но не хранит его в базе.'),
        LinkMode.p2p => tr(
            'Сообщение идёт напрямую между устройствами, сервер не видит текст.'),
      };
}

/// Значок связи в шапке переписки: щит с буквой «N» внутри. Цвет щита —
/// уровень шифрования, подпись вместо него не нужна обычному пользователю.
/// Так задумано по отзыву владельца 22.11, 19:13: «стоит сделать символом
/// щита где сейчас SB и другие… а то как сейчас спрятать за режим разработчика».
class LinkSignal extends StatefulWidget {
  final LinkMode mode;
  const LinkSignal({super.key, required this.mode});

  @override
  State<LinkSignal> createState() => _LinkSignalState();
}

class _LinkSignalState extends State<LinkSignal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(seconds: 2));
  late final Animation<double> _scale = Tween(begin: 1.0, end: 1.07).animate(
      CurvedAnimation(parent: _pulse, curve: Curves.easeInOut));

  bool get _shouldPulse => widget.mode == LinkMode.p2p;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant LinkSignal old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (_shouldPulse && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!_shouldPulse && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// Размер щита: в шапке чата рядом с именем собеседника, крупнее не влезает.
  /// Размер щита: 25.11 было 36, владелец попросил «на 20% меньше, линии
  /// тоньше, свечение мягче, буква ровно по центру» — 28.8 ≈ 29.
  static const double _shieldSize = 29;

  /// Отзыв 17: пояснение уровней было длинным и повторялось. Теперь коротко:
  /// крупно активный уровень и три строки-подписи. Это «конфиденциальность»,
  /// а не «шифрование» — шифрование есть всегда, меняется только то, сколько
  /// видит сервер.
  static void explain(BuildContext context, LinkMode current) {
    showGlassDialog<void>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          title: Text(tr('Конфиденциальность')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.shield_outlined, size: 34, color: current.colorOn(cs)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Сейчас активно'),
                          style: Theme.of(ctx).textTheme.labelSmall),
                      Text(current.encryptionLevel,
                          style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: current.colorOn(cs))),
                    ],
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              Text(current.encryptionNote,
                  style: Theme.of(ctx).textTheme.bodySmall),
              const SizedBox(height: 14),
              for (final m in LinkMode.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    Icon(Icons.shield_outlined,
                        size: 18, color: m.colorOn(cs)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(m.encryptionLevel,
                          style: TextStyle(
                              fontWeight: m == current
                                  ? FontWeight.w800
                                  : FontWeight.w400,
                              color: m == current ? cs.onSurface : cs.onSurfaceVariant)),
                    ),
                    if (m == current)
                      Icon(Icons.check, size: 16, color: m.colorOn(cs)),
                  ]),
                ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(tr('Закрыть')))
          ],
        );
      },
    );
  }
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mode = widget.mode;
    final color = mode.colorOn(cs);
    // Сокращений SB/RT/P2P в шапке нет вообще — ни для пользователя, ни в
    // режиме разработчика (отзыв 23.11: «в шапке щит с буквой н, а правее
    // п2п или сб — исправь, оставь только щит»). Состояние читается по
    // цвету щита, подробности — в диалоге по нажатию.
    return Semantics(
      button: true,
      label: '${tr('Щит связи')}: ${mode.encryptionLevel}',
      child: GestureDetector(
        onTap: () => explain(context, mode),
        behavior: HitTestBehavior.opaque,
        child: Tooltip(
          // Подпись даём через Semantics выше, иначе Tooltip прочитают дважды.
          excludeFromSemantics: true,
          message:
              '${tr('Конфиденциальность')}: ${mode.encryptionLevel}\n${mode.encryptionNote}',
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Щит и «N» — один значок: буква по центру щита.
                // Ревью Синего (часть 1, п. 6): активный (максимальный) щит
                // мягко пульсирует — привлекает внимание без мигания.
                ScaleTransition(
                  scale: _scale,
                  child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(Icons.shield_outlined, size: _shieldSize, color: color),
                    // Щит 29 px: буква по центру (без сдвига), тоньше и
                    // мягче — отзыв 70c12914.
                    Text(
                      'N',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: color.withValues(alpha: 0.92),
                          height: 1),
                    ),
                  ],
                ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}