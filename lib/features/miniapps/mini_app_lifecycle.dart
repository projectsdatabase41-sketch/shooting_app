import 'dart:convert';

import '../../services/local_db_service.dart';
import 'mini_app_manifest.dart';
import 'mini_app_package.dart';

/// Cloud row of `miniapp_installations` (personal database).
class MiniAppInstallation {
  final String id;
  final String appId;
  final String title;
  final String role;
  final MiniAppManifest manifest;
  final String codeHash;
  final MiniAppPermissions permissions;
  final String status;
  final String providerAppId;
  final String updatedAt;

  const MiniAppInstallation({
    required this.id,
    required this.appId,
    required this.title,
    required this.role,
    required this.manifest,
    required this.codeHash,
    required this.permissions,
    required this.status,
    required this.providerAppId,
    required this.updatedAt,
  });

  bool get deleting => status == 'deleting';

  factory MiniAppInstallation.fromRow(Map<String, dynamic> j) =>
      MiniAppInstallation(
        id: '${j['id'] ?? ''}',
        appId: '${j['app_id'] ?? ''}',
        title: '${j['title'] ?? ''}',
        role: '${j['role'] ?? 'owner'}',
        manifest: MiniAppManifest.fromJson(j['manifest']),
        codeHash: '${j['code_hash'] ?? ''}',
        permissions: MiniAppPermissions.fromJson(j['permissions']),
        status: '${j['status'] ?? 'installed'}',
        providerAppId: '${j['provider_app_id'] ?? ''}',
        updatedAt: '${j['updated_at'] ?? ''}',
      );

  Map<String, dynamic> toRow() => {
        'app_id': appId,
        'title': title,
        'role': role,
        'manifest': manifest.toJson(),
        'code_hash': codeHash,
        'permissions': permissions.toJson(),
        'status': status,
        'provider_app_id': providerAppId,
      };
}

/// Cloud row of `miniapp_cleanup_queue` (physical deletion pending by the
/// owner's web AI).
class MiniAppCleanupRequest {
  final String id;
  final String appId;
  final String title;
  final List<String> tables;
  final List<String> functions;
  final String status;
  final String requestedAt;
  final String processedAt;
  final String error;

  const MiniAppCleanupRequest({
    required this.id,
    required this.appId,
    required this.title,
    this.tables = const [],
    this.functions = const [],
    required this.status,
    required this.requestedAt,
    this.processedAt = '',
    this.error = '',
  });

  factory MiniAppCleanupRequest.fromRow(Map<String, dynamic> j) {
    List<String> strs(dynamic v) => [
          if (v is List)
            for (final e in v)
              if ('$e'.trim().isNotEmpty) '$e'.trim()
        ];
    return MiniAppCleanupRequest(
      id: '${j['id'] ?? ''}',
      appId: '${j['app_id'] ?? ''}',
      title: '${j['title'] ?? ''}',
      tables: strs(j['tables']),
      functions: strs(j['functions']),
      status: '${j['status'] ?? 'pending'}',
      requestedAt: '${j['requested_at'] ?? ''}',
      processedAt: '${j['processed_at'] ?? ''}',
      error: '${j['error'] ?? ''}',
    );
  }
}

/// Local registry (SQLite) of installed miniapp manifests.  Separate from
/// `miniapps_installed` (which holds the HTML and last-known JSON state):
/// installed code can be removed from the device while a cleanup request is
/// still pending, and the registry then keeps the table list for the user.
class MiniAppInstallRegistry {
  final LocalDbService db;
  MiniAppInstallRegistry(this.db);

  static const _t = 'miniapp_installations';
  static const _cleanup = 'miniapp_cleanup_local';

  MiniAppInstallation? byId(String appId) {
    final rows =
        db.db.select('SELECT * FROM $_t WHERE app_id = ? LIMIT 1', [appId]);
    if (rows.isEmpty) return null;
    return _fromRow(rows.first);
  }

  List<MiniAppInstallation> list() => [
        for (final r
            in db.db.select('SELECT * FROM $_t ORDER BY updated_at DESC'))
          _fromRow(r)
      ];

