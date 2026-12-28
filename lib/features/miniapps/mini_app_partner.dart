import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../services/local_db_service.dart';
import '../../services/supabase_auth_service.dart';

/// A scoped provider capability imported by a buyer app.  It is not a
/// Supabase auth key: the provider's own RPC validates it with
/// `miniapp_partner_check(p_token, scope)` and can only return sanitized data
/// or create an order inside that RPC.
class MiniAppPartnerLink {
  final String providerAppId;
  final String title;
  final String url;
  final String anonKey;
  final String token;
  final List<String> scopes;
  final String label;

  const MiniAppPartnerLink({
    required this.providerAppId,
    required this.title,
    required this.url,
    required this.anonKey,
    required this.token,
    this.scopes = const ['catalog'],
    this.label = '',
  });

  static const prefix = 'nexus-partner:';
  static final RegExp _scopeRe = RegExp(r'^[a-z][a-z0-9_.-]{0,48}$');

  bool get isValid {
    final u = Uri.tryParse(url);
    return providerAppId.trim().length >= 4 &&
        u != null &&
        u.scheme == 'https' &&
        u.host.isNotEmpty &&
        anonKey.length >= 20 &&
        token.length >= 32 &&
        token.length <= 256 &&
        scopes.isNotEmpty &&
        scopes.every(_scopeRe.hasMatch);
  }

  String encodeCode() {
    final j = {
      'v': 1,
      'aud': 'nexus-partner',
      'u': url.replaceAll(RegExp(r'/+$'), ''),
      'ak': anonKey,
      'app': providerAppId,
      'title': title,
      'token': token,
      'scopes': scopes,
      if (label.isNotEmpty) 'label': label,
    };
    return prefix +
        base64Url.encode(utf8.encode(jsonEncode(j))).replaceAll('=', '');
  }

  static MiniAppPartnerLink? decodeCode(String raw) {
    final s = raw.trim();
    if (!s.startsWith(prefix)) return null;
    try {
      var b = s.substring(prefix.length).trim();
      while (b.length % 4 != 0) {
        b += '=';
      }
      final j = jsonDecode(utf8.decode(base64Url.decode(b)));
      if (j is! Map || j['v'] != 1 || j['aud'] != 'nexus-partner') return null;
      final scopesRaw = j['scopes'];
      final scopes = <String>[
        if (scopesRaw is List)
          for (final e in scopesRaw)
            if (e is String) e
      ];
      final link = MiniAppPartnerLink(
        providerAppId: '${j['app'] ?? ''}'.trim(),
        title: '${j['title'] ?? ''}'.trim(),
        url: '${j['u'] ?? ''}'.trim().replaceAll(RegExp(r'/+$'), ''),
        anonKey: '${j['ak'] ?? ''}'.trim(),
        token: '${j['token'] ?? ''}'.trim(),
        scopes: scopes,
        label: '${j['label'] ?? ''}'.trim(),
      );
      return link.isValid ? link : null;
    } catch (_) {
      return null;
    }
  }
}

/// Local store of imported partner links (SQLite `miniapp_partner_links`).
class MiniAppPartnerVault {
  final LocalDbService db;
  MiniAppPartnerVault(this.db);

  static const _t = 'miniapp_partner_links';

  List<MiniAppPartnerLink> list() {
    final rows = db.db.select('SELECT * FROM $_t ORDER BY added_at DESC');
    return [
      for (final r in rows)
        MiniAppPartnerLink(
          providerAppId: '${r['provider_app_id']}',
          title: '${r['title'] ?? ''}',
          url: '${r['url'] ?? ''}',
          anonKey: '${r['anon_key'] ?? ''}',
          token: '${r['token'] ?? ''}',
          scopes: _scopes(r['scopes']),
          label: '${r['label'] ?? ''}',
        ),
    ];
  }

  MiniAppPartnerLink? byId(String providerAppId) {
    final rows = db.db.select(
        'SELECT * FROM $_t WHERE provider_app_id = ? LIMIT 1', [providerAppId]);
    if (rows.isEmpty) return null;
    final r = rows.first;
    return MiniAppPartnerLink(
      providerAppId: '${r['provider_app_id']}',
      title: '${r['title'] ?? ''}',
      url: '${r['url'] ?? ''}',
      anonKey: '${r['anon_key'] ?? ''}',
      token: '${r['token'] ?? ''}',
      scopes: _scopes(r['scopes']),
      label: '${r['label'] ?? ''}',
    );
  }

