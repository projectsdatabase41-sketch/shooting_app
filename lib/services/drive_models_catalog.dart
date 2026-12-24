import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import 'call_service.dart';
import 'model_name_overrides.dart';
import 'remote_config.dart';

/// Каталог 3D-моделей с Google Drive.
///
/// Владелец 24.11: «Модели должны лететь с гугл диска. Я открыл
/// возможность прочитывать по ссылке эти файлы. Сами файлы не
/// скачиваются на устройство и просто просматриваются методом
/// замещения URL» — поэтому:
///
/// - сам каталог (какой файл лежит в какой папке Drive) собран заранее
///   в ассет `assets/models/catalog.json` (дерево 20 категорий, 329
///   .stp): список моделей читается из ассета, ни воркер, ни Drive API
///   при открытии экрана не вызываются;
/// - ссылка на модель — прямая публичная `drive.usercontent.google.com`
///   (проверено: 200 и CORS `*`), её отдаю готовой — вьюер читает файл
///   по URL и разбирает на устройстве, ничего не сохраняя в файловую
///   систему;
/// - превью на Drive пока нет (`previewId == null`) — вместо картинки
///   карточка-заглушка; когда появятся, достаточно заполнить
///   `previewId` в `catalog.json`, код не меняется.
class DriveModelsCatalog {
  DriveModelsCatalog._();

  /// Записи каталога (в порядке следования в ассете — уже по категориям,
  /// внутри категории по `order`).
  static List<DriveCatalogModel> items = const [];

  /// True — ассет прочитан и распарсен, можно показывать сетку.
  static bool get isLoaded => _loaded;
  static bool _loaded = false;

  /// Код последней ошибки разбора/чтения ассета. Показывается только
  /// в режиме разработчика (`friendlyErrorDevMode`) — см.
  /// `lib/logic/friendly_error.dart`.
  static String? lastErrorCode;

  /// Ассет с каталогом (объявлен в pubspec.yaml рядом с assets/webview/).
  static const _assetPath = 'assets/models/catalog.json';

  /// Формулы ссылок собраны здесь и наружу не выходят: экраны получают
  /// готовый адрес, URL нигде не печатается и не логируется.

  /// Модель (.stp): прямая публичная ссылка на скачивание с Drive.
  /// Проверено владельцем: ответ 200 и CORS `*`, при этом вьюер читает
  /// файл по URL в память — на диск ничего не попадает (владелец 24.11:
  /// «не скачиваются на устройство … методом замещения URL»).
  /// Прямая ссылка на модель, которую открывает вьюер.
  ///
  /// Google Drive браузерный `fetch` не отдаёт (страница получает
  /// «Failed to fetch» — проверено в Chrome, все варианты `uc`/`usercontent`
  /// без исключения), поэтому модели лежат в самом репозитории в
  /// `server/models/<id>.stp.gz`: raw.githubusercontent отдаёт их с CORS и
  /// без скачивания на устройство. Сжатие в 4 раза — STP это текст.
  /// Отзыв d8c68001: «failed to fetch при попытке открыть любую модель».
  /// Адрес модели для вьюера.
  ///
  /// По умолчанию — файлы из репозитория (публично). Как только каталог
  /// загружен в приватный R2, в `config/chat-config.json` ставится
  /// `"models": {"proxy": true}`, и адрес переключается на воркер звонков:
  /// файлы лежат в R2 зашифрованными и ссылку на хранилище не отдают.
  /// Отзыв владельца 26.11: «модели платные, в открытом виде не хранить».
  static String modelUrl(String id) => RemoteConfig.modelsProxyEnabled
      ? '${CallService.url}/models/$id/model.stp'
      : '$_rawBase/$id.stp.gz';

  static const _rawBase =
      'https://raw.githubusercontent.com/projectsdatabase41-sketch/shooting_app/main/server/models';

  /// Превью: публичная ссылка на картинку через хостинг миниатюр Google
  /// (работает только если файл картинка доступен по ссылке).
  static String previewUrl(String previewId) =>
      'https://lh3.googleusercontent.com/d/$previewId=w600';

