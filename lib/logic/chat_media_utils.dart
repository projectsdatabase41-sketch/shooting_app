import '../services/app_lock.dart';
import '../widgets/glass_route.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import '../i18n/i18n.dart';

/// Результат выбора вложения — байты плюс исходное имя файла.
class ChatAttachmentPick {
  final Uint8List bytes;
  final String name;
  const ChatAttachmentPick(this.bytes, this.name);
}

/// Результат выбора БОЛЬШОГО файла — только путь на диске, БЕЗ чтения
/// байт в память (`file_picker` с `withData: false`): файл на несколько
/// гигабайт `Uint8List` не выдержит. Дальше идёт через `ChatDriveService`
/// (см. `ChatSyncService.sendLargeAttachment`), а не через Storage/base64.
class ChatLargeFilePick {
  final String path;
  final String name;
  final int size;

  /// Только в вебе: файла на диске нет, он целиком в памяти браузера.
  final Uint8List? bytes;
  const ChatLargeFilePick(this.path, this.name, this.size, {this.bytes});
}

/// Подготовка фото для отправки в чат — в отличие от аватара
/// (`AvatarUtils`, квадратный кроп под миниатюру), здесь только
/// уменьшение длинной стороны и сжатие: пропорции кадра сохраняются,
/// как в любом обычном чате с фото.
class ChatMediaUtils {
  static const int maxSide = 1600;
  static const int jpegQuality = 80;

  /// Совпадает с лимитом бакета chat-media в Storage (см.
  /// sql/chat-schema.sql) — проверка на клиенте до отправки, а не после
  /// отказа сервера. Личный чат хранит вложение как base64 в локальной
  /// sqlite и целиком гоняет его в теле JSON-запроса — гораздо большие
  /// файлы (сотни МБ) там не просто "долго", а реально рискуют уронить
  /// приложение по памяти, поэтому лимит consciously не поднят выше.
  static const int maxAttachmentBytes = 50 * 1024 * 1024;

  /// Потолок для файла через Google Drive: 1,5 ГБ. Больше — только напрямую
  /// между устройствами (P2P), когда эта возможность подключена.
  static const int maxDriveBytes = 1536 * 1024 * 1024;

  /// В вебе файл держится в памяти вкладки — предел меньше.
  static const int maxWebDriveBytes = 400 * 1024 * 1024;

  /// `null`, если файл не распознан как изображение — тогда стоит
  /// отправить как есть, типом `file`, а не `image`.
  /// Фото в HD: длинная сторона до [maxSideHd], качество выше (файл заметно тяжелее).
  static const int maxSideHd = 3200;
  static const int jpegQualityHd = 92;

