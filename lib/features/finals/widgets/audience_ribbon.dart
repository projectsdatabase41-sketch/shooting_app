import 'dart:async';

import 'package:flutter/material.dart';

import '../../../i18n/i18n.dart';
import '../logic/cheers.dart';

/// Лента общего чата зрителей (отзыв 11, пункт 7).
///
/// Показываются последние несколько сообщений — это эфир во время финала, а не
/// переписка: старые уходят сами. Поле ввода есть только там, где передан
/// [onSend] (зритель); у остальных ролей лента только для чтения.
class AudienceRibbon extends StatefulWidget {
  const AudienceRibbon({super.key, required this.feed, this.onSend});

  final AudienceFeed feed;

  /// Отправить сообщение; `null` — лента только для чтения.
  final void Function(String text)? onSend;

  @override
  State<AudienceRibbon> createState() => _AudienceRibbonState();
}

class _AudienceRibbonState extends State<AudienceRibbon> {
  final _ctl = TextEditingController();
  Timer? _prune;

  @override
  void initState() {
    super.initState();
    _prune = Timer.periodic(const Duration(seconds: 5), (_) => widget.feed.prune());
  }

  @override
  void dispose() {
    _prune?.cancel();
    _ctl.dispose();
    super.dispose();
  }

  void _send() {
    final send = widget.onSend;
    if (send == null) return;
    final t = AudienceFeed.clean(_ctl.text);
    if (t == null) return;
    send(t);
    _ctl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final send = widget.onSend;
    return ListenableBuilder(
      listenable: widget.feed,
      builder: (_, __) {
        final items = widget.feed.last;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          if (items.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final m in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(
                            text: '${m.name}: ',
                            style: TextStyle(
                                fontWeight: FontWeight.w700, color: cs.primary),
                          ),
                          TextSpan(text: m.text),
                        ]),
                        style: theme.textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          if (send != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _ctl,
                    textInputAction: TextInputAction.send,
                    maxLength: AudienceFeed.maxText,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      isDense: true,
                      counterText: '',
                      hintText: tr('Сказать всем…'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  tooltip: tr('Отправить'),
                  onPressed: _send,
                  icon: const Icon(Icons.send, size: 18),
                ),
              ]),
            ),
        ]);
      },
    );
  }
}