  /// Читает каталог из ассета. Не бросает исключений: при ошибке
  /// заполняет [lastErrorCode] и оставляет прошлый список нетронутым
  /// (в памяти после успешной загрузки он остаётся навсегда — данные
  /// уже локальные, сети тут нет).
  static Future<bool> load() async {
    // Отзыв 27.11: каталог пробуем взять с воркера (он лежит в R2 рядом с
    // моделями), чтобы новые модели появлялись без пересборки приложения.
    // Нет сети/воркера — работаем на встроенном ассете, как раньше.
    if (RemoteConfig.modelsProxyEnabled) {
      try {
        final res = await http
            .get(Uri.parse('${CallService.url}/models/index'))
            .timeout(const Duration(seconds: 12));
        if (res.statusCode == 200) {
          final data = jsonDecode(utf8.decode(res.bodyBytes));
          if (data is Map && data['items'] is List) {
            final remote = _parseList(data['items'] as List);
            if (remote.isNotEmpty) {
              items = remote;
              _loaded = true;
              lastErrorCode = null;
              return true;
            }
          }
        }
      } catch (_) {
        // ниже — встроенный каталог
      }
    }
    try {
      final raw = await rootBundle.loadString(_assetPath);
      final data = jsonDecode(raw);
      if (data is! Map || data['items'] is! List) {
        lastErrorCode = 'bad catalog payload';
        return false;
      }
      final list = _parseList(data['items'] as List);
      if (list.isEmpty) {
        lastErrorCode = 'catalog is empty';
        return false;
      }
      items = list;
      _loaded = true;
      lastErrorCode = null;
      return true;
    } catch (e) {
      // Битый JSON или ассет не попал в сборку: понятный текст покажет
      // экран каталога, код — только разработчику (friendlyErrorDevMode).
      lastErrorCode = 'asset ${e.runtimeType}';
      return _loaded; // если раньше уже загружались — список остаётся
    }
  }

  static List<DriveCatalogModel> _parseList(List raw) {
    final parsed = <DriveCatalogModel>[];
    for (final m in raw) {
      if (m is! Map) continue;
      final id = '${m['id']}';
      final name = '${m['name']}';
      if (id.isEmpty || id == 'null' || name.isEmpty || name == 'null') {
        continue;
      }
      final rawPreview = m['previewId'];
      parsed.add(DriveCatalogModel(
        id: id,
        name: name,
        fileName: '${m['fileName'] ?? ''}',
        category: '${m['category'] ?? ''}',
        path: '${m['path'] ?? ''}',
        previewId: rawPreview == null || '$rawPreview'.isEmpty
            ? null
            : '$rawPreview',
        previewAsset: (m['previewAsset'] is String && '${m['previewAsset']}'.isNotEmpty)
            ? '${m['previewAsset']}'
            : null,
        order: m['order'] is num ? (m['order'] as num).toInt() : 0,
        sharedPreview: m['sharedPreview'] == true,
      ));
    }
    return parsed;
  }
}

/// Одна запись каталога Drive: элемент из `assets/models/catalog.json`.
class DriveCatalogModel {
  /// Идентификатор файла .stp на Google Drive (из него строится ссылка
  /// модели через [DriveModelsCatalog.modelUrl]).
  final String id;

  /// Отображаемое название (имя файла без расширения).
  final String name;

  /// Имя для показа пользователю: его переименование (отзыв 34), если
  /// задано, иначе исходное [name] из каталога.
  String get displayName => ModelNameOverrides.get(id) ?? name;

  /// Имя файла в Drive-папке, например `G1.stp` (для поиска).
  final String fileName;

  /// Название категории (= имя подпапки Drive).
  final String category;

  /// Путь внутри Drive-дерева, например `Категория/G1.stp`.
  final String path;

  /// Идентификатор картинки-превью на Drive; null — картинки на Drive нет.
  final String? previewId;

  /// Превью, вложенное в ассеты приложения (наш рендер модели): картинки
  /// видны сразу и без сети. Если поля нет — берём превью с Drive по
  /// [previewId], иначе рисуем заглушку.
  final String? previewAsset;

  final int order;

  /// Превью совпадает с другими моделями (общая картинка сборки) — на
  /// карточке показываем пометку, чтобы не путать модели.
  final bool sharedPreview;

  const DriveCatalogModel({
    required this.id,
    required this.name,
    this.fileName = '',
    this.category = '',
    this.path = '',
    this.previewId,
    this.previewAsset,
    this.order = 0,
    this.sharedPreview = false,
  });

  /// Есть ли чем показать картинку: вложенный ассет или ссылка Drive.
  bool get hasPreview =>
      (previewAsset != null && previewAsset!.isNotEmpty) ||
      (previewId != null && previewId!.trim().isNotEmpty);
}