  /// Import a `nexus-partner:` code.  Returns null for malformed/unsafe codes.
  MiniAppPartnerLink? importCode(String code) {
    final link = MiniAppPartnerLink.decodeCode(code);
    if (link == null) return null;
    save(link);
    return link;
  }

  void save(MiniAppPartnerLink link) {
    if (!link.isValid) throw ArgumentError('Invalid partner link');
    db.db.execute(
      'INSERT INTO $_t (provider_app_id, title, url, anon_key, token, scopes, label, added_at) '
      "VALUES (?, ?, ?, ?, ?, ?, ?, datetime('now')) "
      'ON CONFLICT(provider_app_id) DO UPDATE SET title = excluded.title, '
      'url = excluded.url, anon_key = excluded.anon_key, token = excluded.token, '
      'scopes = excluded.scopes, label = excluded.label, added_at = excluded.added_at',
      [
        link.providerAppId,
        link.title,
        link.url,
        link.anonKey,
        link.token,
        jsonEncode(link.scopes),
        link.label,
      ],
    );
  }

  void remove(String providerAppId) {
    db.db.execute('DELETE FROM $_t WHERE provider_app_id = ?', [providerAppId]);
  }

  static List<String> _scopes(dynamic raw) {
    try {
      final j = jsonDecode('$raw');
      return [
        if (j is List)
          for (final e in j) '$e'
      ];
    } catch (_) {
      return const [];
    }
  }
}

/// Buyer-side RPC caller.  It posts `{p_token, ...params}` to the provider's
/// RPC; the provider's function decides what data to return or what order to
/// create.  No provider table names or SQL ever leave the provider database.
class MiniAppPartnerClient {
  http.Client Function() clientFactory;
  MiniAppPartnerClient({http.Client Function()? clientFactory})
      : clientFactory = clientFactory ?? http.Client.new;

  static final _methodRe = RegExp(r'^[a-z_][a-z0-9_]{0,63}$');

  Future<Map<String, dynamic>> call({
    required MiniAppPartnerLink link,
    required String method,
    Map<String, dynamic> params = const {},
  }) async {
    if (!link.isValid) throw Exception('Некорректная ссылка партнёра');
    if (!_methodRe.hasMatch(method)) {
      throw Exception('Недопустимое имя RPC партнёра');
    }
    final uri = Uri.parse(link.url).replace(path: '/rest/v1/rpc/$method');
    final client = clientFactory();
    try {
      final res = await client
          .post(
            uri,
            headers: {
              'apikey': link.anonKey,
              'Authorization': 'Bearer ${link.anonKey}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'p_token': link.token, ...params}),
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode >= 400) {
        throw Exception(
            'Партнёрский RPC ответил ${res.statusCode}: ${utf8.decode(res.bodyBytes, allowMalformed: true)}');
      }
      if (res.bodyBytes.isEmpty) return const {};
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'result': decoded};
    } finally {
      client.close();
    }
  }
}

/// Provider-side admin calls (issue/revoke) in the provider's personal DB.
class MiniAppPartnerAdmin {
  final SupabaseAuthService personal;
  MiniAppPartnerAdmin(this.personal);

  Future<String> issueGrant({
    required String partnerAppId,
    String label = '',
    List<String> scopes = const ['catalog'],
  }) async {
    final raw = await personal.rest(
      'POST',
      'rpc/miniapp_partner_issue_grant',
      body: {
        'p_partner_app_id': partnerAppId,
        'p_label': label,
        'p_scopes': scopes,
      },
    );
    final token = '${raw ?? ''}'.trim();
    if (token.length < 32)
      throw Exception('Личная база не выдала токен партнёра');
    return token;
  }

  Future<void> revoke(String partnerAppId) async {
    await personal.rest(
      'POST',
      'rpc/miniapp_partner_revoke',
      body: {'p_partner_app_id': partnerAppId},
    );
  }

  /// Build a shareable link code for a buyer's app; the token is returned by
  /// [issueGrant] and the provider's public URL/anon key are its own.
  MiniAppPartnerLink linkFor({
    required String providerAppId,
    required String title,
    required String token,
    List<String> scopes = const ['catalog'],
    String label = '',
  }) =>
      MiniAppPartnerLink(
        providerAppId: providerAppId,
        title: title,
        url: personal.url,
        anonKey: personal.anonKey,
        token: token,
        scopes: scopes,
        label: label,
      );
}
