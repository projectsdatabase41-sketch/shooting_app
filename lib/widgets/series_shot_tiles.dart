import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../i18n/i18n.dart';
import '../logic/scoring.dart';
import '../logic/shot_analytics.dart';
import '../models/shot.dart';
import '../models/target_face.dart';
import '../painters/target_painter.dart';
import '../models/target_color_scheme.dart';

/// Строка выстрела в списке серии: номер в кружке, результат в таблетке той же высоты, справа
/// координаты и значок заметок (если они есть). Без размытия подложки — строк в серии много.
class SeriesShotRow extends StatelessWidget {
  final Shot shot;
  final int notes;
  final VoidCallback onTap;
  const SeriesShotRow({super.key, required this.shot, required this.notes, required this.onTap});

  static const double _h = 31.0; // 80% от кнопки «назад» (48)

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = cs.surface.withValues(alpha: 0.6);
    final side = BorderSide(color: cs.onSurface.withValues(alpha: 0.08));
    final small = Theme.of(context).textTheme.bodySmall;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Row(children: [
          Material(
            color: bg,
            shape: CircleBorder(side: side),
            child: SizedBox(width: _h, height: _h, child: Center(child: Text('${shot.shotNumber}', style: const TextStyle(fontWeight: FontWeight.w700)))),
          ),
          const SizedBox(width: 8),
          Material(
            color: bg,
            shape: StadiumBorder(side: side),
            child: SizedBox(
              height: _h,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Center(child: Text(shot.score.toStringAsFixed(1), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
              ),
            ),
          ),
          const SizedBox(width: 6),
          // Стрелка отклонения рядом со значением, координаты остаются.
          if (shot.xMm == 0 && shot.yMm == 0)
            const Text('*', style: TextStyle(fontWeight: FontWeight.w700))
          else
            Transform.rotate(
              angle: math.atan2(shot.xMm, -shot.yMm),
              child: Icon(Icons.north, size: 16, color: cs.primary),
            ),
          const Spacer(),
          Text('x-y  ${shot.xMm.toStringAsFixed(1)} - ${shot.yMm.toStringAsFixed(1)}', style: small),
          if (notes > 0) ...[
            const SizedBox(width: 10),
            Icon(Icons.sticky_note_2_outlined, size: 18, color: cs.primary),
            const SizedBox(width: 2),
            Text('$notes', style: small?.copyWith(color: cs.primary)),
          ],
        ]),
      ),
    );
  }
}

/// «Заметок: N» рядом со значком — для списка серий.
class SeriesNotesBadge extends StatelessWidget {
  final int count;
  const SeriesNotesBadge({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.sticky_note_2_outlined, size: 18, color: cs.primary),
      const SizedBox(width: 4),
      Text(tr('заметок: {n}', {'n': count}), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.primary)),
      const SizedBox(width: 8),
    ]);
  }
}

/// Направление от центра: градусы (0 — вверх, по часовой) и сторона света.
(int, String) shotDirection(Shot s) {
  if (s.xMm == 0 && s.yMm == 0) return (0, '•');
  var deg = math.atan2(s.xMm, s.yMm) * 180 / math.pi;
  if (deg < 0) deg += 360;
  const arrows = ['↑', '↗', '→', '↘', '↓', '↙', '←', '↖'];
  return (deg.round() % 360, arrows[((deg + 22.5) ~/ 45) % 8]);
}

/// Мишень выстрела, приближенная к месту попадания, и данные выстрела —
/// карточками (отзыв 36: «текст скучный, сделать расстановку»): очки крупно,
/// пары «подпись — значение», единые отступы 16 и скругление 16, фон
/// surfaceContainer как в других экранах. Логика и данные не менялись.
class SingleShotInfo extends StatelessWidget {
  final Shot shot;
  final TargetFace face;
  final TargetColorScheme colors;
  const SingleShotInfo({super.key, required this.shot, required this.face, required this.colors});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dist = math.sqrt(shot.xMm * shot.xMm + shot.yMm * shot.yMm);
    // Отзыв 28 №7: направление — как в строке серии (повёрнутая стрелка
    // Icons.north) и по часам («N ч»), без emoji-стрелки и градусов.
    final hour = clockDirection(shot);
    final arrowAngle = math.atan2(shot.xMm, -shot.yMm);
    // Чем ближе выстрел к центру, тем сильнее приближение: мишень в окошке не остаётся мелкой.
    final visible = math.max(dist * 1.8, face.faceRadiusMm * 0.15);
    final zoom = (face.faceRadiusMm / visible).clamp(1.0, 8.0).toDouble();

