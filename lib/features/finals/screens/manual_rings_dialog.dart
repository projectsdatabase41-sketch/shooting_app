import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../i18n/i18n.dart';
import '../../../models/target_color_scheme.dart';
import '../../../models/target_face.dart';
import '../../../painters/target_painter.dart';

/// Ручная сложность финала «кольца на мишени» (отзыв 26 №18).
///
/// Открывается по кнопке «Ручная»: на мишени (той же, что будет в финале)
/// два кольца, центрированные с мишенью:
/// * внутреннее, синее — **кольцо кучности**: там основная масса выстрелов ботов;
/// * внешнее, оранжевое — **кольцо отрывов**: докуда может уйти отрыв.
/// Кольцо отрывов всегда больше кольца кучности. Чем больше разница между
/// ними, тем дальше и чаще отрывы (случайно, см. `BotShooter.shotPoint`).
Future<(double, double)?> showManualRingsDialog(
  BuildContext context, {
  required TargetFace face,
  required double groupMm,
  required double flyerMm,
}) {
  return showDialog<(double, double)>(
    context: context,
    builder: (_) => _ManualRingsDialog(face: face, groupMm: groupMm, flyerMm: flyerMm),
  );
}

class _ManualRingsDialog extends StatefulWidget {
  final TargetFace face;
  final double groupMm;
  final double flyerMm;
  const _ManualRingsDialog({required this.face, required this.groupMm, required this.flyerMm});

  @override
  State<_ManualRingsDialog> createState() => _ManualRingsDialogState();
}

class _ManualRingsDialogState extends State<_ManualRingsDialog> {
  late double _group;
  late double _flyer;

  double get _maxR => widget.face.faceRadiusMm * 0.92;

  /// Отзыв 30: минимум кольца кучности — калибр (это кольцо измеряет диаметр
  /// группы пробоин: 5.6 мм — максимум точности мелкашки, 4.5 — пневматики).
  double get _minGroup => math.min(widget.face.caliberMm, _maxR - 1);

  @override
  void initState() {
    super.initState();
    _group = widget.groupMm.clamp(_minGroup, _maxR - 1).toDouble();
    _flyer = widget.flyerMm.clamp(_group + 1, _maxR).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(tr('Ручная сложность: кольца на мишени')),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('Внутри синего кольца — кучные выстрелы ботов. До оранжевого кольца могут уходить отрывы. Направление выстрела случайное.'),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              // Отзыв 30: мишень в диалоге мелкая («далеко очень») — добавили
              // зум двумя пальцами (InteractiveViewer), до 5×.
              AspectRatio(
                aspectRatio: 1,
                child: ClipRect(
                  child: InteractiveViewer(
                    maxScale: 5,
                    child: Stack(children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: TargetPainter(
                            face: widget.face,
                            colors: TargetColorScheme.defaultScheme,
                            visibleShots: const [],
                            selectedShot: null,
                            currentSeriesNo: 1,
                            denseLabels: true,
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _RingsPainter(
                            groupMm: _group,
                            flyerMm: _flyer,
                            faceRadiusMm: widget.face.faceRadiusMm,
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr('Кольцо кучности: {r} мм', {'r': _group.toStringAsFixed(1)}),
                style: theme.textTheme.labelMedium?.copyWith(color: Colors.blueAccent),
              ),
              Slider(
                // Отзыв 30: шаг 0.1 мм (было 0.5) и минимум — калибр.
                value: _group.clamp(_minGroup, _maxR - 1).toDouble(),
                min: _minGroup,
                max: _maxR - 1,
                divisions: math.max(1, ((_maxR - 1 - _minGroup) * 10).round()),
                label: tr('{n} мм', {'n': '${_group.toStringAsFixed(1)}'}),
                onChanged: (v) => setState(() {
                  _group = v;
                  if (_flyer < _group + 1) _flyer = math.min(_maxR, _group + 1);
                }),
              ),
              Text(
                tr('Кольцо отрывов: {r} мм', {'r': _flyer.toStringAsFixed(1)}),
                style: theme.textTheme.labelMedium?.copyWith(color: Colors.deepOrangeAccent),
              ),
              Slider(
                value: _flyer.clamp(_group + 1, _maxR).toDouble(),
                min: math.min(_group + 1, _maxR),
                max: _maxR,
                divisions: math.max(1, ((_maxR - _group - 1) * 10).round()),
                label: tr('{n} мм', {'n': '${_flyer.toStringAsFixed(1)}'}),
                onChanged: (v) => setState(() => _flyer = v),
              ),
              Text(
                tr('Больше кольцо отрывов относительно кольца кучности — дальше и чаще отрывы ботов.'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Отмена')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((_group, _flyer)),
          child: Text(tr('Применить')),
        ),
      ],
    );
  }
}

class _RingsPainter extends CustomPainter {
  final double groupMm;
  final double flyerMm;
  final double faceRadiusMm;
  const _RingsPainter({required this.groupMm, required this.flyerMm, required this.faceRadiusMm});

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) / 2;
    final k = radius / faceRadiusMm;
    final center = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(
      center,
      groupMm * k,
      Paint()..color = Colors.blueAccent.withValues(alpha: 0.14),
    );
    canvas.drawCircle(
      center,
      groupMm * k,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = Colors.blueAccent,
    );
    canvas.drawCircle(
      center,
      flyerMm * k,
      Paint()..color = Colors.deepOrangeAccent.withValues(alpha: 0.08),
    );
    canvas.drawCircle(
      center,
      flyerMm * k,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = Colors.deepOrangeAccent,
    );
  }

  @override
  bool shouldRepaint(covariant _RingsPainter old) =>
      old.groupMm != groupMm || old.flyerMm != flyerMm || old.faceRadiusMm != faceRadiusMm;
}
