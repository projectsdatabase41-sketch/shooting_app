import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/target_face.dart';
import 'package:shooting_app/screens/final_run_screen.dart';

/// Отзыв 26 №9: в пристрелке финала свои выстрелы можно передвигать
/// (изменить выстрел касанием рядом с отметкой) и удалять (в панели
/// статистики пристрелки), а касание в стороне — по-прежнему новый выстрел.
void main() {
  testWidgets('перетаскивание пристрелочной отметки не ставит новый выстрел', (tester) async {
    final shots = <Offset>[];
    final moved = <(int, Offset)>[];
    var marks = <Offset>[Offset.zero];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: StatefulBuilder(
            builder: (ctx, setState) => SizedBox(
              width: 400,
              height: 400,
              child: ShotPad(
                face: TargetFace.rifle10m,
                marks: marks,
                enabled: true,
                onHold: (_) {},
                onShot: shots.add,
                editableMarks: true,
                onMoveMark: (i, mm) {
                  moved.add((i, mm));
                  setState(() => marks = [for (var k = 0; k < marks.length; k++) k == i ? mm : marks[k]]);
                },
              ),
            ),
          ),
        ),
      ),
    ));
    final c = tester.getCenter(find.byType(ShotPad));

    // Тянем существующую отметку из центра вправо на 40 px (8 мм при 5 px/мм).
    final g = await tester.startGesture(c);
    await g.moveTo(c + const Offset(40, 0));
    await g.up();
    await tester.pump();

    expect(shots, isEmpty, reason: 'перетаскивание — не новый выстрел');
    expect(moved, isNotEmpty);
    expect(moved.last.$1, 0);
    expect(moved.last.$2.dx, closeTo(8, 0.5));
    expect(moved.last.$2.dy, closeTo(0, 0.5));
    expect(marks.single.dx, closeTo(8, 0.5), reason: 'отметка переехала');

    // Касание в стороне от отметок — обычный новый выстрел.
    await tester.tapAt(c + const Offset(120, 0));
    await tester.pump();
    expect(shots.length, 1);
  });
}
