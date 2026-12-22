import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../features/knowledge/drive/gdrive_service.dart';
import 'local_db_service.dart';
import 'supabase_auth_service.dart';

String _extOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  final ext = name.substring(dot).toLowerCase();
  return RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(ext) ? ext : '';
}

String inboxMimeOfName(String name) {
  final ext = _extOf(name).replaceFirst('.', '');
  return switch (ext) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    'heic' || 'heif' => 'image/heic',
    'pdf' => 'application/pdf',
    'txt' || 'md' || 'log' => 'text/plain',
    'csv' => 'text/csv',
    'json' => 'application/json',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'mp3' => 'audio/mpeg',
    'm4a' => 'audio/mp4',
    'ogg' => 'audio/ogg',
    'wav' => 'audio/wav',
    _ => 'application/octet-stream',
  };
}

/// Отзыв 23 / решения 18.12.2026: единый inbox в личной Supabase.
///
/// Файл сначала грузится в приватный Supabase Storage (bucket `inbox-files`,
/// путь `<owner_id>/<uuid>.<ext>`) и получает строку `inbox_files` — так его
/// видит и может скачать ИИ. Затем `drive_archive_queue` (заполняется
/// триггером `inbox_apply`) перемещает файл: на Google Диск (если подключён)
/// или обратно на устройство (если Диска нет). В базе остаются текст 1:1 и
/// ссылка; бинарник в Supabase Storage — временный буфер.
class InboxService {
  final LocalDbService db;
  const InboxService(this.db);

  SupabaseAuthService get auth => SupabaseAuthService(db);

  Map<String, String> _headers(String token, {String? contentType}) => {
        'apikey': auth.anonKey,
        'Authorization': 'Bearer $token',
        if (contentType != null) 'Content-Type': contentType,
      };

  Future<String> _token() async {
    final t = await auth.ensureFreshToken();
    if (t == null) {
      throw Exception('Нужен вход в свою базу Supabase (Настройки → Данные)');
    }
    return t;
  }

  /// Загрузить локальный файл в Supabase Storage и создать строку `inbox_files`.
  /// Возвращает id файла (для `inbox_items.file_id`).
  Future<String> uploadFileToStorage(String localPath,
      {String? originalName, String? mime}) async {
    if (!auth.hasBase || !auth.isSignedIn) {
      throw Exception('Личная база Supabase не подключена или нет входа');
    }
    final f = File(localPath);
    final bytes = await f.readAsBytes();
    final name = (originalName == null || originalName.isEmpty)
        ? localPath.split(RegExp(r'[\\/]')).last
        : originalName;
    final id = const Uuid().v4();
    final path = '${auth.userId}/$id${_extOf(name)}';
    final type = mime ?? inboxMimeOfName(name);
    final token = await _token();
    final res = await http
        .post(Uri.parse('${auth.url}/storage/v1/object/inbox-files/$path'),
            headers: _headers(token, contentType: type), body: bytes)
        .timeout(const Duration(seconds: 90));
    if (res.statusCode >= 300) {
      throw Exception('Storage ${res.statusCode}: ${res.body}');
    }
    await auth.rest('POST', 'inbox_files', body: {
      'id': id,
      'owner_id': auth.userId,
      'storage_path': path,
      'original_name': name,
      'mime': type,
      'size': bytes.length,
      'sha256': sha256.convert(bytes).toString(),
      'status': 'uploaded',
    });
    return id;
  }

  /// Создать сырую строку «бардака» (текст/расшифровка голоса, опционально файл).
  Future<String> addItem({
    required String rawText,
    String transcript = '',
    String source = 'text',
    String? fileId,
  }) async {
    final id = const Uuid().v4();
    await auth.rest('POST', 'inbox_items', body: {
      'id': id,
      'owner_id': auth.userId,
      'source': source,
      'raw_text': rawText,
      'transcript': transcript,
      if (fileId != null) 'file_id': fileId,
      'status': 'new',
    });
    return id;
  }

