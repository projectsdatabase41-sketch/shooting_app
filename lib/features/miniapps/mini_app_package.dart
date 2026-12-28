import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

import 'mini_app_manifest.dart';

/// Права мини-приложения из ячейки `permissions` (jsonb) строки `miniapps`.
///
/// * `tables` — таблицы/VIEW, которые можно читать через `Nexus.select`;
/// * `write`  — таблицы, в которые можно писать (`Nexus.insert`/`Nexus.update`),
///   они же доступны на чтение;
/// * `rpc`    — функции, доступные через `Nexus.rpc`.
/// * `hosts`  — домены, к которым можно обращаться через `Nexus.fetch`
///   (и открывать их через `Nexus.openUrl`); `*.example.com` — поддомены;
/// * `files`  — разрешённые источники файлов: `image` (галерея),
///   `camera` (съёмка), `document` (выбор документа);
/// * `sensors` — `accel`, `gyro` (только они и только пока приложение открыто);
/// * `mic`    — запись с микрофона (`startRecording/stopRecording`) и
///   распознавание речи (`transcribe`);
/// * `storage` — загрузка файлов в личный Supabase Storage (временный бакет
///   `miniapp-tmp`, чистится при закрытии мини-приложения).
///
/// Пусто = мини-приложение работает только со своей ячейкой `data` той же
/// строки (чтение/запись через `Nexus.loadState`/`saveState`).
class MiniAppPermissions {
  final List<String> tables;
  final List<String> write;
  final List<String> rpc;
  final List<String> hosts;
  final List<String> files;
  final List<String> sensors;
  final bool mic;
  final bool storage;
  final List<String> partners;

  const MiniAppPermissions({
    this.tables = const [],
    this.write = const [],
    this.rpc = const [],
    this.hosts = const [],
    this.files = const [],
    this.sensors = const [],
    this.mic = false,
    this.storage = false,
    this.partners = const [],
  });

  bool canRead(String table) => tables.contains(table) || write.contains(table);
  bool canWrite(String table) => write.contains(table);
  bool canRpc(String name) => rpc.contains(name);
  bool hasFile(String kind) => files.contains(kind);
  bool hasSensor(String sensor) => sensors.contains(sensor);
  bool canPartner(String id) => partners.contains(id);

  /// Домен разрешён через `Nexus.fetch`: точное совпадение или
  /// `*.example.com` для поддоменов (сам `example.com` тогда не разрешён).
  bool allowsHost(String host) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty) return false;
    for (final raw in hosts) {
      final p = raw.trim().toLowerCase();
      if (p.isEmpty) continue;
      if (p == h) return true;
      if (p.startsWith('*.') && p.length > 2) {
        final suffix = p.substring(1); // ".example.com"
        if (h.length > suffix.length && h.endsWith(suffix)) return true;
      }
    }
    return false;
  }

  factory MiniAppPermissions.fromJson(dynamic raw) {
    dynamic j = raw;
    if (j is String && j.trim().isNotEmpty) {
      try {
        j = jsonDecode(j);
      } catch (_) {
        j = null;
      }
    }
    if (j is! Map) return const MiniAppPermissions();
    List<String> strs(dynamic v) => [
          if (v is List)
            for (final e in v)
              if ('$e'.trim().isNotEmpty) '$e'.trim()
        ];
    return MiniAppPermissions(
      tables: strs(j['tables']),
      write: strs(j['write']),
      rpc: strs(j['rpc']),
      hosts: strs(j['hosts']),
      files: strs(j['files']),
      sensors: strs(j['sensors']),
      mic: j['mic'] == true || '${j['mic']}' == 'true',
      storage: j['storage'] == true || '${j['storage']}' == 'true',
      partners: strs(j['partners']),
    );
  }

  Map<String, dynamic> toJson() => {
        'tables': tables,
        'write': write,
        'rpc': rpc,
        'hosts': hosts,
        'files': files,
        'sensors': sensors,
        'mic': mic,
        'storage': storage,
        'partners': partners,
      };

  String encode() => jsonEncode(toJson());
}

/// Одно мини-приложение: строка `miniapps` (или её локальная установленная
/// копия). Одна строка = один самодостаточный HTML-документ (`code`) и его
/// собственные данные (`data` — jsonb, отдельная ячейка той же строки).
class MiniAppPackage {
  final String id;
  final String title;
  final String icon;
  final String description;

  /// Версия, указанная автором строки (для человека; изменение кода
  /// определяется по [codeHash]).
  final int version;

  /// Полный HTML-документ (CSS и JS внутри).
  final String code;

  /// md5 от [code] — то же, что генерируемая колонка `code_hash` в Postgres.
  final String codeHash;
  final MiniAppPermissions permissions;

