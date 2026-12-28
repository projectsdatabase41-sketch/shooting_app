import 'dart:convert';

/// Namespaced objects owned by an installed miniapp.  The cleanup RPC accepts
/// only names matching [ownedNamePattern], so this prefix is a security
/// boundary, not a style choice.
const String kMiniAppOwnedPrefix = 'ma_';
final RegExp kMiniAppOwnedNamePattern = RegExp(r'^ma_[a-z0-9_]+$');

/// Plain-language data disclosure shown to the user before installing or
/// publishing.  The author AI fills it from the manifest template; the values
/// are claims that the installer must compare with the actual package.
class MiniAppDataDisclosure {
  final String sees;
  final String stores;
  final String sends;
  final String othersSee;
  final String deletion;

  const MiniAppDataDisclosure({
    this.sees = '',
    this.stores = '',
    this.sends = '',
    this.othersSee = '',
    this.deletion = '',
  });

  static const keys = <String>[
    'sees',
    'stores',
    'sends',
    'others_see',
    'deletion',
  ];

  bool get isEmpty =>
      sees.trim().isEmpty &&
      stores.trim().isEmpty &&
      sends.trim().isEmpty &&
      othersSee.trim().isEmpty &&
      deletion.trim().isEmpty;

  bool get isComplete =>
      sees.trim().isNotEmpty &&
      stores.trim().isNotEmpty &&
      sends.trim().isNotEmpty &&
      othersSee.trim().isNotEmpty &&
      deletion.trim().isNotEmpty;

  factory MiniAppDataDisclosure.fromJson(dynamic raw) {
    dynamic j = raw;
    if (j is String && j.trim().isNotEmpty) {
      try {
        j = jsonDecode(j);
      } catch (_) {
        j = null;
      }
    }
    if (j is! Map) return const MiniAppDataDisclosure();
    String s(String k) => '${j[k] ?? ''}'.trim();
    return MiniAppDataDisclosure(
      sees: s('sees'),
      stores: s('stores'),
      sends: s('sends'),
      othersSee: s('others_see'),
      deletion: s('deletion'),
    );
  }

  Map<String, dynamic> toJson() => {
        'sees': sees,
        'stores': stores,
        'sends': sends,
        'others_see': othersSee,
        'deletion': deletion,
      };
}

/// Structured manifest of a miniapp that owns data tables.  Kept in
/// `miniapps.manifest` and copied to `miniapp_installations.manifest` on
/// install.  A row without a manifest is a legacy data-only miniapp.
class MiniAppManifest {
  final int version;
  final String role;
  final String description;
  final List<String> ownedTables;
  final List<String> ownedFunctions;
  final MiniAppDataDisclosure dataDisclosure;
  final String providerAppId;
  final Map<String, dynamic> extra;

  const MiniAppManifest({
    this.version = 0,
    this.role = 'owner',
    this.description = '',
    this.ownedTables = const [],
    this.ownedFunctions = const [],
    this.dataDisclosure = const MiniAppDataDisclosure(),
    this.providerAppId = '',
    this.extra = const {},
  });

  static const empty = MiniAppManifest();

  bool get isEmpty =>
      version == 0 &&
      role == 'owner' &&
      description.isEmpty &&
      ownedTables.isEmpty &&
      ownedFunctions.isEmpty &&
      dataDisclosure.isEmpty &&
      providerAppId.isEmpty;

  factory MiniAppManifest.fromJson(dynamic raw) {
    dynamic j = raw;
    if (j is String && j.trim().isNotEmpty) {
      try {
        j = jsonDecode(j);
      } catch (_) {
        j = null;
      }
    }
    if (j is! Map) return MiniAppManifest.empty;
    final m = Map<String, dynamic>.from(j);
    int intOf(dynamic v, [int fallback = 0]) =>
        v is int ? v : (int.tryParse('$v') ?? fallback);
    List<String> strings(String key) => [
          if (m[key] is List)
            for (final e in m[key] as List)
              if ('$e'.trim().isNotEmpty) '$e'.trim()
        ];
    final known = <String>{
      'version',
      'manifest_version',
      'role',
      'description',
      'owned_tables',
      'owned_functions',
      'data_disclosure',
      'provider_app_id',
    };
    final extra = <String, dynamic>{
      for (final e in m.entries)
        if (!known.contains(e.key)) e.key: e.value
    };
    final role = '${m['role'] ?? ''}'.trim();
    return MiniAppManifest(
      version: intOf(m['manifest_version'] ?? m['version']),
      role: role.isEmpty ? 'owner' : role,
      description: '${m['description'] ?? ''}'.trim(),
      ownedTables: strings('owned_tables'),
      ownedFunctions: strings('owned_functions'),
      dataDisclosure: MiniAppDataDisclosure.fromJson(m['data_disclosure']),
      providerAppId: '${m['provider_app_id'] ?? ''}'.trim(),
      extra: extra,
    );
  }