  /// Разметка строки (встроенный ИИ или внешний — путь один и тот же):
  /// заполняем ai-поля и ставим `status='classified'`; дальше SQL-триггер.
  Future<void> classify(
    String itemId, {
    required String targetTable,
    required Map<String, dynamic> payload,
    String? title,
    String? folder,
    double? confidence,
    String? note,
    String? model,
  }) async {
    await auth.rest('PATCH', 'inbox_items?id=eq.$itemId', body: {
      'target_table': targetTable,
      'ai_payload': payload,
      if (title != null) 'ai_title': title,
      if (folder != null) 'ai_folder': folder,
      if (confidence != null) 'ai_confidence': confidence,
      if (note != null) 'ai_note': note,
      if (model != null) 'ai_model': model,
      'status': 'classified',
    });
  }

  /// Скачать объект из Storage (буфер для воркера архивации).
  Future<Uint8List> downloadStored(String storagePath) async {
    final token = await _token();
    final res = await http
        .get(Uri.parse('${auth.url}/storage/v1/object/inbox-files/$storagePath'),
            headers: _headers(token))
        .timeout(const Duration(seconds: 90));
    if (res.statusCode >= 300) {
      throw Exception('Storage ${res.statusCode}: ${res.body}');
    }
    return res.bodyBytes;
  }

  /// Удалить объект из Storage (после успешного перемещения на Диск/устройство).
  Future<void> deleteStored(String storagePath) async {
    final token = await _token();
    try {
      await http
          .delete(
              Uri.parse(
                  '${auth.url}/storage/v1/object/inbox-files/$storagePath'),
              headers: _headers(token))
          .timeout(const Duration(seconds: 30));
    } catch (_) {}
  }
}

/// Воркер перемещения файлов из очереди `drive_archive_queue`.
///
/// Детерминированный алгоритм (не ИИ): pending/failed → на Google Диск
/// (через GDriveService, папка `Nexus/<пространство>/<данные>` и имя из
/// очереди) или обратно на устройство (если Диск не подключён). После успеха
/// объект Storage удаляется; в базе остаются текст и ссылка. Ошибка — ретрай
/// с backoff (attempts, next_retry_at, last_error).
class InboxArchiveWorker {
  final LocalDbService db;
  InboxArchiveWorker(this.db);

  static bool _running = false;
  static Timer? _timer;

  /// Запустить в фоне (из main.dart / после сохранения файла), без ожидания.
  static void kick(LocalDbService db) {
    if (_running) return;
    _running = true;
    InboxArchiveWorker(db).run().catchError((_) => 0).whenComplete(() {
      _running = false;
    });
  }