  /// Structured contract of a data-owning miniapp.  Empty for legacy
  /// one-cell apps (they only use `data` and existing permitted tables).
  final MiniAppManifest manifest;

  /// Собственные данные мини-приложения (jsonb-ячейка `data`).
  final Map<String, dynamic> data;

  /// Счётчик записей данных для оптимистичной блокировки.
  final int rev;
  final String updatedAt;

  /// Локальное изменение ещё не доехало до базы.
  final bool pendingSync;

  const MiniAppPackage({
    required this.id,
    required this.title,
    required this.icon,
    required this.version,
    required this.code,
    required this.codeHash,
    required this.permissions,
    this.description = '',
    this.manifest = MiniAppManifest.empty,
    required this.data,
    required this.rev,
    required this.updatedAt,
    this.pendingSync = false,
  });

  static String hashOf(String code) =>
      crypto.md5.convert(utf8.encode(code)).toString();

  factory MiniAppPackage.fromRow(Map<String, dynamic> j) {
    final code = '${j['code'] ?? ''}';
    dynamic rawData = j['data'];
    if (rawData is String && rawData.trim().isNotEmpty) {
      try {
        rawData = jsonDecode(rawData);
      } catch (_) {
        rawData = null;
      }
    }
    final data = <String, dynamic>{
      if (rawData is Map)
        for (final e in rawData.entries) '${e.key}': e.value
    };
    final title = '${j['title'] ?? ''}'.trim();
    int intOf(dynamic v, [int fallback = 1]) {
      if (v is int) return v;
      return int.tryParse('$v') ?? fallback;
    }

    return MiniAppPackage(
      id: '${j['id'] ?? ''}',
      title: title.isEmpty ? 'Мини-приложение' : title,
      icon: '${j['icon'] ?? ''}',
      description: '${j['description'] ?? ''}'.trim(),
      version: intOf(j['version']),
      code: code,
      codeHash: code.isEmpty ? '' : hashOf(code),
      permissions: MiniAppPermissions.fromJson(j['permissions']),
      manifest: MiniAppManifest.fromJson(j['manifest']),
      data: data,
      rev: intOf(j['rev']),
      updatedAt: '${j['updated_at'] ?? ''}',
      pendingSync: j['pending'] == 1 || j['pending'] == true,
    );
  }

  MiniAppPackage copyWith({
    Map<String, dynamic>? data,
    int? rev,
    bool? pendingSync,
  }) =>
      MiniAppPackage(
        id: id,
        title: title,
        icon: icon,
        description: description,
        version: version,
        code: code,
        codeHash: codeHash,
        permissions: permissions,
        manifest: manifest,
        data: data ?? this.data,
        rev: rev ?? this.rev,
        updatedAt: updatedAt,
        pendingSync: pendingSync ?? this.pendingSync,
      );
}

/// Короткая строка каталога: всё, что нужно списку в настройках, без
/// тяжёлой колонки `code`. `codeHash` — md5 кода из базы (`code_hash`).
class MiniAppSummary {
  final String id;
  final String title;
  final String icon;
  final int version;
  final String codeHash;
  final MiniAppPermissions permissions;
  final String updatedAt;

  const MiniAppSummary({
    required this.id,
    required this.title,
    required this.icon,
    required this.version,
    required this.codeHash,
    this.permissions = const MiniAppPermissions(),
    required this.updatedAt,
  });

  factory MiniAppSummary.fromRow(Map<String, dynamic> j) {
    final title = '${j['title'] ?? ''}'.trim();
    int intOf(dynamic v, [int fallback = 1]) =>
        v is int ? v : (int.tryParse('$v') ?? fallback);
    return MiniAppSummary(
      id: '${j['id'] ?? ''}',
      title: title.isEmpty ? 'Мини-приложение' : title,
      icon: '${j['icon'] ?? ''}',
      version: intOf(j['version']),
      codeHash: '${j['code_hash'] ?? ''}',
      permissions: MiniAppPermissions.fromJson(j['permissions']),
      updatedAt: '${j['updated_at'] ?? ''}',
    );
  }
}

/// Нужно ли предложить обновление установленной копии: изменился код ИЛИ
/// права (`permissions`). Без второй проверки добавленные в строку права
/// (mic, sensors, hosts, files, storage) не доехали бы до устройства, пока
/// не поменялся HTML, — и мост отказывал бы «Нет разрешения».
bool miniAppNeedsUpdate(MiniAppPackage local, MiniAppSummary remote) =>
    local.codeHash != remote.codeHash ||
    local.permissions.encode() != remote.permissions.encode();
