import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';

import '../../../../services/local_db_service.dart';
import 'chat_auth_service.dart';

/// E2EE-инфраструктура публичного чата (фаза 1 — только сервисы, без UI).
///
/// Схема ключей: у каждого устройства своя пара X25519. Открытый ключ
/// публикуется в `chat_e2ee_keys`, приватный хранится локально (base64 в
/// таблице `chat_e2ee_local`). Ключ чата — 32 случайных байта; для каждого
/// устройства участника он оборачивается (X25519 ECDH → HKDF-SHA256 →
/// AES-256-GCM) и кладётся в `chat_e2ee_members`. Сообщения шифруются
/// ключом чата AES-256-GCM с префиксом `enc:v1:`.
///
/// Чистые криптофункции статические — они unit-тестируются без БД и сети.
class ChatE2ee {
  ChatE2ee(this.db) {
    db.db.execute(
        'CREATE TABLE IF NOT EXISTS chat_e2ee_local (k TEXT PRIMARY KEY, v TEXT)');
  }

  final LocalDbService db;

  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static const _hkdfInfo = 'nexus-chat-e2ee-v1';
  static const _encPrefix = 'enc:v1:';

  // ---- локальное key-value хранилище ----

  String _read(String k) {
    final rows = db.db.select('SELECT v FROM chat_e2ee_local WHERE k = ?', [k]);
    return rows.isEmpty ? '' : '${rows.first['v'] ?? ''}';
  }

  void _write(String k, String v) {
    db.db.execute(
      'INSERT INTO chat_e2ee_local (k, v) VALUES (?, ?) ON CONFLICT(k) DO UPDATE SET v = excluded.v',
      [k, v],
    );
  }

  /// Случайный идентификатор этого устройства/установки (создаётся один раз).
  String get deviceId {
    final existing = _read('device_id');
    if (existing.isNotEmpty) return existing;
    final id = const Uuid().v4();
    _write('device_id', id);
    return id;
  }

  // ---- чистые криптофункции (для теста) ----

  /// Новая пара ключей X25519.
  static Future<SimpleKeyPair> generateKeyPair() => _x25519.newKeyPair();

  static Uint8List _randomBytes(int n) {
    final r = Random.secure();
    return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
  }

  /// Обёртка ключа чата для получателя: ephemeral X25519 → ECDH с открытым
  /// ключом получателя → HKDF-SHA256 → AES-256-GCM.
  /// Формат base64: ephemeralPublic(32) | nonce(12) | ciphertext | mac(16).
  /// [ephemeralPrivateKey] задаёт ephemeral seed явно (для теста).
  static Future<String> wrapKey(
    Uint8List chatKey,
    Uint8List recipientPublicKey, [
    Uint8List? ephemeralPrivateKey,
  ]) async {
    final ephPair = ephemeralPrivateKey != null
        ? await _x25519.newKeyPairFromSeed(ephemeralPrivateKey)
        : await _x25519.newKeyPair();
    final ephPub = await ephPair.extractPublicKey();
    final shared = await _x25519.sharedSecretKey(
      keyPair: ephPair,
      remotePublicKey:
          SimplePublicKey(recipientPublicKey, type: KeyPairType.x25519),
    );
    final key = await _hkdf.deriveKey(
        secretKey: shared, nonce: const [], info: utf8.encode(_hkdfInfo));
    final box = await _aes.encrypt(chatKey, secretKey: key);
    final out = BytesBuilder()
      ..add(ephPub.bytes)
      ..add(box.nonce)
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    return base64Encode(out.takeBytes());
  }

