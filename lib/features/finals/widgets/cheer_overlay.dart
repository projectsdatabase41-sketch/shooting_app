import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../logic/cheers.dart';

/// Смайлики-оверлей поверх табло финала (отзыв 11, пункт 7).
///
/// Каждая новая реакция из [CheerFeed] всплывает снизу вверх и растворяется,
/// слегка уходя в сторону; одновременно их немного. Оверлей ничего не ловит
/// тапом: мишень, кнопки и табло под ним остаются рабочими.
class CheerOverlay extends StatefulWidget {
  const CheerOverlay({super.key, required this.feed});

  final CheerFeed feed;

  @override
  State<CheerOverlay> createState() => _CheerOverlayState();
}

class _CheerOverlayState extends State<CheerOverlay> with TickerProviderStateMixin {
  final _flying = <_FlyingCheer>[];
  int _seen = 0;
  late final Timer _prune;

  @override
  void initState() {
    super.initState();
    _seen = widget.feed.revision;
    widget.feed.addListener(_onFeed);
    // Раз в секунду выкидываем то, что уже не показывается, — иначе список
    // растёт за весь финал.
    _prune = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _flying.removeWhere((f) => f.done));
    });
  }

  @override
  void dispose() {
    widget.feed.removeListener(_onFeed);
    _prune.cancel();
    for (final f in _flying) {
      f.controller.dispose();
    }
    super.dispose();
  }

  void _onFeed() {
    if (!mounted) return;
    if (widget.feed.revision == _seen) return;
    _seen = widget.feed.revision;
    final last = widget.feed.items.isEmpty ? null : widget.feed.items.last;
    if (last == null) return;
    _spawn(last.kind, last.name);
  }

  void _spawn(String kind, String name) {
    final rnd = math.Random();
    final ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2600));
    final f = _FlyingCheer(
      controller: ctrl,
      emoji: CheerFeed.kinds[kind]?.$1 ?? '👏',
      name: name,
      drift: (rnd.nextDouble() - 0.5) * 0.5, // в долях ширины
      tilt: (rnd.nextDouble() - 0.5) * 0.6,
    );
    ctrl.forward().whenComplete(() {
      if (mounted) setState(() => f.done = true);
    });
    setState(() {
      _flying.add(f);
      // Больше семи одновременно — уже не «вспышка», а мусор на экране.
      if (_flying.length > 7) _flying.removeAt(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) => Stack(
          children: [
            for (final f in _flying)
              AnimatedBuilder(
                animation: f.controller,
                builder: (_, __) {
                  final t = f.controller.value;
                  // Старт у нижней трети, подъём на 60% высоты, плавное
                  // появление и растворение.
                  final opacity = t < 0.15
                      ? t / 0.15
                      : t > 0.65
                          ? (1 - t) / 0.35
                          : 1.0;
                  return Positioned(
                    left: box.maxWidth * (0.5 + f.drift * t) - 28,
                    bottom: box.maxHeight * (0.25 + 0.6 * t),
                    child: Opacity(
                      opacity: opacity.clamp(0.0, 1.0),
                      child: Transform.rotate(
                        angle: f.tilt * t,
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(f.emoji, style: const TextStyle(fontSize: 44)),
                          if (f.name.isNotEmpty)
                            Text(
                              f.name,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                                shadows: [Shadow(blurRadius: 4), Shadow(blurRadius: 4)],
                              ),
                            ),
                        ]),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _FlyingCheer {
  _FlyingCheer({
    required this.controller,
    required this.emoji,
    required this.name,
    required this.drift,
    required this.tilt,
  });

  final AnimationController controller;
  final String emoji;
  final String name;
  final double drift;
  final double tilt;
  bool done = false;
}
