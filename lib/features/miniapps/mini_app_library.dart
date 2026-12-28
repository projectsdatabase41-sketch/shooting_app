import 'dart:convert';

import 'package:http/http.dart' as http;

import 'mini_app_manifest.dart';
import 'mini_app_package.dart';

/// Shared project used by the public messenger/catalog layer.  The key below
/// is Supabase's publishable/anon key: it is designed to be public and can
/// only read what RLS exposes (published library versions).
const String kMiniAppLibraryDefaultUrl =
    'https://yirvomezybprdlntxyas.supabase.co';
const String kMiniAppLibraryDefaultKey =
    'sb_publishable_2nW7G7lKueMQamuFeoC3Cw_iql48Xj3';

/// One published version from `miniapp_library_public`.
class MiniAppLibraryItem {
  final String listingId;
  final String title;
  final String description;
  final String icon;
  final String category;
  final String publisherName;
  final int latestVersion;
  final String versionId;
  final int version;
  final String code;
  final String codeHash;
  final MiniAppPermissions permissions;
  final MiniAppManifest manifest;
  final MiniAppDataDisclosure dataDisclosure;
  final String previewHtml;
  final String publishedAt;

  const MiniAppLibraryItem({
    required this.listingId,
    required this.title,
    this.description = '',
    this.icon = '',
    this.category = 'other',
    this.publisherName = '',
    this.latestVersion = 0,
    required this.versionId,
    required this.version,
    this.code = '',
    this.codeHash = '',
    this.permissions = const MiniAppPermissions(),
    this.manifest = MiniAppManifest.empty,
    this.dataDisclosure = const MiniAppDataDisclosure(),
    this.previewHtml = '',
    this.publishedAt = '',
  });

  factory MiniAppLibraryItem.fromRow(Map<String, dynamic> j) {
    int intOf(dynamic v, [int fallback = 0]) =>
        v is int ? v : (int.tryParse('$v') ?? fallback);
    return MiniAppLibraryItem(
      listingId: '${j['listing_id'] ?? ''}',
      title: '${j['title'] ?? ''}'.trim().isEmpty
          ? 'Мини-приложение'
          : '${j['title']}'.trim(),
      description: '${j['description'] ?? ''}'.trim(),
      icon: '${j['icon'] ?? ''}',
      category: '${j['category'] ?? 'other'}',
      publisherName: '${j['publisher_name'] ?? ''}',
      latestVersion: intOf(j['latest_version']),
      versionId: '${j['version_id'] ?? ''}',
      version: intOf(j['version'], 1),
      code: '${j['code'] ?? ''}',
      codeHash: '${j['code_hash'] ?? ''}',
      permissions: MiniAppPermissions.fromJson(j['permissions']),
      manifest: MiniAppManifest.fromJson(j['manifest']),
      dataDisclosure: MiniAppDataDisclosure.fromJson(j['data_disclosure']),
      previewHtml: '${j['preview_html'] ?? ''}',
      publishedAt: '${j['published_at'] ?? ''}',
    );
  }

  bool get hasCode => code.trim().isNotEmpty;

  /// Converts a downloaded library version into the same package the APK
  /// already knows how to run.  The listing id becomes the local app id, so
  /// personal state and cleanup requests address the same record.
  MiniAppPackage toPackage() => MiniAppPackage(
        id: listingId,
        title: title,
        icon: icon,
        description: description.isEmpty ? manifest.description : description,
        version: version,
        code: code,
        codeHash: codeHash.isEmpty ? MiniAppPackage.hashOf(code) : codeHash,
        permissions: permissions,
        manifest: manifest,
        data: const {},
        rev: 1,
        updatedAt: publishedAt,
      );
}

/// Anonymous read-only client for the public library.  It never writes to
/// the shared project; publishing is done by the author's web AI through
/// `rpc/miniapp_library_submit`, and publishing decisions are server-side.
class MiniAppLibraryClient {
  final String url;
  final String anonKey;
  http.Client Function() clientFactory;

  MiniAppLibraryClient({
    this.url = kMiniAppLibraryDefaultUrl,
    this.anonKey = kMiniAppLibraryDefaultKey,
    http.Client Function()? clientFactory,
  }) : clientFactory = clientFactory ?? http.Client.new;

  Map<String, String> get _headers => {
        'apikey': anonKey,
        'Authorization': 'Bearer $anonKey',
        'Content-Type': 'application/json',
      };

  Future<dynamic> _get(String path) async {
    final client = clientFactory();
    try {
      final res = await client
          .get(Uri.parse('$url/rest/v1/$path'), headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400) {
        throw Exception(
            'Библиотека ответила ${res.statusCode}: ${utf8.decode(res.bodyBytes, allowMalformed: true)}');
      }
      if (res.bodyBytes.isEmpty) return const [];
      return jsonDecode(utf8.decode(res.bodyBytes));
    } finally {
      client.close();
    }
  }

  /// Catalog entries without the heavy HTML; fetch [fetchVersion] before
  /// installing.
  Future<List<MiniAppLibraryItem>> fetchPublished() async {
    final res = await _get(
      'miniapp_library_public?select=listing_id,title,description,icon,category,'
      'publisher_name,latest_version,version_id,version,code_hash,permissions,'
      'manifest,data_disclosure,published_at&order=published_at.desc',
    );
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) MiniAppLibraryItem.fromRow(Map<String, dynamic>.from(r)),
    ];
  }

  Future<MiniAppLibraryItem> fetchVersion(String versionId) async {
    final res = await _get(
      'miniapp_library_public?version_id=eq.${Uri.encodeQueryComponent(versionId)}&select=*&limit=1',
    );
    if (res is! List || res.isEmpty) {
      throw Exception('Опубликованная версия не найдена или снята');
    }
    final item =
        MiniAppLibraryItem.fromRow(Map<String, dynamic>.from(res.first as Map));
    if (!item.hasCode) throw Exception('В опубликованной версии нет кода');
    return item;
  }

  Future<List<Map<String, dynamic>>> fetchReviews(String versionId) async {
    final res = await _get(
      'miniapp_library_reviews?version_id=eq.${Uri.encodeQueryComponent(versionId)}&select=*&order=created_at.desc',
    );
    return [
      for (final r in (res as List? ?? const []))
        if (r is Map) Map<String, dynamic>.from(r),
    ];
  }
}