  /// Разворачивает обёртку [wrapKey] своим приватным ключом (seed 32 байта).
  static Future<Uint8List> unwrapKey(
      String wrapped, Uint8List myPrivateKey) async {
    final data = base64Decode(wrapped);
    if (data.length < 32 + 12 + 16) {
      throw const FormatException('wrapped key too short');
    }
    final ephPub =
        SimplePublicKey(data.sublist(0, 32), type: KeyPairType.x25519);
    final rest = data.sublist(32);
    final nonce = rest.sublist(0, 12);
    final mac = rest.sublist(rest.length - 16);
    final cipherText = rest.sublist(12, rest.length - 16);
    final pair = await _x25519.newKeyPairFromSeed(myPrivateKey);
    final shared = await _x25519.sharedSecretKey(
        keyPair: pair, remotePublicKey: ephPub);
    final key = await _hkdf.deriveKey(
        secretKey: shared, nonce: const [], info: utf8.encode(_hkdfInfo));
    final clear = await _aes.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(mac)), secretKey: key);
    return Uint8List.fromList(clear);
  }

  /// Шифрование текста ключом чата: `'enc:v1:<base64(nonce|ct|mac)>'`.
  static Future<String> encryptText(Uint8List key, String plaintext) async {
    final box =
        await _aes.encrypt(utf8.encode(plaintext), secretKey: SecretKey(key));
    final out = BytesBuilder()
      ..add(box.nonce)
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    return '$_encPrefix${base64Encode(out.takeBytes())}';
  }

  /// Расшифровка [encryptText]. null — если контент не в формате `enc:` или
  /// ключ неверный / данные порчены.
  static Future<String?> decryptText(Uint8List key, String content) async {
    if (!content.startsWith(_encPrefix)) return null;
    try {
      final data = base64Decode(content.substring(_encPrefix.length));
      if (data.length < 12 + 16) return null;
      final nonce = data.sublist(0, 12);
      final mac = data.sublist(data.length - 16);
      final cipherText = data.sublist(12, data.length - 16);
      final clear = await _aes.decrypt(
          SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
          secretKey: SecretKey(key));
      return utf8.decode(clear);
    } catch (_) {
      return null;
    }
  }

  // ---- локальная пара ключей устройства ----

  Future<SimpleKeyPair> _ensureKeyPair() async {
    final privB64 = _read('priv');
    if (privB64.isNotEmpty) {
      try {
        final seed = base64Decode(privB64);
        if (seed.length == 32) {
          return await _x25519.newKeyPairFromSeed(Uint8List.fromList(seed));
        }
      } catch (_) {
        // порча записи — создаём новую пару ниже
      }
    }
    final pair = await _x25519.newKeyPair();
    final priv = await pair.extractPrivateKeyBytes();
    _write('priv', base64Encode(priv));
    final pub = await pair.extractPublicKey();
    _write('pub', base64Encode(pub.bytes));
    return pair;
  }

  /// Открытый ключ этого устройства в base64 — то, что публикуется.
  Future<String> publicKeyBase64() async {
    final pub = await (await _ensureKeyPair()).extractPublicKey();
    return base64Encode(pub.bytes);
  }

  Future<Uint8List> _privateKeyBytes() async => Uint8List.fromList(
      await (await _ensureKeyPair()).extractPrivateKeyBytes());

  // ---- обмен с сервером (REST, как в ChatAuthService) ----

  Map<String, String> _headers(ChatAuthService auth, String token,
          [String? prefer]) =>
      {
        'apikey': auth.anonKey,
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
        if (prefer != null) 'Prefer': prefer,
      };

  /// Публикует открытый ключ этого устройства (upsert по user_id+device_id).
  Future<void> publishKey(ChatAuthService auth) async {
    final token = await auth.ensureFreshToken();
    if (token == null) throw StateError('Сначала войдите в чат');
    final client = auth.clientFactory();
    try {
      final res = await client
          .post(
            Uri.parse('${auth.url}/rest/v1/chat_e2ee_keys'),
            headers:
                _headers(auth, token, 'return=minimal,resolution=merge-duplicates'),
            body: jsonEncode({
              'user_id': auth.userId,
              'device_id': deviceId,
              'public_key': await publicKeyBase64(),
              'alg': 'x25519',
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400) {
        throw StateError('chat_e2ee_keys ${res.statusCode}: ${res.body}');
      }
    } finally {
      client.close();
    }
  }

  Future<String?> _myWrappedKey(ChatAuthService auth, String chatId) async {
    final token = await auth.ensureFreshToken();
    if (token == null) return null;
    final client = auth.clientFactory();
    try {
      final res = await client
          .get(
            Uri.parse('${auth.url}/rest/v1/chat_e2ee_members').replace(
                queryParameters: {
              'select': 'wrapped_key',
              'chat_id': 'eq.$chatId',
              'user_id': 'eq.${auth.userId}',
              'device_id': 'eq.$deviceId',
              'order': 'epoch.desc',
              'limit': '1',
            }),
            headers: _headers(auth, token),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400) return null;
      final rows = jsonDecode(utf8.decode(res.bodyBytes)) as List;
      if (rows.isEmpty) return null;
      return rows.first['wrapped_key'] as String?;
    } finally {
      client.close();
    }
  }

  /// Если для чата ещё нет ключа — генерирует 32 случайных байта, получает
  /// открытые ключи всех устройств участников и оборачивает ключ для каждого
  /// (epoch 0) в `chat_e2ee_members`. Повторный вызов — нетоп, если свой
  /// wrapped_key уже есть.
  Future<void> ensureChatKey(ChatAuthService auth, String chatId,
      List<String> memberUserIds) async {
    if (await _myWrappedKey(auth, chatId) != null) return;
    final token = await auth.ensureFreshToken();
    if (token == null) throw StateError('Сначала войдите в чат');
    final chatKey = _randomBytes(32);
    final client = auth.clientFactory();
    try {
      final res = await client
          .get(
            Uri.parse('${auth.url}/rest/v1/chat_e2ee_keys').replace(
                queryParameters: {
              'select': 'user_id,device_id,public_key',
              'user_id':
                  'in.(${memberUserIds.map((u) => '"$u"').join(',')})',
            }),
            headers: _headers(auth, token),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400) {
        throw StateError('chat_e2ee_keys ${res.statusCode}: ${res.body}');
      }
      final rows = jsonDecode(utf8.decode(res.bodyBytes)) as List;
      // Эпоха: новый ключ чата не конфликтует со старыми обёртками
      // (PK включает epoch) — max(epoch)+1 по этому чату.
      var nextEpoch = 0;
      try {
        final eRes = await client
            .get(
              Uri.parse('${auth.url}/rest/v1/chat_e2ee_members').replace(
                queryParameters: {
                  'select': 'epoch',
                  'chat_id': 'eq.$chatId',
                  'order': 'epoch.desc',
                  'limit': '1',
                },
              ),
              headers: _headers(auth, token),
            )
            .timeout(const Duration(seconds: 20));
        if (eRes.statusCode < 400) {
          final list = jsonDecode(utf8.decode(eRes.bodyBytes)) as List;
          if (list.isNotEmpty) {
            final e = (list.first as Map)['epoch'];
            if (e is num) nextEpoch = e.toInt() + 1;
          }
        }
      } catch (_) {}

      final entries = <Map<String, dynamic>>[
        for (final row in rows) ...[
          {
            'chat_id': chatId,
            'user_id': row['user_id'],
            'device_id': row['device_id'],
            'epoch': nextEpoch,
            'wrapped_key': await wrapKey(
                chatKey, base64Decode(row['public_key'] as String)),
          }
        ]
      ];
      if (entries.isEmpty) return; // открытых ключей участников пока нет
      final post = await client
          .post(
            Uri.parse('${auth.url}/rest/v1/chat_e2ee_members'),
            headers: _headers(
                auth, token, 'return=minimal,resolution=ignore-duplicates'),
            body: jsonEncode(entries),
          )
          .timeout(const Duration(seconds: 20));
      if (post.statusCode >= 400) {
        throw StateError('chat_e2ee_members ${post.statusCode}: ${post.body}');
      }
    } finally {
      client.close();
    }
  }

  /// Есть ли опубликованные ключи у ВСЕХ участников чата. Если кого-то нет —
  /// шифровать нельзя: получатель не сможет расшифровать сообщение.
  Future<bool> haveKeysForAll(ChatAuthService auth, List<String> memberUserIds) async {
    try {
      final token = await auth.ensureFreshToken();
      if (token == null) return false;
      final client = auth.clientFactory();
      try {
        final res = await client
            .get(
              Uri.parse('${auth.url}/rest/v1/chat_e2ee_keys').replace(
                queryParameters: {
                  'select': 'user_id',
                  'user_id':
                      'in.(${memberUserIds.map((u) => '"$u"').join(',')})',
                },
              ),
              headers: _headers(auth, token),
            )
            .timeout(const Duration(seconds: 20));
        if (res.statusCode >= 400) return false;
        final rows = jsonDecode(utf8.decode(res.bodyBytes)) as List;
        final have = <String>{for (final r in rows) '${(r as Map)['user_id']}'};
        return memberUserIds.every(have.contains);
      } finally {
        client.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// Ключ чата этого устройства: читает свой wrapped_key (самый свежий
  /// epoch) и разворачивает локальным приватным ключом. null — ключа для
  /// этого чата нет или он не читается.
  Future<Uint8List?> chatKeyFor(ChatAuthService auth, String chatId) async {
    final wrapped = await _myWrappedKey(auth, chatId);
    if (wrapped == null) return null;
    try {
      return await unwrapKey(wrapped, await _privateKeyBytes());
    } catch (_) {
      return null;
    }
  }
}
