import 'dart:async';

import 'package:flutter/material.dart';

import '../../../i18n/i18n.dart';
import '../logic/ble_link.dart';
import '../logic/local_link.dart';

/// Источник найденных устройств. Отдельный интерфейс, чтобы экран можно было
/// проверить без Bluetooth: настоящая реализация — [BleScannerSource].
abstract class PairingDeviceSource {
  Stream<BlePeer> get peers;
  bool get isScanning;
  Future<bool> start();
  Future<LocalLink?> connect(BlePeer peer);
  Future<void> dispose();
}

/// Настоящий поиск мостов рядом (Bluetooth LE).
class BleScannerSource implements PairingDeviceSource {
  final BleScanner _scanner = BleScanner();

  @override
  Stream<BlePeer> get peers => _scanner.peers;

  @override
  bool get isScanning => _scanner.isScanning;

  @override
  Future<bool> start() => _scanner.start();

  @override
  Future<LocalLink?> connect(BlePeer peer) => _scanner.connect(peer);

  @override
  Future<void> dispose() => _scanner.dispose();
}

/// Сопряжение с мостом тира по Bluetooth.
///
/// Роль выбирается ДО поиска (в лобби — «Bluetooth в моём тире», у участника —
/// «Связь» → «Подключиться к мосту»), поэтому здесь только сторона участника:
/// список найденных устройств с именем и сигналом, статус попытки, карточка
/// подключённого устройства с «Отключить».
///
/// Возвращает [LocalLink] подключённого канала (или `null`, если человек ушёл
/// без подключения). Мост своего финала помечен — устройства разных финалов
/// рядом не путаются.
class FinalsPairingScreen extends StatefulWidget {
  const FinalsPairingScreen({
    super.key,
    required this.finalKey,
    this.source,
    this.scanFor = const Duration(seconds: 20),
  });

  /// Ключ финала: по нему видно, какое устройство — мост именно этого финала.
  final String finalKey;

  /// Подмена поиска (тесты, предпросмотр).
  final PairingDeviceSource? source;

  /// Сколько искать, прежде чем показать подсказку.
  final Duration scanFor;

  @override
  State<FinalsPairingScreen> createState() => _FinalsPairingScreenState();
}

