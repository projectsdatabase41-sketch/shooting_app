import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;

import 'local_link.dart';

/// Bluetooth LE для связи устройств одного тира: мост (Android) выступает сервером, остальные — клиентами.
/// Поверх этого байтового канала работают кадрирование и мост (`local_link.dart`, `finals_bridge.dart`).
///
/// ВАЖНО: эта привязка проверена только компиляцией; на настоящих устройствах (Android ↔ Android/iPhone) её
/// предстоит проверить. Сеть (realtime) остаётся основным каналом и запасным вариантом.
class FinalsBle {
  FinalsBle._();

  static final UUID service = UUID.fromString('7f1f0001-6e6f-4e65-7875-732d66696e61');
  static final UUID rxChar = UUID.fromString('7f1f0002-6e6f-4e65-7875-732d66696e61'); // клиент → мост (запись)
  static final UUID txChar = UUID.fromString('7f1f0003-6e6f-4e65-7875-732d66696e61'); // мост → клиент (уведомления)

  /// Размер пакета, на который рассчитано кадрирование (меньше — надёжнее при малом MTU, больше — меньше кадров).
  static const int packet = 100;

  /// Мост на ПК/вебе не поддерживается, клиент в вебе — только в Chromium (здесь не используем).
  static bool get supported {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return false;
    }
  }

  /// Только Android умеет быть мостом (сервером) надёжно.
  static bool get canBridge {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  /// Короткая метка финала в имени устройства (чтобы устройства разных финалов рядом не путались);
  /// секрет канала из неё не восстановить.
  static String tagOf(String finalKey) => 'NX${md5.convert(finalKey.codeUnits).toString().substring(0, 4)}';
}

/// Связь с одним клиентом на стороне моста.
class _ServerLink implements LocalLink {
  _ServerLink(this._pm, this._central, this._tx, this.maxPacket);

  final PeripheralManager _pm;
  final Central _central;
  final GATTCharacteristic _tx;
  bool _open = true;

  @override
  final int maxPacket;
  @override
  void Function(Uint8List data)? onData;
  @override
  void Function()? onClosed;

  @override
  bool get isOpen => _open;

  @override
  Future<bool> send(Uint8List data) async {
    if (!_open) return false;
    try {
      await _pm.notifyCharacteristic(_central, _tx, value: data);
      return true;
    } catch (e) {
      debugPrint('BLE notify: $e');
      return false;
    }
  }

  void _gone() {
    if (!_open) return;
    _open = false;
    onClosed?.call();
  }

  @override
  void close() {
    if (!_open) return;
    _open = false;
    unawaited(_pm.disconnect(_central).catchError((_) {}));
    onClosed?.call();
  }
}

/// Мост (Android): рекламирует службу и принимает клиентов; каждый клиент — отдельная [LocalLink].
class BleBridgeServer {
  BleBridgeServer(this.finalKey);

  final String finalKey;
  final PeripheralManager _pm = PeripheralManager();
  final _links = <String, _ServerLink>{};
  final _conn = StreamController<LocalLink>.broadcast();
  final List<StreamSubscription<dynamic>> _subs = [];
  late final GATTCharacteristic _rx = GATTCharacteristic.mutable(
    uuid: FinalsBle.rxChar,
    properties: [GATTCharacteristicProperty.write, GATTCharacteristicProperty.writeWithoutResponse],
    permissions: [GATTCharacteristicPermission.write],
    descriptors: [],
  );
  late final GATTCharacteristic _tx = GATTCharacteristic.mutable(
    uuid: FinalsBle.txChar,
    properties: [GATTCharacteristicProperty.notify],
    permissions: [GATTCharacteristicPermission.read],
    descriptors: [],
  );

  /// Подключившиеся клиенты.
  Stream<LocalLink> get connections => _conn.stream;