    Widget big(String value, {Color? color}) => Text(
          value,
          style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, color: color),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _card(context,
        clip: true,
        child: AspectRatio(
          aspectRatio: 1,
          child: Stack(children: [
            Positioned.fill(
              child: LayoutBuilder(builder: (context, c) {
                // Отзыв 28.11: мишень центрируем, а не пробоину — зум подобран
                // так, чтобы пробоина оставалась в кадре даже при отрыве.
                const pan = Offset.zero;
                return ClipRect(
                  child: CustomPaint(
                    painter: TargetPainter(
                      face: face,
                      colors: colors,
                      visibleShots: [shot],
                      selectedShot: shot,
                      currentSeriesNo: shot.seriesNo,
                      zoom: zoom,
                      pan: pan,
                    ),
                  ),
                );
              }),
            ),
            // Значение, координаты и направление — прямо на мишени (отзыв 30.11),
            // чтобы не искать их в тексте под ней.
            Positioned(
              left: 8,
              top: 8,
              right: 8,
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    shot.score.toStringAsFixed(1),
                    style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Transform.rotate(
                      angle: arrowAngle,
                      child: Icon(Icons.north, size: 16, color: cs.primary),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      tr('x {x} · y {y} · {h} ч', {
                        'x': shot.xMm.toStringAsFixed(1),
                        'y': shot.yMm.toStringAsFixed(1),
                        'h': '$hour',
                      }),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ]),
                ),
              ]),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 16),
      // Карточка «Результат»: очки крупно, ниже пары «подпись — значение».
      _card(context,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _cardTitle(context, Icons.track_changes_rounded, tr('Результат')),
            const SizedBox(height: 8),
            big(shot.score.toStringAsFixed(1), color: cs.primary),
            _pair(context, tr('Выстрел'), Text('№ ${shot.shotNumber}',
                style: const TextStyle(fontWeight: FontWeight.w600))),
            _pair(context, tr('Серия'), Text('${shot.seriesNo}',
                style: const TextStyle(fontWeight: FontWeight.w600))),
            _pair(
              context,
              tr('Время'),
              Text(DateFormat('HH:mm').format(shot.time.toLocal()),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            _pair(
              context,
              tr('X / Y'),
              Text(
                tr('x {x} · y {y} мм', {
                  'x': shot.xMm.toStringAsFixed(1),
                  'y': shot.yMm.toStringAsFixed(1),
                }),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      // Карточка «Отклонение»: расстояние от центра крупно, направление стрелкой.
      _card(context,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _cardTitle(context, Icons.radar_rounded, tr('Отклонение')),
            const SizedBox(height: 8),
            big(tr('{d} мм', {'d': dist.toStringAsFixed(1)})),
            _pair(
              context,
              tr('Направление'),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Transform.rotate(
                  angle: arrowAngle,
                  child: Icon(Icons.north, size: 18, color: cs.primary),
                ),
                const SizedBox(width: 6),
                Text(tr('{h} ч', {'h': '$hour'}),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ]),
            ),
          ]),
        ),
      ),
    ]);
  }

  /// Карточка экрана выстрела: surfaceContainer, скругление 16 (отзыв 36).
  Widget _card(BuildContext context, {required Widget child, bool clip = false}) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainer,
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: child,
    );
  }

  /// Заголовок карточки: иконка + titleMedium bold (отзыв 36).
  Widget _cardTitle(BuildContext context, IconData icon, String title) {
    final theme = Theme.of(context);
    return Row(children: [
      Icon(icon, size: 20, color: theme.colorScheme.primary),
      const SizedBox(width: 8),
      Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
    ]);
  }

  /// Пара «подпись — значение» вместо сплошного абзаца (отзыв 36).
  Widget _pair(BuildContext context, String label, Widget value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [
        Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(width: 12),
        Expanded(child: Align(alignment: Alignment.centerRight, child: value)),
      ]),
    );
  }
}

/// Карточка заметок к одному выстрелу (отзыв 36): фон surfaceContainer,
/// скругление 16, заголовок titleMedium bold с иконкой; каждая запись —
/// подпись (дата/автор) над текстом, без сплошного абзаца.
class ShotNotesCard extends StatelessWidget {
  /// Пары «подпись — текст»: подпись — дата и/или автор, текст — содержание.
  final List<({String caption, String text})> notes;
  final String emptyText;

