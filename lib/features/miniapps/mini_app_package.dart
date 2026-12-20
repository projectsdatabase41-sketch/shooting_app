import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

/// Права мини-приложения из ячейки `permissions` (jsonb) строки `miniapps`.
///
/// * `tables` — таблицы/VIEW, которые можно читать через `Nexus.select`;
/// * `write`  — таблицы, в которые можно писать (`Nexus.insert`/`Nexus.update`),
///   они же доступны на чтение;
/// * `rpc`    — функции, доступные через `Nexus.rpc`.
///
/// Пусто = мини-приложение работает только со своей ячейкой `data` той же
/// строки (чтение/запись через `Nexus.loadState`/`saveState`).
class MiniAppPermissions {
  final List<String> tables;
  final List<String> write;
  final List<String> rpc;

  const MiniAppPermissions({
    this.tables = const [],
    this.write = const [],
    this.rpc = const [],
  });

  bool canRead(String table) => tables.contains(table) || write.contains(table);
  bool canWrite(String table) => write.contains(table);
  bool canRpc(String name) => rpc.contains(name);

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
    );
  }

  Map<String, dynamic> toJson() =>
      {'tables': tables, 'write': write, 'rpc': rpc};

  String encode() => jsonEncode(toJson());
}

/// Одно мини-приложение: строка `miniapps` (или её локальная установленная
/// копия). Одна строка = один самодостаточный HTML-документ (`code`) и его
/// собственные данные (`data` — jsonb, отдельная ячейка той же строки).
class MiniAppPackage {
  final String id;
  final String title;
  final String icon;

  /// Версия, указанная автором строки (для человека; изменение кода
  /// определяется по [codeHash]).
  final int version;

  /// Полный HTML-документ (CSS и JS внутри).
  final String code;

  /// md5 от [code] — то же, что генерируемая колонка `code_hash` в Postgres.
  final String codeHash;
  final MiniAppPermissions permissions;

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
      version: intOf(j['version']),
      code: code,
      codeHash: code.isEmpty ? '' : hashOf(code),
      permissions: MiniAppPermissions.fromJson(j['permissions']),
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
        version: version,
        code: code,
        codeHash: codeHash,
        permissions: permissions,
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
  final String updatedAt;

  const MiniAppSummary({
    required this.id,
    required this.title,
    required this.icon,
    required this.version,
    required this.codeHash,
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
      updatedAt: '${j['updated_at'] ?? ''}',
    );
  }
}
