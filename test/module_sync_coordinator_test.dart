import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/core/module/module_gate.dart';
import 'package:shooting_app/core/sync/sync_coordinator.dart';
import 'package:shooting_app/services/modules_settings.dart';

class _FakeParticipant implements SyncParticipant {
  @override
  final AppModule module = AppModule.notes;
  int starts = 0;
  int stops = 0;
  @override
  Future<void> start() async => starts++;
  @override
  Future<void> stop() async => stops++;
}

class _ToggleGate implements ModuleGate {
  bool on;
  _ToggleGate(this.on);
  @override
  bool isEnabled(AppModule module) => on;
}

void main() {
  test('SyncCoordinator не запускает выключенный модуль', () async {
    final p = _FakeParticipant();
    final c = SyncCoordinator(_ToggleGate(false), [p]);
    await c.startAll();
    expect(p.starts, 0);
    await c.stopAll();
    expect(p.stops, 0);
  });

  test('SyncCoordinator запускает включённый модуль', () async {
    final p = _FakeParticipant();
    final c = SyncCoordinator(_ToggleGate(true), [p]);
    await c.startAll();
    expect(p.starts, 1);
    await c.stopAll();
    expect(p.stops, 1);
  });

  test('onModuleChanged запускает и останавливает по флагу', () async {
    final gate = _ToggleGate(false);
    final p = _FakeParticipant();
    final c = SyncCoordinator(gate, [p]);
    gate.on = true;
    await c.onModuleChanged(AppModule.notes);
    expect(p.starts, 1);
    gate.on = false;
    await c.onModuleChanged(AppModule.notes);
    expect(p.stops, 1);
  });
}
