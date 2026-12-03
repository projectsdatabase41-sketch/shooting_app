
part of '../chat_thread_screen.dart';

class _RecordHold extends StatefulWidget {
  final Widget icon;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback onStart;
  final VoidCallback onLock;
  final VoidCallback onEnd;
  const _RecordHold(
      {required this.icon,
      required this.color,
      required this.onTap,
      required this.onStart,
      required this.onLock,
      required this.onEnd});

  @override
  State<_RecordHold> createState() => _RecordHoldState();
}

class _RecordHoldState extends State<_RecordHold>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 700));
  bool _down = false, _started = false, _locked = false;
  bool _disposed = false;
  double _downY = 0;
  DateTime _downAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (_disposed) return;
      if (s == AnimationStatus.completed && _down && !_started) {
        _started = true;
        HapticFeedback.mediumImpact();
        widget.onStart();
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _down = false;
    _c.dispose();
    super.dispose();
  }

  void _up() {
    // Отзыв 02.12: экран могли закрыть прямо во время удержания — после
    // dispose нельзя дёргать reverse()/колбэки.
    if (_disposed || !_down) return;
    _down = false;
    if (_started) {
      if (!_locked) widget.onEnd();
    } else if (DateTime.now().difference(_downAt) <
        const Duration(milliseconds: 300)) {
      widget.onTap();
    }
    _started = false;
    _locked = false;
    _c.reverse();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 50,
        height: 50,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            _down = true;
            _started = false;
            _locked = false;
            _downY = e.position.dy;
            _downAt = DateTime.now();
            _c.forward();
          },
          onPointerMove: (e) {
            if (_started && !_locked && _downY - e.position.dy > 70) {
              _locked = true;
              HapticFeedback.heavyImpact();
              widget.onLock();
            }
          },
          onPointerUp: (_) => _up(),
          onPointerCancel: (_) => _up(),
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, __) {
              final scale = 1 + _c.value; // до 2x
              return OverflowBox(
                maxWidth: 110,
                maxHeight: 110,
                child: Transform.scale(
                  scale: scale,
                  child: Stack(alignment: Alignment.center, children: [
                    GlassCircleButton(
                        size: 50, color: widget.color, icon: widget.icon),
                    if (_c.value > 0 && !_started)
                      SizedBox(
                          width: 50,
                          height: 50,
                          child: CircularProgressIndicator(
                              value: _c.value,
                              strokeWidth: 2.5,
                              color: Colors.white)),
                  ]),
                ),
              );
            },
          ),
        ),
      );
}
