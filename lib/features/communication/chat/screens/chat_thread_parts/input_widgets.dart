
part of '../chat_thread_screen.dart';

class _KeyboardPad extends StatelessWidget {
  final Widget child;
  const _KeyboardPad({required this.child});

  @override
  Widget build(BuildContext context) => Transform.translate(
      offset: Offset(0, -MediaQuery.viewInsetsOf(context).bottom),
      child: child);
}

/// Нижний отступ поля ввода (жестовая панель): виден, пока клавиатура закрыта.
/// Отдельный виджет — чтобы высота клавиатуры не пересобирала весь экран.
class _InputSafeArea extends StatelessWidget {
  final bool emojiOpen;
  final Widget child;
  const _InputSafeArea({required this.emojiOpen, required this.child});

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        bottom: !emojiOpen && MediaQuery.viewInsetsOf(context).bottom == 0,
        child: child,
      );
}

/// Кнопка записи: тап, удержание с анимацией (рост в 2 раза и круг загрузки), свайп вверх — закрепить.
