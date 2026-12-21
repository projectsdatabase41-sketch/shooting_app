import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// Устройство для мини-приложения: датчики, выбор фото/файла, микрофон.
///
/// Всё это вызывается только из `MiniAppBridgeHost` после проверки
/// `permissions` строки `miniapps`. Доступа к файловой системе у HTML нет:
/// файл отдаётся в JS только как data-URL выбранного пользователем файла.
class MiniAppDeviceServices {
  // ---------------------------------------------------------------- датчики
  StreamSubscription<AccelerometerEvent>? _accelSub;
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  Map<String, dynamic>? _accel;
  Map<String, dynamic>? _gyro;

  void startSensors({bool accel = false, bool gyro = false}) {
    if (accel && _accelSub == null) {
      try {
        _accelSub = accelerometerEventStream().listen((e) {
          _accel = {'x': e.x, 'y': e.y, 'z': e.z};
        }, onError: (_) {});
      } catch (_) {}
    }
    if (gyro && _gyroSub == null) {
      try {
        _gyroSub = gyroscopeEventStream().listen((e) {
          _gyro = {'x': e.x, 'y': e.y, 'z': e.z};
        }, onError: (_) {});
      } catch (_) {}
    }
  }

  Map<String, dynamic> motion() => {
        'accel': _accel,
        'gyro': _gyro,
        't': DateTime.now().millisecondsSinceEpoch,
      };

  // ------------------------------------------------------------------ файлы
  static const int maxFileBytes = 5 * 1024 * 1024;

  static String _mimeFromName(String name) {
    final ext = p.extension(name).toLowerCase();
    const map = {
      '.jpg': 'image/jpeg',
      '.jpeg': 'image/jpeg',
      '.png': 'image/png',
      '.webp': 'image/webp',
      '.gif': 'image/gif',
      '.heic': 'image/heic',
      '.pdf': 'application/pdf',
      '.txt': 'text/plain',
      '.csv': 'text/csv',
      '.json': 'application/json',
      '.md': 'text/markdown',
      '.xml': 'application/xml',
      '.zip': 'application/zip',
      '.doc': 'application/msword',
      '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      '.xls': 'application/vnd.ms-excel',
      '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    };
    return map[ext] ?? 'application/octet-stream';
  }

  static String _dataUrl(String mime, Uint8List bytes) =>
      'data:$mime;base64,${base64Encode(bytes)}';

  Future<Map<String, dynamic>> pickImage({
    required bool camera,
    required int maxSize,
    required int quality,
  }) async {
    if (camera) {
      final st = await Permission.camera.request();
      if (!st.isGranted) throw Exception('Нет разрешения на камеру');
    }
    final picker = ImagePicker();
    final XFile? x = await picker.pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: maxSize.toDouble(),
      maxHeight: maxSize.toDouble(),
      imageQuality: quality,
    );
    if (x == null) throw Exception('Выбор отменён');
    final bytes = await x.readAsBytes();
    final mime = (x.mimeType != null && x.mimeType!.isNotEmpty)
        ? x.mimeType!
        : _mimeFromName(x.name);
    return {
      'name': x.name,
      'mime': mime,
      'size': bytes.length,
      'dataUrl': _dataUrl(mime, bytes),
    };
  }

