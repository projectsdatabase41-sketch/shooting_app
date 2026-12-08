import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'local_db_service.dart';

/// Диагностический режим (только для разработчика): пишет действия и
/// ошибки, делает уменьшенные скриншоты. Для обычного пользователя выключен
/// и не виден в настройках.
class DiagnosticMode {
  DiagnosticMode._();
  static const _enabledKey = 'diagnostic_mode';
  static LocalDbService? _db;
  static bool enabled = false;

  /// Ключ границы, с которой снимается экран.
  static final GlobalKey boundaryKey = GlobalKey();

  /// Последние события (действие/ошибка + путь к скриншоту).
  static final List<Map<String, dynamic>> entries = [];

  static void init(LocalDbService db) {
    _db = db;
    final rows =
        db.db.select('SELECT hex FROM color_prefs WHERE key = ?', [_enabledKey]);
    enabled = rows.isNotEmpty && '${rows.first['hex']}' == '1';
    if (enabled) _hookErrors();
  }

  static void setEnabled(bool value) {
    enabled = value;
    _db?.db.execute(
      'INSERT INTO color_prefs (key, hex) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
      [_enabledKey, value ? '1' : '0'],
    );
    if (value) _hookErrors();
  }

  static void _hookErrors() {
    FlutterError.onError = (details) {
      record('FlutterError: ${details.exceptionAsString()}',
          error: details.exceptionAsString());
      FlutterError.presentError(details);
    };
  }

  /// Записывает действие и (если включено) делает скриншот 0.35×.
  static Future<void> record(String action, {String? error}) async {
    if (!enabled) return;
    Uint8List? shot;
    try {
      shot = await _snapshot();
    } catch (_) {}
    entries.add({
      'at': DateTime.now().toUtc().toIso8601String(),
      'action': action,
      if (error != null) 'error': error,
      if (shot != null) 'bytes': shot,
    });
    if (entries.length > 60) entries.removeRange(0, entries.length - 60);
  }

  static Future<Uint8List?> _snapshot({double scale = 0.35}) async {
    final obj = boundaryKey.currentContext?.findRenderObject();
    if (obj is! RenderRepaintBoundary) return null;
    final image = await obj.toImage(pixelRatio: scale);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  }

  /// Снимок экрана для формы отзыва: PNG в памяти, без записи на диск и без
  /// диагностического режима. Возвращает null, если снять не удалось.
  static Future<Uint8List?> capturePng({double scale = 0.35}) async {
    try {
      return await _snapshot(scale: scale);
    } catch (_) {
      return null;
    }
  }

  /// JSON без байтов — для копирования.
  static String exportText() => const JsonEncoder.withIndent('  ').convert({
        'at': DateTime.now().toUtc().toIso8601String(),
        'app': 'nexus',
        'entries': [
          for (final e in entries)
            {
              'at': e['at'],
              'action': e['action'],
              if (e['error'] != null) 'error': e['error'],
              if (e['bytes'] != null) 'screenshot': 'png',
            }
        ],
      });

  /// Все события одним JSON — его можно скопировать и прислать.


  static void clear() => entries.clear();
}

/// Пишет переходы между экранами и делает скриншоты.
class DiagnosticObserver extends NavigatorObserver {
  static final instance = DiagnosticObserver();
  void _log(Route<dynamic>? route, String action) {
    unawaited(DiagnosticMode.record(
        '$action ${route?.settings.name ?? route.runtimeType}'));
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _log(route, 'push');
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _log(route, 'pop');
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _log(newRoute, 'replace');
}
