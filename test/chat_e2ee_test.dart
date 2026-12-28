import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/communication/chat/services/chat_e2ee.dart';

void main() {
  test('generateKeyPair: разные пары, открытый ключ 32 байта', () async {
    final a = await ChatE2ee.generateKeyPair();
    final b = await ChatE2ee.generateKeyPair();
    final pubA = await a.extractPublicKey();
    final pubB = await b.extractPublicKey();
    expect(pubA.bytes.length, 32);
    expect(pubA.bytes, isNot(pubB.bytes));
  });

  test('wrap/unwrap A→B: ключ чата разворачивается ключом получателя', () async {
    final pairA = await ChatE2ee.generateKeyPair();
    final pairB = await ChatE2ee.generateKeyPair();
    final privA = Uint8List.fromList(await pairA.extractPrivateKeyBytes());
    final privB = Uint8List.fromList(await pairB.extractPrivateKeyBytes());
    final pubB = Uint8List.fromList((await pairB.extractPublicKey()).bytes);
    final chatKey = Uint8List.fromList(List.generate(32, (i) => i + 1));

    final wrapped = await ChatE2ee.wrapKey(chatKey, pubB);
    expect(await ChatE2ee.unwrapKey(wrapped, privB), chatKey);

    // чужой приватный ключ не разворачивает (ECDH даёт другой секрет,
    // AES-GCM падает по MAC)
    await expectLater(
        () => ChatE2ee.unwrapKey(wrapped, privA), throwsA(anything));
  });

  test('wrapKey с заданным ephemeral key разворачивается', () async {
    final pairB = await ChatE2ee.generateKeyPair();
    final privB = Uint8List.fromList(await pairB.extractPrivateKeyBytes());
    final pubB = Uint8List.fromList((await pairB.extractPublicKey()).bytes);
    final chatKey = Uint8List.fromList(List.filled(32, 7));
    final ephSeed = Uint8List.fromList(List.filled(32, 3));

    final wrapped = await ChatE2ee.wrapKey(chatKey, pubB, ephSeed);
    expect(await ChatE2ee.unwrapKey(wrapped, privB), chatKey);
  });

  test('encryptText/decryptText: round-trip', () async {
    final key = Uint8List.fromList(List.generate(32, (i) => (i * 7) % 256));
    final enc = await ChatE2ee.encryptText(key, 'Привет, чат!');
    expect(enc.startsWith('enc:v1:'), isTrue);
    expect(await ChatE2ee.decryptText(key, enc), 'Привет, чат!');
  });

  test('decryptText: не-enc контент → null', () async {
    final key = Uint8List.fromList(List.filled(32, 1));
    expect(await ChatE2ee.decryptText(key, 'обычное сообщение'), isNull);
    expect(await ChatE2ee.decryptText(key, ''), isNull);
  });

  test('decryptText: неверный ключ → null', () async {
    final key = Uint8List.fromList(List.filled(32, 1));
    final other = Uint8List.fromList(List.filled(32, 2));
    final enc = await ChatE2ee.encryptText(key, 'секрет');
    expect(await ChatE2ee.decryptText(other, enc), isNull);
  });

  test('decryptText: порченый шифротекст → null', () async {
    final key = Uint8List.fromList(List.filled(32, 5));
    final enc = await ChatE2ee.encryptText(key, 'секрет');
    final raw = base64Decode(enc.substring('enc:v1:'.length));
    raw[15] ^= 1; // порчим тело шифротекста
    final broken = 'enc:v1:${base64Encode(raw)}';
    expect(await ChatE2ee.decryptText(key, broken), isNull);
  });
}
