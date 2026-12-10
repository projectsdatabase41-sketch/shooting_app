import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/finals/logic/ble_link.dart';
import 'package:shooting_app/features/finals/logic/local_link.dart';
import 'package:shooting_app/features/finals/screens/finals_pairing_screen.dart';

class _FakeLink implements LocalLink {
  bool closed = false;
  @override
  void Function(Uint8List data)? onData;
  @override
  void Function()? onClosed;
  @override
  bool get isOpen => !closed;
  @override
  int get maxPacket => 100;
  @override
  Future<bool> send(Uint8List data) async => !closed;
  @override
  void close() => closed = true;
}

class _FakeSource implements PairingDeviceSource {
  _FakeSource({this.available = true, this.connectWorks = true});

  final bool available;
  final bool connectWorks;
  final _c = StreamController<BlePeer>.broadcast();
  bool disposed = false;
  int connects = 0;
  BlePeer? connected;

  void emit(BlePeer p) => _c.add(p);

  @override
  Stream<BlePeer> get peers => _c.stream;
  @override
  bool get isScanning => available;
  @override
  Future<bool> start() async => available;
  @override
  Future<LocalLink?> connect(BlePeer peer) async {
    connects++;
    connected = peer;
    return connectWorks ? _FakeLink() : null;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

void main() {
  test('палочки сигнала: ближе — больше, ниже −90 — ноль', () {
    expect(bleSignalBars(-50), 4);
    expect(bleSignalBars(-65), 3);
    expect(bleSignalBars(-75), 2);
    expect(bleSignalBars(-85), 1);
    expect(bleSignalBars(-95), 0);
  });

  testWidgets('мост своего финала — первым, чужой показан как «другой финал»',
      (tester) async {
    final src = _FakeSource();
    await tester.pumpWidget(MaterialApp(
        home: FinalsPairingScreen(finalKey: 'final-1', source: src)));
    await tester.pump();
    src.emit(const BlePeer(id: 'a', name: 'NX9999', rssi: -50)); // чужой, сильнее
    src.emit(BlePeer(id: 'b', name: FinalsBle.tagOf('final-1'), rssi: -80));
    await tester.pump();

    expect(find.text('другой финал'), findsOneWidget);
    expect(find.text('Мост вашего финала'), findsOneWidget);
    final own = tester.getTopLeft(find.text('Мост вашего финала')).dy;
    final foreign = tester.getTopLeft(find.text('NX9999')).dy;
    expect(own, lessThan(foreign), reason: 'свой мост должен быть выше');
  });

  testWidgets('подключение показывает карточку и отдаёт канал по «Продолжить»',
      (tester) async {
    final src = _FakeSource();
    LocalLink? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () async {
            result = await Navigator.of(ctx).push<LocalLink>(
              MaterialPageRoute(
                  builder: (_) =>
                      FinalsPairingScreen(finalKey: 'final-1', source: src)),
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 60));

    src.emit(BlePeer(id: 'b', name: FinalsBle.tagOf('final-1'), rssi: -70));
    await tester.pump();
    await tester.tap(find.text('Мост вашего финала'));
    await tester.pump(const Duration(milliseconds: 60));

    expect(src.connects, 1);
    expect(find.text('Мост подключён'), findsOneWidget);
    await tester.tap(find.text('Продолжить'));
    await tester.pump(const Duration(milliseconds: 60));
    expect(result, isNotNull);
    expect(result!.isOpen, true);
  });

  testWidgets('неудачная попытка — понятный текст, а не тишина', (tester) async {
    final src = _FakeSource(connectWorks: false);
    await tester.pumpWidget(MaterialApp(
        home: FinalsPairingScreen(finalKey: 'final-1', source: src)));
    await tester.pump();
    src.emit(BlePeer(id: 'b', name: FinalsBle.tagOf('final-1'), rssi: -70));
    await tester.pump();
    await tester.tap(find.text('Мост вашего финала'));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.textContaining('Не удалось подключиться'), findsOneWidget);
    expect(find.text('Мост подключён'), findsNothing);
  });

  testWidgets('без разрешения Bluetooth экран объясняет причину', (tester) async {
    final src = _FakeSource(available: false);
    await tester.pumpWidget(MaterialApp(
        home: FinalsPairingScreen(finalKey: 'final-1', source: src)));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.textContaining('Bluetooth недоступен'), findsOneWidget);
  });
}