  /// Запускает рекламу службы. `false` — Bluetooth недоступен или нет разрешения.
  Future<bool> start() async {
    if (!FinalsBle.canBridge) return false;
    try {
      if (!await _pm.authorize()) return false;
      await _pm.removeAllServices();
      await _pm.addService(GATTService(uuid: FinalsBle.service, isPrimary: true, includedServices: [], characteristics: [_rx, _tx]));
      _subs.add(_pm.characteristicWriteRequested.listen((e) async {
        final id = e.central.uuid.toString();
        var link = _links[id];
        if (link == null) {
          link = _ServerLink(_pm, e.central, _tx, FinalsBle.packet);
          _links[id] = link;
          _conn.add(link);
        }
        try {
          await _pm.respondWriteRequest(e.request);
        } catch (_) {}
        link.onData?.call(e.request.value);
      }));
      _subs.add(_pm.connectionStateChanged.listen((e) {
        if (e.state == ConnectionState.disconnected) _links.remove(e.central.uuid.toString())?._gone();
      }));
      await _pm.startAdvertising(Advertisement(name: FinalsBle.tagOf(finalKey), serviceUUIDs: [FinalsBle.service]));
      return true;
    } catch (e) {
      debugPrint('BLE bridge start: $e');
      return false;
    }
  }

  Future<void> stop() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    for (final l in _links.values.toList()) {
      l.close();
    }
    _links.clear();
    try {
      await _pm.stopAdvertising();
    } catch (_) {}
    await _conn.close();
  }
}

/// Связь клиента с мостом.
class _ClientLink implements LocalLink {
  _ClientLink(this._cm, this._peripheral, this._rx, this.maxPacket);

  final CentralManager _cm;
  final Peripheral _peripheral;
  final GATTCharacteristic _rx;
  bool _open = true;

  @override
  final int maxPacket;
  @override
  void Function(Uint8List data)? onData;
  @override
  void Function()? onClosed;

  @override
  bool get isOpen => _open;

  @override
  Future<bool> send(Uint8List data) async {
    if (!_open) return false;
    try {
      await _cm.writeCharacteristic(_peripheral, _rx, value: data, type: GATTCharacteristicWriteType.withResponse);
      return true;
    } catch (e) {
      debugPrint('BLE write: $e');
      return false;
    }
  }

  void _gone() {
    if (!_open) return;
    _open = false;
    onClosed?.call();
  }

  @override
  void close() {
    if (!_open) return;
    _open = false;
    unawaited(_cm.disconnect(_peripheral).catchError((_) {}));
    onClosed?.call();
  }
}

/// Найденное рядом устройство-мост: имя из рекламы и уровень сигнала нужны,
/// чтобы человек выбрал своё устройство, а не подключался вслепую.
class BlePeer {
  const BlePeer({required this.id, required this.name, required this.rssi, this.peripheral});

  /// UUID устройства (у разных устройств разный, у одного стабилен).
  final String id;

  /// Имя рекламы — у моста это метка финала (`NX…`), видно на экране.
  final String name;

  /// Уровень сигнала в дБм: ближе к нулю — ближе устройство.
  final int rssi;

  /// `Peripheral` настоящей связи; в тестах и предпросмотре его нет.
  final Object? peripheral;

  /// Мост именно этого финала (совпала метка).
  bool isFor(String finalKey) => name == FinalsBle.tagOf(finalKey);
}

/// Сколько «палочек» сигнала рисовать (0–4) по уровню RSSI.
///
/// Пороги выбраны для расстояния внутри тира (до ~10 м): −60 дБм рядом,
/// −85 дБм на границе, ниже — связи не будет.
int bleSignalBars(int rssi) {
  if (rssi >= -60) return 4;
  if (rssi >= -70) return 3;
  if (rssi >= -80) return 2;
  if (rssi >= -90) return 1;
  return 0;
}

/// Поиск мостов рядом: список найденных устройств с именем и сигналом,
/// затем подключение к выбранному.
///
/// Экрану сопряжения нужен именно список (а не «подключись к первому
/// подходящему»): в тире рядом бывает несколько телефонов и столов.
class BleScanner {
  final _peers = StreamController<BlePeer>.broadcast();
  final List<StreamSubscription<dynamic>> _subs = [];
  final Map<String, Peripheral> _found = {};
  CentralManager? _cm;
  bool _scanning = false;
  LocalLink? _link;