class _FinalsPairingScreenState extends State<FinalsPairingScreen> {
  late final PairingDeviceSource _src = widget.source ?? BleScannerSource();
  final _peers = <String, BlePeer>{};
  StreamSubscription<BlePeer>? _sub;
  Timer? _hintTimer;
  bool _scanning = false;
  bool _unavailable = false;
  bool _waited = false;
  String? _connectingId;
  LocalLink? _link;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    setState(() {
      _scanning = true;
      _error = null;
      _waited = false;
    });
    _sub = _src.peers.listen((p) {
      if (!mounted) return;
      setState(() => _peers[p.id] = p);
    });
    final ok = await _src.start();
    if (!mounted) return;
    setState(() {
      _scanning = ok;
      _unavailable = !ok;
    });
    if (ok) {
      _hintTimer?.cancel();
      _hintTimer = Timer(widget.scanFor, () {
        if (mounted) setState(() => _waited = true);
      });
    }
  }

  Future<void> _connecting(BlePeer peer) async {
    setState(() {
      _connectingId = peer.id;
      _error = null;
    });
    final link = await _src.connect(peer);
    if (!mounted) return;
    setState(() {
      _connectingId = null;
      if (link == null) {
        _error = tr('Не удалось подключиться. Устройство могло уйти из зоны.');
      } else {
        _link = link;
        _scanning = false;
      }
    });
  }

  Future<void> _disconnect() async {
    _link?.close();
    setState(() {
      _link = null;
      _error = null;
      _peers.clear();
    });
    await _sub?.cancel();
    _sub = null;
    await _src.dispose();
    await _start();
  }

  List<BlePeer> get _sorted {
    final list = _peers.values.where((p) => p.name.isNotEmpty).toList();
    list.sort((a, b) {
      final own = (b.isFor(widget.finalKey) ? 1 : 0) - (a.isFor(widget.finalKey) ? 1 : 0);
      if (own != 0) return own;
      return b.rssi.compareTo(a.rssi);
    });
    return list;
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _sub?.cancel();
    _src.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final link = _link;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Связь по Bluetooth'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            link == null
                ? tr('Ищем устройства рядом. Выберите мост своего финала — он помечен.')
                : tr('Подключено. Финал пойдёт напрямую, интернет не нужен.'),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          if (link != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.bluetooth_connected),
                title: Text(tr('Мост подключён')),
                subtitle: Text(tr('Сигнал {r} дБм', {'r': _connectedRssi()}),
                    style: theme.textTheme.bodySmall),
                trailing: TextButton(
                  onPressed: _disconnect,
                  child: Text(tr('Отключить')),
                ),
              ),
            )
          else ...[
            if (_unavailable)
              Card(
                color: cs.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    tr('Bluetooth недоступен или нет разрешения. Разрешите Bluetooth в системе и обновите список.'),
                    style: theme.textTheme.bodyMedium?.copyWith(color: cs.onErrorContainer),
                  ),
                ),
              ),
            for (final p in _sorted) _peerTile(p),
            if (_scanning)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(children: [
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Expanded(child: Text(tr('Поиск…'))),
                ]),
              ),
            if (_waited && _sorted.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  tr('Ничего не нашли. На устройстве ведущего включите «Bluetooth в моём тире», '
                      'держите телефоны в 10 метрах и нажмите «Искать снова».'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(_error!, style: theme.textTheme.bodyMedium?.copyWith(color: cs.error)),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _scanning ? null : _start,
              icon: const Icon(Icons.refresh),
              label: Text(tr('Искать снова')),
            ),
          ],
          if (link != null) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(link),
              child: Text(tr('Продолжить')),
            ),
          ],
        ],
      ),
    );
  }

  String _connectedRssi() {
    final c = _connectingId;
    if (c != null) return '—';
    final own = _sorted.where((p) => p.isFor(widget.finalKey)).toList();
    return own.isEmpty ? '—' : '${own.first.rssi}';
  }

  Widget _peerTile(BlePeer p) {
    final theme = Theme.of(context);
    final own = p.isFor(widget.finalKey);
    final busy = _connectingId == p.id;
    final bars = bleSignalBars(p.rssi);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(own ? Icons.bluetooth_searching : Icons.devices_other_outlined, color: own ? theme.colorScheme.primary : null),
        title: Text(own ? tr('Мост вашего финала') : (p.name.isEmpty ? tr('Устройство без имени') : p.name)),
        subtitle: Row(children: [
          for (var i = 0; i < 4; i++)
            Icon(
              i < bars ? Icons.signal_cellular_alt : Icons.signal_cellular_off,
              size: 14,
              color: own ? theme.colorScheme.primary : theme.colorScheme.outline,
            ),
          const SizedBox(width: 8),
          Text(tr('{r} дБм', {'r': p.rssi}), style: theme.textTheme.bodySmall),
          if (!own) ...[
            const SizedBox(width: 8),
            Expanded(child: Text(tr('другой финал'), style: theme.textTheme.bodySmall)),
          ],
        ]),
        trailing: busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(own ? Icons.chevron_right : Icons.link_off, color: theme.colorScheme.outline),
        onTap: own && _connectingId == null ? () => _connecting(p) : null,
      ),
    );
  }
}

/// Открыть экран сопряжения и получить подключённый канал.
Future<LocalLink?> openFinalsPairing(BuildContext context, String finalKey) {
  return Navigator.of(context).push<LocalLink>(
    MaterialPageRoute(builder: (_) => FinalsPairingScreen(finalKey: finalKey)),
  );
}