  Map<String, dynamic> toJson() => {
        ...extra,
        'manifest_version': version == 0 ? 1 : version,
        'role': role,
        if (description.isNotEmpty) 'description': description,
        'owned_tables': ownedTables,
        'owned_functions': ownedFunctions,
        'data_disclosure': dataDisclosure.toJson(),
        if (providerAppId.isNotEmpty) 'provider_app_id': providerAppId,
      };
}

class MiniAppManifestIssue {
  final String code;
  final String message;
  final bool blocking;

  const MiniAppManifestIssue(
    this.code,
    this.message, {
    this.blocking = true,
  });

  @override
  String toString() => '$code: $message';
}

/// Deterministic checks for the formal part of a manifest.  They do not
/// replace the AI/installer review of *what* the data is used for; they only
/// reject names or declarations that must never reach the cleanup RPC.
class MiniAppManifestValidator {
  static const _roles = {'owner', 'provider', 'client'};

  static List<MiniAppManifestIssue> validate(
    MiniAppManifest manifest, {
    bool forPublication = false,
  }) {
    final out = <MiniAppManifestIssue>[];
    if (manifest.role.isNotEmpty && !_roles.contains(manifest.role)) {
      out.add(MiniAppManifestIssue(
        'role_invalid',
        'role must be owner, provider or client',
      ));
    }
    if (manifest.version != 0 &&
        (manifest.version < 1 || manifest.version > 1000)) {
      out.add(MiniAppManifestIssue(
        'manifest_version_invalid',
        'manifest_version must be between 1 and 1000',
      ));
    }
    if (manifest.description.length > 4000) {
      out.add(MiniAppManifestIssue(
        'description_too_long',
        'description is limited to 4000 characters',
      ));
    }
    for (final entry in [
      ('owned_tables', manifest.ownedTables),
      ('owned_functions', manifest.ownedFunctions),
    ]) {
      final seen = <String>{};
      for (final name in entry.$2) {
        if (!kMiniAppOwnedNamePattern.hasMatch(name) || name.length > 63) {
          out.add(MiniAppManifestIssue(
            'owned_name_invalid',
            '${entry.$1} entry "$name" must match ma_[a-z0-9_]+ and be at most 63 characters',
          ));
        }
        if (!seen.add(name)) {
          out.add(MiniAppManifestIssue(
            'owned_name_duplicate',
            '${entry.$1} contains duplicate "$name"',
          ));
        }
      }
    }
    if (manifest.role == 'client' && manifest.providerAppId.isEmpty) {
      out.add(MiniAppManifestIssue(
        'provider_missing',
        'a client miniapp must name provider_app_id',
      ));
    }
    if (forPublication) {
      final d = manifest.dataDisclosure;
      for (final pair in [
        ('sees', d.sees),
        ('stores', d.stores),
        ('sends', d.sends),
        ('others_see', d.othersSee),
        ('deletion', d.deletion),
      ]) {
        if (pair.$2.trim().isEmpty) {
          out.add(MiniAppManifestIssue(
            'disclosure_missing',
            'data_disclosure.${pair.$1} is required for publication',
          ));
        }
      }
      if (manifest.ownedTables.isEmpty && manifest.ownedFunctions.isEmpty) {
        // Not blocking: a data-only miniapp is legitimate.  Kept as an
        // informational note would require a different type of issue; we
        // simply do not complain.
      }
    }
    return out;
  }

  static bool isValid(
    MiniAppManifest manifest, {
    bool forPublication = false,
  }) =>
      validate(manifest, forPublication: forPublication)
          .every((i) => !i.blocking);
}