  MiniAppInstallation _fromRow(dynamic r) => MiniAppInstallation(
        id: '${r['app_id']}',
        appId: '${r['app_id']}',
        title: '${r['title'] ?? ''}',
        role: '${r['role'] ?? 'owner'}',
        manifest: MiniAppManifest.fromJson(r['manifest']),
        codeHash: '${r['code_hash'] ?? ''}',
        permissions: MiniAppPermissions.fromJson(r['permissions']),
        status: '${r['status'] ?? 'installed'}',
        providerAppId: '${r['provider_app_id'] ?? ''}',
        updatedAt: '${r['updated_at'] ?? ''}',
      );

  /// Stores/replaces the manifest of an installed miniapp.  A legacy app
  /// without a manifest is not registered (there are no owned tables to
  /// clean up later).
  void upsert(MiniAppPackage pkg) {
    if (pkg.manifest.isEmpty) return;
    db.db.execute(
      'INSERT INTO $_t (app_id, title, role, manifest, code_hash, permissions, '
      'status, provider_app_id, updated_at) '
      "VALUES (?, ?, ?, ?, ?, ?, 'installed', ?, datetime('now')) "
      'ON CONFLICT(app_id) DO UPDATE SET title = excluded.title, role = excluded.role, '
      'manifest = excluded.manifest, code_hash = excluded.code_hash, '
      'permissions = excluded.permissions, provider_app_id = excluded.provider_app_id, '
      'updated_at = datetime(\'now\')',
      [
        pkg.id,
        pkg.title,
        pkg.manifest.role,
        jsonEncode(pkg.manifest.toJson()),
        pkg.codeHash,
        pkg.permissions.encode(),
        pkg.manifest.providerAppId,
      ],
    );
  }

  void setStatus(String appId, String status) {
    db.db.execute(
      'UPDATE $_t SET status = ?, updated_at = datetime(\'now\') WHERE app_id = ?',
      [status, appId],
    );
  }

  void markCleanupQueued(
    String appId, {
    String queueId = '',
    String title = '',
    List<String> tables = const [],
    List<String> functions = const [],
  }) {
    setStatus(appId, 'deleting');
    final id = queueId.isEmpty ? 'local:$appId' : queueId;
    db.db.execute(
      'INSERT INTO $_cleanup (id, app_id, title, tables, functions, status, requested_at) '
      "VALUES (?, ?, ?, ?, ?, 'pending', datetime('now')) "
      'ON CONFLICT(id) DO UPDATE SET status = excluded.status, tables = excluded.tables, '
      'functions = excluded.functions',
      [
        id,
        appId,
        title,
        jsonEncode(tables),
        jsonEncode(functions),
      ],
    );
  }

  void markCleanupDone(String queueId, {String status = 'done'}) {
    db.db.execute(
      'UPDATE $_cleanup SET status = ? WHERE id = ?',
      [status, queueId],
    );
  }

  List<MiniAppCleanupRequest> cleanupList() => [
        for (final r in db.db
            .select('SELECT * FROM $_cleanup ORDER BY requested_at DESC'))
          MiniAppCleanupRequest(
            id: '${r['id']}',
            appId: '${r['app_id']}',
            title: '${r['title'] ?? ''}',
            tables: _strings(r['tables']),
            functions: _strings(r['functions']),
            status: '${r['status'] ?? 'pending'}',
            requestedAt: '${r['requested_at'] ?? ''}',
          )
      ];

  List<MiniAppCleanupRequest> pendingCleanup() =>
      cleanupList().where((c) => c.status == 'pending').toList();

  static List<String> _strings(dynamic raw) {
    dynamic v = raw;
    if (v is String && v.trim().isNotEmpty) {
      try {
        v = jsonDecode(v);
      } catch (_) {
        v = null;
      }
    }
    return [
      if (v is List)
        for (final e in v)
          if ('$e'.trim().isNotEmpty) '$e'.trim()
    ];
  }
}