  /// Запуск + периодический проход по очереди, пока приложение открыто
  /// (файл, разменянный ИИ, уедет на Диск/устройство без перезапуска).
  static void start(LocalDbService db) {
    kick(db);
    // В widget-тестах (FLUTTER_TEST) периодический таймер оставляет
    // незавершённые таймеры → ошибка "!timersPending"; там только разовый
    // проход. В обычном приложении — каждые 3 минуты.
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) return;
    _timer ??= Timer.periodic(const Duration(minutes: 3), (_) => kick(db));
  }

  SupabaseAuthService get auth => SupabaseAuthService(db);

  Future<void> _updateQueue(int id, Map<String, dynamic> body) async {
    await auth.rest('PATCH', 'drive_archive_queue?id=eq.$id', body: body);
  }

  Future<void> _updateFile(String fileId, Map<String, dynamic> body) async {
    await auth.rest('PATCH', 'inbox_files?id=eq.$fileId', body: body);
  }

  /// Однократный проход по очереди. Возвращает число обработанных файлов.
  Future<int> run({int limit = 10}) async {
    if (!auth.hasBase || !auth.isSignedIn) return 0;
    final token = await auth.ensureFreshToken();
    if (token == null) return 0;
    final svc = InboxService(db);

    // Отметка «Диск подключён у владельца» — по ней триггер выбирает
    // destination для новых файлов (drive ↔ device).
    final driveOk = !kIsWeb && GDriveService.configured(db);
    try {
      await auth.rest('POST', 'integration_status?on_conflict=owner_id',
          body: {
            'owner_id': auth.userId,
            'drive_connected': driveOk,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          prefer: 'resolution=merge-duplicates,return=minimal');
    } catch (_) {}

    List queue;
    try {
      queue = (await auth.rest('GET',
              'drive_archive_queue?owner_id=eq.${auth.userId}&status=in.(pending,failed)&order=created_at.asc&limit=$limit'))
          as List;
    } catch (_) {
      return 0;
    }
    final now = DateTime.now().toUtc();
    var done = 0;
    for (final raw in queue) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final id = (row['id'] as num?)?.toInt() ?? 0;
      final fileId = '${row['file_id'] ?? ''}';
      if (id == 0 || fileId.isEmpty) continue;
      final retryAt = DateTime.tryParse('${row['next_retry_at'] ?? ''}');
      if (retryAt != null && retryAt.isAfter(now)) continue; // ещё рано

      final attempts = ((row['attempts'] as num?)?.toInt() ?? 0) + 1;
      try {
        final files = await auth.rest(
            'GET', 'inbox_files?id=eq.$fileId&limit=1&select=*') as List;
        if (files.isEmpty) {
          await _updateQueue(id, {'status': 'failed', 'last_error': 'файл не найден в inbox_files', 'attempts': attempts});
          continue;
        }
        final file = Map<String, dynamic>.from(files.first as Map);
        var dest = '${row['destination'] ?? 'drive'}';
        // Диск отключён — файл возвращается на устройство.
        if (dest == 'drive' && !driveOk) {
          dest = 'device';
          await _updateQueue(id, {'destination': 'device'});
        }
        final storagePath = '${file['storage_path'] ?? ''}';
        if (storagePath.isEmpty) throw Exception('нет storage_path у файла');
        final bytes = await svc.downloadStored(storagePath);
        final name = '${row['file_name'] ?? file['ai_title'] ?? file['original_name'] ?? 'файл'}';
        final mime = '${file['mime'] ?? 'application/octet-stream'}';
        final iso = DateTime.now().toUtc().toIso8601String();

        if (dest == 'drive') {
          if (!driveOk) throw Exception('Google Диск не подключён');
          final drive = GDriveService(db);

          // Заметка inbox_items, связанная с файлом (если есть): её разметка ИИ
          // и исходный текст идут в текстовый документ рядом с файлом (отзыв 31).
          Map<String, dynamic>? note;
          try {
            final items = await auth.rest(
                'GET', 'inbox_items?file_id=eq.$fileId&limit=1&select=*') as List;
            if (items.isNotEmpty) {
              note = Map<String, dynamic>.from(items.first as Map);
            }
          } catch (_) {
            note = null; // заметки нет — архивируем файл без документа
          }

          String sanitize(String s) =>
              s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
          final base = '${row['folder_path'] ?? 'Nexus/Разное'}';
          final title = sanitize('${note?['ai_title'] ?? ''}');
          DateTime day = DateTime.now();
          final occurred = note?['occurred_at'] ?? note?['created_at'];
          final parsed = occurred == null ? null : DateTime.tryParse('$occurred');
          if (parsed != null) day = parsed;
          final date =
              '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
          final folderPath = title.isEmpty ? '$base/$date' : '$base/$title/$date';
          final folder = await drive.ensurePath(folderPath);

          // Текстовый документ: заголовок, разметка ИИ и исходное сообщение 1:1.
          // Ошибка записи документа не глотается — уходит в общий catch/retry.
          final rawText = '${note?['raw_text'] ?? ''}';
          final payload = note?['ai_payload'];
          final aiNote = '${note?['ai_note'] ?? ''}'.trim();
          final buf = StringBuffer();
          if (title.isNotEmpty) {
            buf.writeln(title);
            buf.writeln();
          }
          if (payload is String) {
            if (payload.isNotEmpty) {
              buf.writeln(payload);
              buf.writeln();
            }
          } else if (payload != null) {
            buf.writeln(const JsonEncoder.withIndent('  ').convert(payload));
            buf.writeln();
          }
          if (aiNote.isNotEmpty) {
            buf.writeln('Примечание ИИ: $aiNote');
            buf.writeln();
          }
          buf.write('Исходное сообщение пользователя:\n');
          buf.write(rawText);
          await drive.put(folder, 'Извлечённые данные.txt', 'text/plain',
              utf8.encode(buf.toString()));

          final item = await drive.put(folder, sanitize(name), mime, bytes);
          await _updateQueue(id, {
            'status': 'archived',
            'attempts': attempts,
            'drive_file_id': item.id,
            'drive_url': item.url,
            'archived_at': iso,
            'last_error': '',
          });
          await _updateFile(fileId, {
            'status': 'archived',
            'drive_file_id': item.id,
            'drive_url': item.url,
            'archived_at': iso,
            'updated_at': iso,
          });
        } else {
          // Вернуть файл на устройство (Диск не подключён).
          if (kIsWeb) throw Exception('возврат файла на устройство недоступен в веб-версии');
          final docs = await getApplicationDocumentsDirectory();
          final dir = Directory('${docs.path}/Nexus/Inbox');
          await dir.create(recursive: true);
          final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
          final out = File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}_$safe');
          await out.writeAsBytes(bytes, flush: true);
          final want = '${file['sha256'] ?? ''}';
          if (want.isNotEmpty && sha256.convert(bytes).toString() != want) {
            throw Exception('контрольная сумма файла не совпала');
          }
          await _updateQueue(id, {
            'status': 'on_device',
            'attempts': attempts,
            'archived_at': iso,
            'last_error': '',
          });
          await _updateFile(fileId, {
            'status': 'on_device',
            'archived_at': iso,
            'updated_at': iso,
          });
        }
        // Файл перемещён — буфер Storage больше не нужен.
        await svc.deleteStored(storagePath);
        done++;
      } catch (e) {
        final backoff = Duration(minutes: min(60, 1 << min(attempts, 6)));
        try {
          await _updateQueue(id, {
            'status': 'failed',
            'attempts': attempts,
            'next_retry_at': DateTime.now().toUtc().add(backoff).toIso8601String(),
            'last_error': e.toString().substring(0, min(500, e.toString().length)),
          });
          if (destOf(row) == 'device') {
            await _updateFile(fileId, {
              'status': 'archive_pending',
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            });
          }
        } catch (_) {}
      }
    }
    return done;
  }

  static String destOf(Map<String, dynamic> row) => '${row['destination'] ?? 'drive'}';
}