  Future<Map<String, dynamic>> pickFile({List<String>? extensions}) async {
    final exts = <String>[
      for (final e in (extensions ?? const <String>[]))
        if (e.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').isNotEmpty)
          e.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toLowerCase()
    ];
    final res = await FilePicker.platform.pickFiles(
      withData: true,
      allowMultiple: false,
      type: exts.isEmpty ? FileType.any : FileType.custom,
      allowedExtensions: exts.isEmpty ? null : exts,
    );
    if (res == null || res.files.isEmpty) throw Exception('Выбор отменён');
    final f = res.files.single;
    Uint8List? bytes = f.bytes;
    if (bytes == null && f.path != null) {
      bytes = await File(f.path!).readAsBytes();
    }
    if (bytes == null) throw Exception('Не удалось прочитать файл');
    if (bytes.length > maxFileBytes) {
      throw Exception('Файл больше 5 МБ');
    }
    final mime = _mimeFromName(f.name);
    return {
      'name': f.name,
      'mime': mime,
      'size': bytes.length,
      'dataUrl': _dataUrl(mime, bytes),
    };
  }

  // -------------------------------------------------------------- микрофон
  AudioRecorder? _recorder;
  String? _recPath;
  DateTime? _recStarted;
  String _recMime = 'audio/mp4';
  Timer? _recTimer;
  Future<Map<String, dynamic>>? _autoStopFuture;

  Future<Map<String, dynamic>> startRecording({int maxSeconds = 30}) async {
    if (_recorder != null) throw Exception('Запись уже идёт');
    final rec = AudioRecorder();
    // hasPermission у record сам показывает системный запрос RECORD_AUDIO —
    // тот же путь, что у голосовых сообщений приложения (проверено на Android).
    final granted = await rec.hasPermission();
    if (!granted) {
      try {
        await rec.dispose();
      } catch (_) {}
      throw Exception('Нет разрешения на микрофон');
    }
    final aac = await rec.isEncoderSupported(AudioEncoder.aacLc);
    final encoder = aac ? AudioEncoder.aacLc : AudioEncoder.opus;
    final ext = aac ? 'm4a' : 'webm';
    final dir = await getTemporaryDirectory();
    final path = p.join(dir.path,
        'miniapp_rec_${DateTime.now().millisecondsSinceEpoch}.$ext');
    await rec.start(
      RecordConfig(
        encoder: encoder,
        bitRate: 64000,
        sampleRate: 44100,
        numChannels: 1,
      ),
      path: path,
    );
    _recorder = rec;
    _recPath = path;
    _recStarted = DateTime.now();
    _recMime = aac ? 'audio/mp4' : 'audio/webm';
    _autoStopFuture = null;
    _recTimer?.cancel();
    _recTimer = Timer(Duration(seconds: maxSeconds), () {
      // Авто-стоп по лимиту: результат заберёт ближайший stopRecording.
      try {
        final f = _finishRecording();
        _autoStopFuture = f;
        f.catchError((_) => <String, dynamic>{});
      } catch (_) {}
    });
    return {'ok': true, 'maxSeconds': maxSeconds, 'mime': _recMime};
  }

  Future<Map<String, dynamic>> stopRecording() async {
    final auto = _autoStopFuture;
    if (auto != null) {
      _autoStopFuture = null;
      return auto;
    }
    return _finishRecording();
  }

  Future<Map<String, dynamic>> _finishRecording() async {
    _recTimer?.cancel();
    _recTimer = null;
    final rec = _recorder;
    final path = _recPath;
    final started = _recStarted;
    final mime = _recMime;
    _recorder = null;
    _recPath = null;
    _recStarted = null;
    if (rec == null) throw Exception('Запись не идёт');
    String? filePath;
    try {
      filePath = await rec.stop();
    } catch (_) {}
    try {
      await rec.dispose();
    } catch (_) {}
    if (filePath == null) throw Exception('Не удалось остановить запись');
    Uint8List bytes;
    try {
      bytes = await File(filePath).readAsBytes();
    } catch (_) {
      throw Exception('Не удалось прочитать запись');
    }
    try {
      await File(filePath).delete();
    } catch (_) {}
    if (path != null && path != filePath) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
    if (bytes.isEmpty) throw Exception('Пустая запись');
    final seconds =
        started == null ? 0 : DateTime.now().difference(started).inSeconds;
    return {
      'name': 'recording.${mime == 'audio/mp4' ? 'm4a' : 'webm'}',
      'mime': mime,
      'size': bytes.length,
      'seconds': seconds,
      'dataUrl': _dataUrl(mime, bytes),
    };
  }

  stt.SpeechToText? _stt;
  bool _sttReady = false;

  Future<Map<String, dynamic>> transcribe({int seconds = 8}) async {
    final s = _stt ??= stt.SpeechToText();
    if (!_sttReady) {
      _sttReady = await s.initialize(onError: (_) {});
      if (!_sttReady) {
        throw Exception('Распознавание речи недоступно на устройстве');
      }
    }
    final done = Completer<void>();
    var latest = '';
    await s.listen(
      onResult: (r) {
        latest = r.recognizedWords;
        if (r.finalResult && !done.isCompleted) done.complete();
      },
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        listenFor: Duration(seconds: seconds),
        pauseFor: const Duration(seconds: 2),
      ),
    );
    try {
      await done.future.timeout(Duration(seconds: seconds + 3));
    } catch (_) {}
    try {
      await s.stop();
    } catch (_) {}
    return {'text': latest.trim()};
  }

  Future<void> dispose() async {
    try {
      await _accelSub?.cancel();
    } catch (_) {}
    try {
      await _gyroSub?.cancel();
    } catch (_) {}
    _accelSub = null;
    _gyroSub = null;
    _recTimer?.cancel();
    _recTimer = null;
    final rec = _recorder;
    final path = _recPath;
    _recorder = null;
    _recPath = null;
    _autoStopFuture = null;
    if (rec != null) {
      try {
        await rec.stop();
      } catch (_) {}
      try {
        await rec.dispose();
      } catch (_) {}
    }
    if (path != null) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
    try {
      await _stt?.stop();
    } catch (_) {}
  }
}