  static Uint8List? compressImage(Uint8List bytes, {bool hd = false}) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final maxSide = hd ? maxSideHd : ChatMediaUtils.maxSide;
    final longSide = decoded.width > decoded.height ? decoded.width : decoded.height;
    final resized = longSide <= maxSide
        ? decoded
        : (decoded.width >= decoded.height
            ? img.copyResize(decoded, width: maxSide)
            : img.copyResize(decoded, height: maxSide));
    return img.encodeJpg(resized, quality: hd ? jpegQualityHd : jpegQuality);
  }

  /// По расширению имени файла — простая, но достаточная для решения
  /// "показать как фото или как файл" эвристика, без завязки на
  /// платформенный MIME-детектор.
  static bool looksLikeImage(String fileName) {
    final lower = fileName.toLowerCase();
    return ['.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp', '.heic'].any(lower.endsWith);
  }

  static bool looksLikeAudio(String fileName) {
    final lower = fileName.toLowerCase();
    return ['.mp3', '.m4a', '.aac', '.flac', '.wav', '.ogg', '.opus', '.wma'].any(lower.endsWith);
  }

  /// Одна декодированная картинка на сообщение: раньше каждая перестройка
  /// списка делала новый `Image.memory(base64Decode(...))` — новый ключ
  /// кэша, картинка грузилась заново с нулевой высотой, и при прокрутке
  /// фото мерцало и дёргало ленту.
  // ponytail: без LRU — держит байты просмотренных фото, сбрасывается целиком после 300.
  static final Map<String, MemoryImage> _images = {};
  static MemoryImage imageOf(String id, String base64) {
    if (_images.length > 300) _images.clear();
    return _images.putIfAbsent(id, () => MemoryImage(base64Decode(base64)));
  }

  static bool looksLikeVideo(String fileName) {
    final lower = fileName.toLowerCase();
    return ['.mp4', '.mov', '.mkv', '.avi', '.webm', '.m4v'].any(lower.endsWith);
  }

  static String mimeFor(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.heic')) return 'image/heic';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    return 'application/octet-stream';
  }

  /// Имя файла с пробелами/скобками/юникодом (обычное дело — "Screenshot
  /// 2024-01-01 (1).png") ломает путь объекта в Storage: сырой пробел в
  /// URL сервер отклоняет 400-й ошибкой. Читаемое имя всё равно хранится
  /// отдельно (`attachment_name`), в пути нужна только уникальность.
  static String safePathSegment(String name) {
    final sanitized = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return sanitized.isEmpty ? 'file' : sanitized;
  }

  /// Свой выбор вложения (Камера/Галерея/Файл) вместо системного
  /// chooser'а `file_picker` без ограничений — тот на Android показывает
  /// длинный список приложений вперемешку с двумя "Камера" (см. правку
  /// пользователя). Камера и галерея — через `image_picker` (как у
  /// аватара, `AvatarUtils`), файл — через `file_picker`, как раньше.
  /// На Windows `image_picker` не работает (см. `AvatarUtils`) — там
  /// сразу открывается обычный выбор файла, без листа выбора.
  static Future<ChatAttachmentPick?> pickAttachment(BuildContext context) async {
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    if (windows) return _pickFile();

    final choice = await showGlassSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.camera_alt),
            title: Text(tr('Камера')),
            onTap: () => Navigator.pop(ctx, 0),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: Text(tr('Галерея')),
            onTap: () => Navigator.pop(ctx, 1),
          ),
          ListTile(
            leading: const Icon(Icons.insert_drive_file),
            title: Text(tr('Файл')),
            onTap: () => Navigator.pop(ctx, 2),
          ),
        ]),
      ),
    );
    if (choice == null) return null;
    if (choice == 2) return _pickFile();

    final xfile = await AppLock.external(() => ImagePicker().pickImage(source: choice == 0 ? ImageSource.camera : ImageSource.gallery));
    if (xfile == null) return null;
    return ChatAttachmentPick(await xfile.readAsBytes(), xfile.name);
  }

  /// Несколько фото за раз (отзыв 01.12: «могу присылать только одно фото»).
  /// Камера и файл — по одному, галерея — мультивыбор.
  static Future<List<ChatAttachmentPick>> pickAttachments(BuildContext context) async {
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    if (windows) {
      final one = await _pickFile();
      return one == null ? const [] : [one];
    }
    final choice = await showGlassSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.camera_alt),
            title: Text(tr('Камера')),
            onTap: () => Navigator.pop(ctx, 0),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: Text(tr('Галерея')),
            onTap: () => Navigator.pop(ctx, 1),
          ),
          ListTile(
            leading: const Icon(Icons.insert_drive_file),
            title: Text(tr('Файл')),
            onTap: () => Navigator.pop(ctx, 2),
          ),
        ]),
      ),
    );
    if (choice == null) return const [];
    if (choice == 2) {
      final one = await _pickFile();
      return one == null ? const [] : [one];
    }
    if (choice == 0) {
      final xfile = await AppLock.external(
          () => ImagePicker().pickImage(source: ImageSource.camera));
      if (xfile == null) return const [];
      return [ChatAttachmentPick(await xfile.readAsBytes(), xfile.name)];
    }
    final files = await AppLock.external(() => ImagePicker().pickMultiImage());
    final out = <ChatAttachmentPick>[];
    for (final x in files) {
      out.add(ChatAttachmentPick(await x.readAsBytes(), x.name));
    }
    return out;
  }

  static Future<ChatAttachmentPick?> _pickFile() async {
    final result = await AppLock.external(() => FilePicker.platform.pickFiles(withData: true));
    final file = result?.files.first;
    final bytes = file?.bytes;
    if (file == null || bytes == null) return null;
    return ChatAttachmentPick(bytes, file.name);
  }

  /// Выбор большого файла (видео, архив и т.п.) — отдельная точка входа
  /// от обычного `pickAttachment` (нажатие и удержание кнопки скрепки в
  /// личном чате, см. `ChatThreadScreen._attachLarge`), намеренно без
  /// сжатия/предпросмотра: `withData: false` не читает файл в память.
  static Future<ChatLargeFilePick?> pickLargeFile() async {
    if (kIsWeb) {
      // В браузере пути к файлу нет — читаем в память (поэтому у веба свой, меньший предел).
      final r = await FilePicker.platform.pickFiles(withData: true);
      final f = r?.files.first;
      if (f == null || f.bytes == null) return null;
      return ChatLargeFilePick('', f.name, f.size, bytes: f.bytes);
    }
    final result = await AppLock.external(() => FilePicker.platform.pickFiles(withData: false));
    final file = result?.files.first;
    final path = file?.path;
    if (file == null || path == null) return null;
    return ChatLargeFilePick(path, file.name, file.size);
  }

  /// "Сохранить" у вложения (см. ChatPreferences.photoDownloadEnabled) —
  /// системный лист "Поделиться", а не прямая запись в галерею/загрузки:
  /// уже есть в зависимостях, работает на всех платформах без отдельных
  /// разрешений на хранилище, и пользователь сам решает, куда сохранить.
  static Future<void> shareAttachment(Uint8List bytes, String fileName, String? mime) {
    return AppLock.external(() => SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, name: fileName, mimeType: mime)],
    )));
  }

  /// То же самое, но для уже скачанного НА ДИСК большого вложения
  /// (Google Drive, см. `ChatDriveService`) — по пути, а не по байтам в
  /// памяти: гигабайты через `Uint8List` не гоняют.
  static Future<void> shareAttachmentPath(String path, String? mime) {
    return AppLock.external(() => SharePlus.instance.share(ShareParams(files: [XFile(path, mimeType: mime)])));
  }

  /// Читаемый размер — "2.4 МБ" вместо голого числа байт.
  static String formatSize(int? bytes) {
    if (bytes == null) return '';
    if (bytes < 1024) return tr('{bytes} Б', {'bytes': bytes});
    if (bytes < 1024 * 1024) return tr('{p} КБ', {'p': (bytes / 1024).toStringAsFixed(0)});
    return tr('{p} МБ', {'p': (bytes / (1024 * 1024)).toStringAsFixed(1)});
  }
}