/// Локальная карта «запись health_inbox ↔ строка inbox_items» (color_prefs).
/// Нужна для отзыва 22 (п.13): свайп-обновление инбокса — не отправлять
/// повторно уже ушедшее/распределённое, а удаления в приложении помечать и
/// удалять в Supabase только при обновлении.
class InboxLocalMap {
  static const _pending = 'inbox_pending_deletes';

  static String? inboxIdFor(LocalDbService db, String localId) {
    final r = db.db.select(
        'SELECT hex FROM color_prefs WHERE key = ?', ['inbox_item_$localId']);
    return r.isEmpty ? null : '${r.first['hex']}';
  }

  static void put(LocalDbService db, String localId, String inboxId) =>
      db.db.execute(
          'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
          ['inbox_item_$localId', inboxId]);

  static String? localIdFor(LocalDbService db, String inboxId) {
    final r = db.db.select(
        "SELECT key FROM color_prefs WHERE key LIKE 'inbox_item_%' AND hex = ?",
        [inboxId]);
    if (r.isEmpty) return null;
    return '${r.first['key']}'.substring('inbox_item_'.length);
  }

  static List<String> pendingDeletes(LocalDbService db) {
    final r = db.db.select(
        'SELECT hex FROM color_prefs WHERE key = ?', [_pending]);
    final v = r.isEmpty ? '' : '${r.first['hex']}';
    return v.split(',').where((e) => e.isNotEmpty).toSet().toList();
  }

  static void _writePending(LocalDbService db, List<String> ids) =>
      db.db.execute(
          'INSERT INTO color_prefs (key, hex) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET hex = excluded.hex',
          [_pending, ids.join(',')]);

  /// Пометить строку inbox_items на удаление: локально запись уже удалена,
  /// в Supabase строка исчезнет при следующем свайпе-обновлении.
  static void markDeleted(LocalDbService db, String localId) {
    final inboxId = inboxIdFor(db, localId);
    if (inboxId == null) return;
    final ids = pendingDeletes(db);
    if (!ids.contains(inboxId)) ids.add(inboxId);
    _writePending(db, ids);
    db.db.execute(
        'DELETE FROM color_prefs WHERE key = ?', ['inbox_item_$localId']);
  }

  /// Выполнить отложенные удаления в Supabase (что не удалось — остаётся в
  /// очереди до следующего обновления).
  static Future<void> flushDeletes(
      LocalDbService db, SupabaseAuthService auth) async {
    final ids = pendingDeletes(db);
    if (ids.isEmpty) return;
    final left = <String>[];
    for (final id in ids) {
      try {
        await auth.rest('DELETE', 'inbox_items?id=eq.$id');
      } catch (_) {
        left.add(id);
      }
    }
    _writePending(db, left);
  }
}
