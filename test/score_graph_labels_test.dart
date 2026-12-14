import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/shot.dart';
import 'package:shooting_app/painters/score_graph_painter.dart';

void main() {
  // Отзыв 16: график «средний выстрел по сериям» подписывает только хвост и
  // умеет тусклее/ярче; проверяем, что новые параметры не ломают старый путь.
  Shot point(int i, double score) => Shot(
        id: 'p$i',
        shotNumber: i + 1,
        seriesNo: 1,
        xMm: 0,
        yMm: 0,
        score: score,
        time: DateTime(2026, 12, 14),
      );

  test('подписи хвоста и затухание — допустимые настройки painter', () {
    final p = ScoreGraphPainter(
      shots: [for (var i = 0; i < 30; i++) point(i, 9.0 + i % 10 / 10)],
      lineColor: const Color(0xFF000000),
      axisColor: const Color(0xFF888888),
      maxY: 10.9,
      labelLast: 8,
      fadeAge: true,
    );
    expect(p.labelLast, 8);
    expect(p.fadeAge, isTrue);
  });

  test('по умолчанию поведение прежнее', () {
    final p = ScoreGraphPainter(
      shots: [point(0, 10.0)],
      lineColor: const Color(0xFF000000),
      axisColor: const Color(0xFF888888),
      maxY: 10.9,
    );
    expect(p.labelLast, isNull);
    expect(p.fadeAge, isFalse);
  });
}
