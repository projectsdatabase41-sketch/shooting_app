# E2EE публичной базы (чат) — как устроено и что сделано

## Схема
- Пакет `cryptography`: X25519 (ECDH) → HKDF-SHA256 → AES-256-GCM.
- У каждого устройства свой X25519 keypair. Приватный ключ — base64 в локальной таблице
  `chat_e2ee_local`, публичный — в Supabase `chat_e2ee_keys (user_id, device_id, public_key, alg)`.
- На каждый чат — случайный 32-байтный chat key. Для каждого устройства участника он
  обёрнут (`wrapped_key`) в `chat_e2ee_members (chat_id, user_id, device_id, epoch, wrapped_key)`.
  Обёртка: эфемерный X25519 → ECDH с публичным ключом получателя → HKDF → AES-GCM.
- Текст сообщения: `enc:v1:<base64(nonce|ct|mac)>`; расшифровка — `ChatE2ee.decryptText`.
  Сообщения без префикса `enc:` (старые) показываются как есть.
- Эпоха ключа: `ensureChatKey` пишет `epoch = max(epoch по чату) + 1`; `chatKeyFor` берёт
  самый свежий epoch своей обёртки.
- `haveKeysForAll(auth, memberIds)` — шифруем только если у ВСЕХ участников опубликованы ключи;
  иначе отправка идёт открытым текстом (совместимость со старым клиентом).

## Что подключено (chat_sync_service.dart)
- `_e2eeWire(message)`: publishKey → haveKeysForAll → chatKeyFor/ensureChatKey → encryptText.
  В `_retryOnce` шифртекст уходит в POST `chat_messages` (`'text': wire ?? message.text`).
  Зашифрованные сообщения НЕ идут через live-каналы (`trySend`/`broadcastText` только когда
  `wire == message.text`) — live-путь синхронный и не расшифровывает.
- `_e2eePlain(contactId, text)`: в `pollIncoming` оба места создания входящего `ChatMessage`
  расшифровывают `enc:v1:`; открытые/ошибки — как есть.
- Локальная копия исходящего сообщения остаётся с открытым текстом (UI и пуш видят текст).

## Что ещё НЕ сделано
- Вложения: шифровать байты до загрузки в Storage (`_retryOnce` → `base64Decode(b64)` →
  `encryptText(key, base64Encode(bytes))` → в Storage строку `enc:v1:…`), при приёме —
  `decryptText` → `base64Decode`; проверку `attachment_size` делать по расшифрованным байтам.
  Большие вложения (`_retryLargeAttachment`, Drive) — то же.
- Протокол запроса старого ключа другим устройством: новое устройство с новой эпохой
  читает только новые сообщения; старая история ему недоступна (нет wrapped_key старых эпох).
- Сервисные тесты с моками REST; пуш-текст берётся из уже расшифрованного сообщения.

## Проверки
- `test/chat_e2ee_test.dart` — 7 тестов (keypair, wrap/unwrap, encrypt/decrypt, ошибки).
- `flutter analyze` по изменённым файлам — без error/warning.
