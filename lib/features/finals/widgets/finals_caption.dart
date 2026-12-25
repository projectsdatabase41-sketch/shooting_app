import 'package:flutter/material.dart';

import '../logic/announcer.dart';

/// Отзыв 35: «текст на экране» — подпись того, что произносит диктор финала.
/// Последний резерв приоритета: записи пакета → ИИ в реальном времени →
/// голос телефона + текст → только текст (если и машинный голос недоступен).
class FinalsCaption extends StatelessWidget {
  const FinalsCaption({super.key, this.bottom = 88});

  final double bottom;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return ValueListenableBuilder<String?>(
      valueListenable: FinalsAnnouncer.caption,
      builder: (_, text, __) {
        if (text == null || text.isEmpty) return const SizedBox.shrink();
        return Positioned(
          left: 16,
          right: 16,
          bottom: bottom,
          child: IgnorePointer(
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 10)],
                ),
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(color: cs.onSurface),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
