import 'dart:async';

import 'package:flutter/material.dart';

/// Всплывающее уведомление поверх всего приложения (включая диалоги, листы и
/// страницы): вставляется в корневой Overlay навигатора. Отзыв 19: сообщение
/// «Ссылка на модель отправлена» должно быть поверх всех окон, а обычный
/// SnackBar мог оказываться под открытым листом/шторкой.
void showTopToast(BuildContext context, String text, {IconData? icon}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  final cs = Theme.of(context).colorScheme;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => Positioned(
      left: 16,
      right: 16,
      top: MediaQuery.paddingOf(ctx).top + 70,
      child: IgnorePointer(
        child: Material(
          color: Colors.transparent,
          child: Center(
            child: Semantics(
              liveRegion: true,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 460),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: cs.inverseSurface,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(color: Colors.black38, blurRadius: 16, offset: Offset(0, 6)),
                  ],
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon ?? Icons.check_circle_outline,
                      size: 18, color: cs.onInverseSurface),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      text,
                      style: TextStyle(color: cs.onInverseSurface, fontSize: 13),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  Timer(const Duration(seconds: 3), () {
    try {
      entry.remove();
      entry.dispose();
    } catch (_) {}
  });
}
