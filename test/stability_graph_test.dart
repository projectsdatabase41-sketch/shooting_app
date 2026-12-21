import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/shot.dart';
import 'package:shooting_app/models/target_face.dart';
import 'package:shooting_app/painters/stability_graph_painter.dart';

Shot _shot(int i, double x, double y,
        {int series = 1, bool counts = true, double score = 10.0}) =>
    Shot(
      id: 's$i',
      shotNumber: i,
      seriesNo: series,
      xMm: x,
      yMm: y,
      score: score,
      time: DateTime(2026, 12, 11),
      counts: counts,
    );

void main() {
  final face = TargetFace.byCode('rifle_10m');

  test('отзыв 30 №13: пристрелка участвует, если её передал вызывающий (галочка)', () {
    // Вызывающий сам решает, включать ли пристрелку/лишние (как в «Динамике
    // выстрелов»): stabilitySeries больше не выкидывает counts=false сама.
    final pts = stabilitySeries([
      _shot(1, 0, 0, counts: false),
      _shot(2, 1, 1),
      _shot(3, 2, 1),
      _shot(4, 1, 2),
    ], face);
    expect(pts.length, 4);
  });

  test('ровная группа даёт меньше калибров, чем разлёт при тех же баллах', () {
    // Тесная группа: 10.5 с разных сторон очень близко к центру.
    final tight = stabilitySeries([
      _shot(1, 0.2, 0.2),
      _shot(2, 0.4, 0.1),
      _shot(3, 0.1, 0.3),
      _shot(4, 0.3, 0.2),
    ], face);
    // Разлёт: те же 10.5, но по разные стороны круга.
    final wide = stabilitySeries([
      _shot(1, 2.5, 2.5),
      _shot(2, -2.5, 2.5),
      _shot(3, 2.5, -2.5),
      _shot(4, -2.5, -2.5),
    ], face);
    double avg(List<StabilityPoint> p) =>
        p.map((e) => e.calibers).reduce((a, b) => a + b) / p.length;
    expect(avg(wide), greaterThan(avg(tight)));
  });

  test('расчёт не пересекает границу серии', () {
    // Две серии по два выстрела: окно каждой серии отдельное, точки есть.
    final pts = stabilitySeries([
      _shot(1, 0, 0, series: 1),
      _shot(2, 1, 0, series: 1),
      _shot(3, 50, 50, series: 2),
      _shot(4, 52, 50, series: 2),
    ], face);
    expect(pts.length, 4);
    expect(pts.every((p) => p.calibers.isFinite), isTrue);
  });

  test('меньше двух выстрелов в окне — точки нет, а не ноль', () {
    final pts = stabilitySeries([_shot(1, 0, 0)], face);
    expect(pts, isEmpty);
  });
}