  const ShotNotesCard({super.key, required this.notes, required this.emptyText});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      color: cs.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.sticky_note_2_outlined, size: 20, color: cs.primary),
            const SizedBox(width: 8),
            Text(tr('Заметки'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 12),
          if (notes.isEmpty)
            Text(emptyText, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant))
          else
            for (var i = 0; i < notes.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              Text(notes[i].caption, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 2),
              Text(notes[i].text, style: theme.textTheme.bodyMedium),
            ],
        ]),
      ),
    );
  }
}

/// Мишень одной серии с нумерованными пробоинами и сводная статистика под
/// ней (отзыв 28 №2: «тут должна быть мишень с пробоинами по этой серии, а
/// ниже статистика по ней»). Используется и в истории спортсмена, и в
/// просмотре тренировки тренером.
class SeriesTargetSummary extends StatelessWidget {
  final TargetFace face;
  final TargetColorScheme colors;
  final List<Shot> shots;
  /// Сквозные номера зачётных выстрелов всей тренировки по id (отзыв 29.12):
  /// пробоины серии подписываются глобальными номерами (11–20 для серии 2),
  /// а не 1–10 внутри серии; последний выстрел — не «10».
  final Map<String, int>? countingOrdinals;
  const SeriesTargetSummary(
      {super.key,
      required this.face,
      required this.colors,
      required this.shots,
      this.countingOrdinals});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sum = shots.fold<double>(0, (a, s) => a + s.score);
    final avg = shots.isEmpty ? 0.0 : sum / shots.length;
    final centers = shots.where((s) => s.score >= 10.3).length;
    var far = 1.0;
    for (final s in shots) {
      far = math.max(far, math.sqrt(s.xMm * s.xMm + s.yMm * s.yMm));
    }
    // Зум: дальний край пробоины плюс зазор, чтобы крайние не обрезались.
    const edgeGapMm = 5.0;
    final reach = far + face.caliberRadiusMm + edgeGapMm;
    final zoom = (face.faceRadiusMm / (reach * 1.2)).clamp(1.0, 8.0).toDouble();
    final analytics = ShotAnalytics(shots, face);
    final spreadMm = analytics.extremeSpreadMm;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 220,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          // SizedBox.expand обязателен: у CustomPaint без child размер
          // Size.zero, и в рыхлой ширине Column мишень схлопывалась в ноль.
          child: CustomPaint(
            child: const SizedBox.expand(),
            painter: TargetPainter(
              face: face,
              colors: colors,
              visibleShots: [for (final s in shots) s.copyWith(seriesNo: 1)],
              selectedShot: null,
              currentSeriesNo: 1,
              // Отзыв 29.12 п. 8, 11: крестики центра мишени и СТП кучи,
              // кольцо последнего выстрела.
              showCenterCross: true,
              showStpCross: true,
              highlightLastShot: false, // отзыв 29.12: кольцо вокруг последнего выстрела убрать
              countingOrdinals: countingOrdinals,
              zoom: zoom,
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        '${sum.toStringAsFixed(1)} -$centers*  ·  ${tr('среднее')} ${avg.toStringAsFixed(2)}',
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w800,
          color: theme.colorScheme.primary,
        ),
      ),
      Text(
        tr('Выстрелов: {n} · лучший {b} · худший {w}', {
          'n': shots.length,
          'b': shots.map((s) => s.score).reduce(math.max).toStringAsFixed(1),
          'w': shots.map((s) => s.score).reduce(math.min).toStringAsFixed(1),
        }),
        style: theme.textTheme.bodySmall,
      ),
      const SizedBox(height: 2),
      Text(
        tr('СТП: x {x} · y {y} мм · смещение {d} мм', {
          'x': analytics.meanPoint.dx.toStringAsFixed(1),
          'y': analytics.meanPoint.dy.toStringAsFixed(1),
          'd': analytics.meanOffsetMm.toStringAsFixed(1),
        }),
        style: theme.textTheme.bodySmall,
      ),
      Text(
        spreadMm == null
            ? tr('Кучность (средний радиус): {r} мм', {
                'r': analytics.groupMeanRadiusMm.toStringAsFixed(1),
              })
            : tr('Кучность (средний радиус): {r} мм · поперечник {e} мм', {
                'r': analytics.groupMeanRadiusMm.toStringAsFixed(1),
                'e': spreadMm.toStringAsFixed(1),
              }),
        style: theme.textTheme.bodySmall,
      ),
      Text(
        tr('Десяток: {t} из {n}', {'t': analytics.tensCount, 'n': shots.length}),
        style: theme.textTheme.bodySmall,
      ),
    ]);
  }
}
