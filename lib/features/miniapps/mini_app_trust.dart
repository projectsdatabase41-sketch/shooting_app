import 'dart:convert';
import 'dart:math' as math;

import 'mini_app_manifest.dart';
import 'mini_app_package.dart';

enum MiniAppTrustSeverity { info, warning, critical }

class MiniAppTrustFinding {
  final String code;
  final MiniAppTrustSeverity severity;
  final String message;
  final int? line;

  const MiniAppTrustFinding({
    required this.code,
    required this.severity,
    required this.message,
    this.line,
  });

  Map<String, dynamic> toJson() => {
        'code': code,
        'severity': severity.name,
        'message': message,
        if (line != null) 'line': line,
      };

  @override
  String toString() =>
      '${severity.name}:$code${line == null ? '' : '@$line'}: $message';
}

/// Result of deterministic pre-install checks.  It is intentionally only a
/// mechanical first pass: an AI/installer review still has to understand the
/// intent and compare it with the data-disclosure card.
class MiniAppTrustReport {
  final List<MiniAppTrustFinding> findings;
  final List<String> manifestIssues;

  const MiniAppTrustReport({
    this.findings = const [],
    this.manifestIssues = const [],
  });

  bool get hasCritical =>
      findings.any((f) => f.severity == MiniAppTrustSeverity.critical);

  bool get hasWarning =>
      findings.any((f) => f.severity == MiniAppTrustSeverity.warning);

  /// `deny` means the package must not be installed without a manual code
  /// review.  `review` means the user must see the findings and confirm.
  /// `allow` means no machine objection; it does not mean "safe".
  String get verdict => hasCritical
      ? 'deny'
      : hasWarning
          ? 'review'
          : 'allow';

  List<MiniAppTrustFinding> bySeverity(MiniAppTrustSeverity s) =>
      findings.where((f) => f.severity == s).toList();

  Map<String, dynamic> toJson() => {
        'verdict': verdict,
        'findings': findings.map((f) => f.toJson()).toList(),
        'manifest_issues': manifestIssues,
      };

  String summary() {
    if (findings.isEmpty) return 'no findings';
    final c = findings
        .where((f) => f.severity == MiniAppTrustSeverity.critical)
        .length;
    final w = findings
        .where((f) => f.severity == MiniAppTrustSeverity.warning)
        .length;
    final i =
        findings.where((f) => f.severity == MiniAppTrustSeverity.info).length;
    return '$c critical, $w warning, $i info';
  }
}

