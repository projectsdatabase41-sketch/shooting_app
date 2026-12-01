import '../module/module_gate.dart';
import '../../services/modules_settings.dart';

/// Участник синхронизации, принадлежащий одному модулю. `start/stop` —
/// соответственно запуск и полная остановка всех побочных эффектов.
abstract class SyncParticipant {
  AppModule get module;
  Future<void> start();
  Future<void> stop();
}

/// Запускает синхронизацию только включённых модулей и умеет реагировать на
/// переключение флага без перезапуска приложения.
class SyncCoordinator {
  final ModuleGate gate;
  final List<SyncParticipant> participants;
  final Set<AppModule> _running = {};

  SyncCoordinator(this.gate, this.participants);

  Future<void> startAll() async {
    for (final p in participants) {
      if (gate.isEnabled(p.module)) {
        await p.start();
        _running.add(p.module);
      }
    }
  }

  Future<void> stopAll() async {
    for (final p in participants) {
      if (_running.contains(p.module)) await p.stop();
    }
    _running.clear();
  }

  /// Настройки модулей переключились: включаем или глушим только этот модуль.
  Future<void> onModuleChanged(AppModule m) async {
    final on = gate.isEnabled(m);
    for (final p in participants.where((x) => x.module == m)) {
      if (on && !_running.contains(m)) {
        await p.start();
        _running.add(m);
      } else if (!on && _running.contains(m)) {
        await p.stop();
        _running.remove(m);
      }
    }
  }
}
