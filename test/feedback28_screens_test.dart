import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/shot.dart';
import 'package:shooting_app/models/target_color_scheme.dart';
import 'package:shooting_app/models/target_face.dart';
import 'package:shooting_app/screens/news_screen.dart';
import 'package:shooting_app/widgets/series_shot_tiles.dart';

Shot _shot(int no, double x, double y, double score) => Shot(
      id: 's$no',
      shotNumber: no,
      seriesNo: 1,
      xMm: x,
      yMm: y,
      score: score,
      time: DateTime(2026, 12, 20, 18),
    );

void main() {
  test('№1: текст новости для чата Nexus — заголовок и ссылка', () {
    expect(buildNewsShareText(' Заголовок ', ' https://example.org/n '),
        'Заголовок\nhttps://example.org/n');
    expect(buildNewsShareText('Только заголовок', ''), 'Только заголовок');
  });

  testWidgets('№2: мишень серии видима (нулевой размер CustomPaint — исправлен) и статистика ниже',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SeriesTargetSummary(
            face: TargetFace.rifle10m,
            colors: TargetColorScheme.classic,
            shots: [_shot(1, 0, 0, 10.4), _shot(2, 1.2, -0.8, 9.8), _shot(3, -0.4, 0.9, 10.1)],
          ),
        ),
      ),
    ));
    final paint = find.descendant(
      of: find.byType(SeriesTargetSummary),
      matching: find.byType(CustomPaint),
    );
    expect(paint, findsWidgets);
    final size = tester.getSize(paint.first);
    expect(size.width, greaterThan(100), reason: 'мишень не должна схлопываться в ноль');
    expect(size.height, 220);
    // Статистика под мишенью.
    expect(find.textContaining('СТП:'), findsOneWidget);
    expect(find.textContaining('Кучность (средний радиус):'), findsOneWidget);
    expect(find.textContaining('Десяток:'), findsOneWidget);
    expect(find.textContaining('среднее'), findsOneWidget);
  });

  testWidgets('№7: направление выстрела в одиночном выстреле — стрелка Icons.north и часы',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SingleShotInfo(
            shot: _shot(1, 0, 3, 10.5), // строго вверх → 12 часов
            face: TargetFace.rifle10m,
            colors: TargetColorScheme.classic,
          ),
        ),
      ),
    ));
    // Та же стрелка, что в строке серии (Icons.north), а не emoji-стрелка.
    expect(find.byIcon(Icons.north), findsWidgets);
    expect(find.textContaining('12 ч'), findsWidgets);
    expect(find.textContaining('°'), findsNothing);
  });
}