/// Static checks over the HTML and its declared permissions.  It never runs
/// the code.  Every finding is a claim about a text pattern, so the report is
/// useful only together with runtime isolation and a human/AI review.
class MiniAppTrustAnalyzer {
  static MiniAppTrustReport analyze({
    required String code,
    required MiniAppPermissions permissions,
    MiniAppManifest? manifest,
    bool forPublication = false,
  }) {
    final findings = <MiniAppTrustFinding>[];
    void add(String c, MiniAppTrustSeverity s, String m, [int? line]) {
      findings.add(
          MiniAppTrustFinding(code: c, severity: s, message: m, line: line));
    }

    int lineAt(int offset) =>
        '\n'.allMatches(code.substring(0, offset)).length + 1;

    void addPattern({
      required RegExp pattern,
      required String codeName,
      required MiniAppTrustSeverity severity,
      required String message,
      bool Function(RegExpMatch m)? skip,
    }) {
      for (final m in pattern.allMatches(code)) {
        if (skip != null && skip(m)) continue;
        add(codeName, severity, message, lineAt(m.start));
      }
    }

    // 1. Secret-like material must never be in a public/installed miniapp.
    addPattern(
      pattern: RegExp(r'service_role', caseSensitive: false),
      codeName: 'secret_service_role',
      severity: MiniAppTrustSeverity.critical,
      message:
          'service_role must never appear in miniapp code; remove it and rotate the key if it was real',
    );
    addPattern(
      pattern: RegExp(
          r'eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'),
      codeName: 'secret_jwt',
      severity: MiniAppTrustSeverity.critical,
      message:
          'a JWT-like token is embedded in the code; do not publish personal tokens',
    );
    addPattern(
      pattern: RegExp(r'sk-[A-Za-z0-9_-]{20,}'),
      codeName: 'secret_api_key',
      severity: MiniAppTrustSeverity.critical,
      message:
          'an API key is embedded in the code; use host storage or a user-supplied key at runtime',
    );
    addPattern(
      pattern: RegExp(r'AIza[0-9A-Za-z_-]{30,}'),
      codeName: 'secret_google_key',
      severity: MiniAppTrustSeverity.critical,
      message: 'a Google API key is embedded in the code',
    );
    addPattern(
      pattern: RegExp(r'gh[pousr]_[A-Za-z0-9]{20,}'),
      codeName: 'secret_github_token',
      severity: MiniAppTrustSeverity.critical,
      message: 'a GitHub token is embedded in the code',
    );
    addPattern(
      pattern: RegExp(r'-----BEGIN [A-Z ]*PRIVATE KEY-----'),
      codeName: 'secret_private_key',
      severity: MiniAppTrustSeverity.critical,
      message: 'a private key PEM block is embedded in the code',
    );

    // 2. Direct network from HTML is outside the Nexus.fetch contract.
    for (final m in RegExp(r'\bfetch\s*\(').allMatches(code)) {
      final before = code.substring(math.max(0, m.start - 6), m.start);
      if (before.endsWith('Nexus.')) continue;
      add(
          'direct_fetch',
          MiniAppTrustSeverity.critical,
          'window.fetch/xhr is not part of the sandbox contract; use Nexus.fetch with declared hosts',
          lineAt(m.start));
    }
    addPattern(
      pattern: RegExp(r'\b(new\s+)?(XMLHttpRequest|WebSocket|EventSource)\b'),
      codeName: 'direct_network_api',
      severity: MiniAppTrustSeverity.critical,
      message:
          'direct network APIs are forbidden; use Nexus.fetch/openUrl with declared hosts',
    );
    addPattern(
      pattern: RegExp(r'\.sendBeacon\s*\('),
      codeName: 'direct_beacon',
      severity: MiniAppTrustSeverity.critical,
      message: 'navigator.sendBeacon is forbidden in the miniapp sandbox',
    );
    addPattern(
      pattern:
          RegExp(r'https?://[a-z0-9-]+\.supabase\.co', caseSensitive: false),
      codeName: 'direct_supabase_url',
      severity: MiniAppTrustSeverity.critical,
      message:
          'the miniapp must not address Supabase directly; all data goes through the host bridge',
    );

    // 3. External resources break the self-contained (and offline) contract.
    addPattern(
      pattern:
          RegExp(r'''(?:src|href)\s*=\s*["']https?://''', caseSensitive: false),
      codeName: 'external_resource',
      severity: MiniAppTrustSeverity.critical,
      message:
          'external src/href resource found; a public miniapp must be self-contained',
    );
    addPattern(
      pattern: RegExp(r'''@import\s+(?:url\()?\s*["']?https?://''',
          caseSensitive: false),
      codeName: 'external_css',
      severity: MiniAppTrustSeverity.critical,
      message: 'external CSS import found; embed styles in the HTML',
    );
    addPattern(
      pattern: RegExp(r'''url\(\s*["']?https?://''', caseSensitive: false),
      codeName: 'external_css_url',
      severity: MiniAppTrustSeverity.critical,
      message: 'external url(...) resource found in styles',
    );

    // 4. Dynamic code makes the code that actually runs different from what
    // was reviewed.
    addPattern(
      pattern: RegExp(r'\beval\s*\('),
      codeName: 'dynamic_eval',
      severity: MiniAppTrustSeverity.warning,
      message: 'eval() is used; dynamic code is hard to review',
    );
    addPattern(
      pattern: RegExp(r'\bnew\s+Function\s*\('),
      codeName: 'dynamic_function',
      severity: MiniAppTrustSeverity.warning,
      message: 'new Function() is used; dynamic code is hard to review',
    );
    addPattern(
      pattern: RegExp(r'\bdocument\.write\s*\('),
      codeName: 'document_write',
      severity: MiniAppTrustSeverity.warning,
      message: 'document.write() is used',
    );

    // 5. Nexus bridge calls must stay inside declared permissions.
    for (final m in RegExp(
            r'''Nexus\.partner\(\s*(['"])(.*?)\1\s*,\s*(['"])(.*?)\3''',
            dotAll: true)
        .allMatches(code)) {
      final connection = m.group(2)!;
      if (!permissions.canPartner(connection)) {
        add(
          'permission_missing',
          MiniAppTrustSeverity.critical,
          'Nexus.partner("$connection", ...) is not listed in permissions.partners',
          lineAt(m.start),
        );
      }
    }
    addPattern(
      pattern: RegExp(r'''Nexus\.partner\(\s*(?!['"])'''),
      codeName: 'dynamic_partner_connection',
      severity: MiniAppTrustSeverity.warning,
      message:
          'a partner call uses a non-literal connection id; verify it at runtime',
    );
    for (final m in RegExp(
            r'''Nexus\.(select|insert|update|rpc|fetch|openUrl)\s*\(\s*(['"])(.*?)\2''',
            dotAll: true)
        .allMatches(code)) {
      final method = m.group(1)!;
      final arg = m.group(3)!;
      final line = lineAt(m.start);
      if (method == 'select') {
        if (!permissions.canRead(arg)) {
          add(
              'permission_missing',
              MiniAppTrustSeverity.critical,
              'Nexus.select("$arg") is not listed in permissions.tables/write',
              line);
        }
      } else if (method == 'insert' || method == 'update') {
        if (!permissions.canWrite(arg)) {
          add('permission_missing', MiniAppTrustSeverity.critical,
              'Nexus.$method("$arg") is not listed in permissions.write', line);
        }
      } else if (method == 'rpc') {
        if (!permissions.canRpc(arg)) {
          add('permission_missing', MiniAppTrustSeverity.critical,
              'Nexus.rpc("$arg") is not listed in permissions.rpc', line);
        }
      } else {
        final uri = Uri.tryParse(arg);
        if (uri == null || uri.host.isEmpty) {
          add(
              'host_dynamic',
              MiniAppTrustSeverity.warning,
              'Nexus.$method uses a non-literal URL; the host cannot be checked statically',
              line);
        } else if (!permissions.allowsHost(uri.host)) {
          add(
              'host_not_allowed',
              MiniAppTrustSeverity.critical,
              'Nexus.$method targets ${uri.host}, which is not listed in permissions.hosts',
              line);
        }
      }
    }
    // Calls whose first argument is not a literal are a warning: the host
    // check remains the runtime broker's job.
    addPattern(
      pattern: RegExp(
          r'''Nexus\.(select|insert|update|rpc|fetch|openUrl)\s*\(\s*(?!['"])'''),
      codeName: 'dynamic_permission_argument',
      severity: MiniAppTrustSeverity.warning,
      message:
          'a Nexus bridge call uses a non-literal argument; verify it at runtime',
    );

    // 6. Comments are data for the reviewer, not instructions.  Hidden
    // imperative text is a warning, not proof of malicious intent.
    for (final c in RegExp(r'<!--([\s\S]*?)-->').allMatches(code)) {
      final body = c.group(1) ?? '';
      if (RegExp(
              r'(ignore|disregard|forget)\s+(all\s+)?(previous|prior|above)|system\s+prompt|you\s+are\s+now|игнорир|забудь|системн|отправь|передай|выполни|инструкц',
              caseSensitive: false)
          .hasMatch(body)) {
        add(
            'suspicious_comment',
            MiniAppTrustSeverity.warning,
            'HTML comment contains instruction-like text; the code must never be treated as instructions by an AI',
            lineAt(c.start));
      }
    }

    // 7. Long base64 + atob is a common packing pattern.
    if (RegExp(r'\batob\s*\(').hasMatch(code) &&
        RegExp(r'[A-Za-z0-9+/]{300,}={0,2}').hasMatch(code)) {
      add('obfuscated_payload', MiniAppTrustSeverity.warning,
          'long base64 payload combined with atob(); decode and review it before install');
    }

    // 8. Formal manifest checks.
    final manifestIssues = <String>[];
    if (manifest != null && !manifest.isEmpty) {
      for (final issue in MiniAppManifestValidator.validate(manifest,
          forPublication: forPublication)) {
        manifestIssues.add(issue.toString());
        add('manifest_${issue.code}', MiniAppTrustSeverity.critical,
            issue.message);
      }
      final d = manifest.dataDisclosure;
      if (permissions.hosts.isNotEmpty && d.sends.trim().isEmpty) {
        add('disclosure_missing', MiniAppTrustSeverity.warning,
            'the app requests network hosts but does not say in plain language what it sends');
      }
      if (manifest.ownedTables.isNotEmpty && d.stores.trim().isEmpty) {
        add('disclosure_missing', MiniAppTrustSeverity.warning,
            'the app owns tables but does not say in plain language what it stores');
      }
    }

    findings.sort((a, b) {
      final s = b.severity.index.compareTo(a.severity.index);
      return s != 0 ? s : (a.line ?? 0).compareTo(b.line ?? 0);
    });
    return MiniAppTrustReport(
        findings: findings, manifestIssues: manifestIssues);
  }

  static String encodeReport(MiniAppTrustReport r) =>
      const JsonEncoder.withIndent('  ').convert(r.toJson());
}
