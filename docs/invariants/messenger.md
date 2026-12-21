# Инварианты: мессенджер

Код: `lib/features/communication/chat/**` (screens, services). Файлы
`lib/services/chat_*.dart` — ре-экспорт для совместимости (правки — в
`features/...`, не в шиме). SQL: `sql/chat-schema.sql`, `chat-groups.sql`,
`chat-friends-blocks.sql`, `chat-reactions.sql`, `chat-presence.sql`,
`chat-friend-push.sql`, `chat-push-gate.sql`, `chat-group-realtime.sql`,
`chat-contact-code.sql`, `chat-active-device.sql`, `chat-call-channel.sql`,
`chat-push-token-owner.sql`, `chat-schema.sql`. Edge Functions:
`supabase/functions/send-chat-push`, `chat-drive-token`. Документ формата
архива на Google Диске — `docs/chat-drive-format.md`.

## Где что лежит

- **Публичная база (общий проект)** — только транспорт/социальный слой:
  `chat_profiles`, `chat_friends`, `chat_messages` (транзитная очередь: строка
  живёт, пока получатель её не забрал), `chat_global_messages`, `chat_push_tokens`
  и таблицы групп/реакций/присутствия/блокировок из перечисленных SQL.
  Анонимный вход — `ChatAuthService` (отдельный аккаунт мессенджера со своим
  токеном), НЕ путать с входом в личную базу (SupabaseAuthService).
- **Локально (SQLite)** — `chat_contacts` (контакт/группа: kind, group_json),
  `chat_local_messages` (история), ключи `color_prefs` (`chat_*`).
  История остаётся у участников; в облаке — только доставка.
- **Google Диск** — архив переписок `Nexus/Chats/<chatId>/{messages.jsonl,chat.md,media/}`
  (`docs/chat-drive-format.md`, `chat_backup_service.dart`, `gdrive/chat_ai_export.dart`).
  Ключ режима «только Диск» — `chat_store_drive_only` (по умолчанию ВЫКЛ).
- **Шифрованная папка на телефоне** — `chat_vault_io.dart`/`chat_vault_stub.dart`:
  `Nexus/Chats` в общей памяти, файлы зашифрованы паролем пользователя
  (AES-256-GCM, ключ из пароля — Kdf); после переустановки пароль вводится снова
  и «Восстановить» возвращает сообщения с вложениями. Формат блоков не менять
  без миграции (есть `chat_vault_crypto_test`).

## Доставка: порядок и правила

1. **Живой канал** (если открыт и собеседник в сети): `LiveChatSession`
   (P2P WebRTC DataChannel) → `GroupLiveSession` для групп. Это только ускорение.
2. **Realtime** (Supabase) — второй путь.
3. **База (fan-out)** — всегда, в `retry()`: личному собеседнику одна строка
   (`recipient_id = contactId`), группе — по строке на каждого участника кроме
   себя (`group_id = contactId`, `recipient_id = member.id`). Даже если живой
   канал доставил — обычная запись в базу всё равно происходит.
4. Сообщение **сначала пишется локально** (`repo.addMessage`, status `sending`),
   потом уходит; неудача — status `error`. **Автоповторов нет** — повторяет
   пользователь вручную (`retry(message)`). Не «улучшать» это в автоочередь без
   решения владельца (это осознанное решение).
5. Ключ идемпотентности — `client_message_id` (uuid). Повторная доставка того
   же client_message_id не должна плодить сообщения. Редактирование/удаление/
   реакции/сигналы звонка — это **строки-сигналы** в `chat_messages`
   (`msg_type = edit | delete | reaction | call_ack | call_cancel`, …), а не новые
   сообщения: клиент применяет их к уже полученной строке. Имена типов не менять.
6. Синхронизация/входящие: `pollIncoming`, `ChatBackgroundPoll`,
   `refreshTotalUnread`, `markThreadSeen`, `markReadReported`/`markPeerRead`,
   `unreportedRead` — протокол подтверждений прочтения. Не менять статусы и
   порядок без синхронной правки обеих сторон.
7. `ChatAuthService`: выходить из аккаунта можно **только при отказе сервера**
   (401/403); сеть, 5xx, 429 сессию не трогают. Ручной выход ставит
   `manualSignOut` (отключает тихий вход). Одно активное устройство на аккаунт —
   `chat-active-device.sql`, `isActiveDevice` (нужен SQL; без него не падать).
8. Группы: `chat_contacts.kind = 'group'`, участники в `group_json`; отправка —
   fan-out (см. 3). Групповые события/Realtime — `chat-group-realtime.sql`.
9. Друзья/блокировки/приватность: `chat-friends-blocks.sql`, `chat_blocklist_screen`;
   присутствие — `chat_presence.dart`; push — `send-chat-push` (FCM, секреты
   FIREBASE_*, PUSH_SECRET, `--no-verify-jwt`), web — `web/firebase-messaging-sw.js`
   и `push-bridge.js`. Выключенный модуль «Мессенджер» снимает push-токен.
10. `config/chat-config.json` — удалённый конфиг (флаги realtime/webrtc, адрес
    мессенджера, пауза push) — читается с raw.githubusercontent; менять ключи
    только вместе с кодом, который их читает.

## Вложения

- Порог «маленькое/большое» — `ChatMediaUtils.maxAttachmentBytes = 50 МБ`:
  до него — Storage (bucket `chat-media`), больше — Google Drive
  (`ChatDriveService`, лимит `maxDriveBytes` 1.5 ГБ / web 400 МБ).
- Фото перед отправкой сжимаются на вызывающей стороне (`compressImage`,
  `maxSide` 1600, JPEG 80; HD — `maxSideHd` 3200) — `sendAttachment` байты не
  трогает.
- Прогресс — `ChatSyncService.uploadProgress` (ValueNotifier по
  `client_message_id`, очищается в finally); экран рисует его поверх превью.
- Большие вложения из памяти веба можно повторить, пока открыта вкладка.
- `attachmentBase64` для маленьких вложений попадает в локальную историю; не
  выкидывать из модели — на этом держится восстановление/экспорт.

## Что нельзя менять «по креативу»

- Схему `chat_messages` (особенно `client_message_id`, `recipient_id`,
  `group_id`, `msg_type`, `sender_id`) и имена RPC/Edge Functions.
- Порядок «живой канал → Realtime → база-очередь» и fan-out групп.
- Семантику статусов `sending/sent/error`, ручной повтор, протокол
  прочтения/непрочитанного, одно активное устройство.
- Формат `Nexus/Chats` (его читает ИИ пользователя) и формат шифрованных
  блоков vault.
- Тексты/форматы CoachLink-карточек (`NX1:{json}`) — их разбирает собеседник.
- Тесты: `live_chat_test`, `group_live_test`, `chat_for_contact_reuse_test`,
  `chat_group_smoke_test`, `chat_home_smoke_test`, `chat_upload_progress_test`,
  `chat_vault_crypto_test`, `chat_ai_export_test`, `chat_history_transfer_test`,
  `chat_coach_card_test`.