  /// Найденные устройства по мере появления (повторно одно и то же не шлём).
  Stream<BlePeer> get peers => _peers.stream;

  bool get isScanning => _scanning;

  /// Подключённая связь (пока не закрыта).
  LocalLink? get link => _link;

  /// Начать поиск. `false` — Bluetooth недоступен или нет разрешения.
  Future<bool> start() async {
    if (!FinalsBle.supported || _scanning) return false;
    final cm = CentralManager();
    _cm = cm;
    try {
      if (!await cm.authorize()) return false;
      _subs.add(cm.discovered.listen((e) {
        final name = e.advertisement.name;
        final id = e.peripheral.uuid.toString();
        _found[id] = e.peripheral;
        if (!_peers.isClosed) {
          _peers.add(BlePeer(id: id, name: name ?? '', rssi: e.rssi, peripheral: e.peripheral));
        }
      }));
      await cm.startDiscovery(serviceUUIDs: [FinalsBle.service]);
      _scanning = true;
      return true;
    } catch (e) {
      debugPrint('BLE scan start: $e');
      await stop();
      return false;
    }
  }

  Future<void> stop() async {
    _scanning = false;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    try {
      await _cm?.stopDiscovery();
    } catch (_) {}
  }

  /// Подключиться к выбранному устройству; `null` — не удалось.
  Future<LocalLink?> connect(BlePeer peer) async {
    final cm = _cm;
    final peripheral = peer.peripheral;
    if (cm == null || peripheral is! Peripheral) return null;
    try {
      await stop(); // реклама ищем, но дальше нужен только этот канал
      await cm.connect(peripheral);
      try {
        await cm.requestMTU(peripheral, mtu: 247);
      } catch (_) {
        // iOS не позволяет задать MTU — пакеты остаются в пределах согласованного
      }
      final services = await cm.discoverGATT(peripheral);
      final svc = services.firstWhere((s) => s.uuid == FinalsBle.service);
      final rx = svc.characteristics.firstWhere((c) => c.uuid == FinalsBle.rxChar);
      final tx = svc.characteristics.firstWhere((c) => c.uuid == FinalsBle.txChar);
      final link = _ClientLink(cm, peripheral, rx, FinalsBle.packet);
      _subs.add(cm.characteristicNotified.listen((e) {
        if (e.peripheral.uuid == peripheral.uuid && e.characteristic.uuid == FinalsBle.txChar) link.onData?.call(e.value);
      }));
      _subs.add(cm.connectionStateChanged.listen((e) {
        if (e.peripheral.uuid == peripheral.uuid && e.state == ConnectionState.disconnected) link._gone();
      }));
      await cm.setCharacteristicNotifyState(peripheral, tx, state: true);
      _link = link;
      return link;
    } catch (e) {
      debugPrint('BLE client connect: $e');
      return null;
    }
  }

  /// Отключиться и забыть найденное (кнопка «Отключить»).
  Future<void> dispose() async {
    _link?.close();
    _link = null;
    _found.clear();
    await stop();
    _peers.close();
  }
}

/// Клиент: находит мост своего финала по метке в имени и подключается к нему.
class BleBridgeClient {
  BleBridgeClient(this.finalKey);

  final String finalKey;

  /// Ищет мост до [timeout] и подключается; `null` — не нашли или не удалось.
  Future<LocalLink?> connect({Duration timeout = const Duration(seconds: 12)}) async {
    final scanner = BleScanner();
    if (!await scanner.start()) return null;
    final tag = FinalsBle.tagOf(finalKey);
    final found = Completer<BlePeer>();
    final sub = scanner.peers.listen((p) {
      if (!found.isCompleted && p.name == tag) found.complete(p);
    });
    try {
      final peer = await found.future.timeout(timeout);
      return await scanner.connect(peer);
    } on TimeoutException {
      await scanner.stop();
      return null;
    } catch (e) {
      debugPrint('BLE client connect: $e');
      await scanner.stop();
      return null;
    } finally {
      unawaited(sub.cancel());
    }
  }
}
