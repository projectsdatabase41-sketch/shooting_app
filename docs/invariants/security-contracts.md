# Инварианты: безопасность и контракты доступа

Читать перед правкой: `lib/services/coach_access_service.dart`,
`coach_links_sync.dart`, `secret_box.dart`, `app_lock.dart`, `ai_data_access.dart`,
`supabase_auth_service.dart`, `lib/screens/readers_access_screen.dart`,
`sql/share-policy.sql`, `sql/schema.sql`, `docs/sql/2026-12-13-readers-contract.sql`,
`docs/sql/2026-12-19-ai-guard*.sql`, `docs/access-contract-2026-12-13.md`.

## 1. Владелец и RLS личной базы

- Почти все таблицы владельца: колонка `owner_id uuid`, RLS `owner_id = auth.uid()`.
  `owner_id` по умолчанию `auth.uid()`, но в SQL Editor он NULL — там id владельца
  из `auth.users` задаётся явно. Строка с чужим `owner_id` невидима (без ошибки) —
  это уже приводило к «в приложении пусто» (мини-приложения, 20.12).
- `rule:protection` (table_docs) + таблица `table_protection` + записи
  `table_docs.protect:<таблица>`: НЕ удалять таблицы/колонки/строки и не менять
  RLS/GRANT без явного решения. Схема меняется только через `sql/schema.sql`
  (rule:schema-changes: `alter table … add column if not exists`, в конце
  `notify pgrst, 'reload schema'`).
- Таблицы `notes`, `ai_shared_memory`, `search_log` открыты на чтение/вставку/
  правку и для anon — осознанный выбор их автора (Puls читает notes). DELETE там
  намеренно НЕ выдан; не «закрывать» и не добавлять DELETE.
- `records` / `record_types` приложением НЕ читаются. С 19.12 на них стоят
  триггеры `nexus_block_records_writes` (BEFORE INSERT/UPDATE/DELETE, ошибка
  P0001 со ссылкой на nexus_ai_guide) и COMMENT ON TABLE; `v_ai_violations`
  показывает нарушения (inbox applied без applied_table и т.п.). Не ослаблять.
- `rule:import-access`: писать в таблицы тренировок может только JWT владельца
  (политики `is_project_owner()`). `service_role` для импорта от имени ИИ
  использовать нельзя; нет JWT — сказать человеку, не обходить.

## 2. Доступ «читателей» (тренер/врач по временному токену)

Источник: `docs/sql/2026-12-13-readers-contract.sql` (+ ревью в
`docs/access-contract-2026-12-13.md`), приложение — `readers_access_screen.dart`.

Таблицы: `readers` (kind coach|doctor|other, label, token_hash, expires_at,
revoked_at, rate_limit), `contracts` (reader_id, space `shooting|health|finals|notes`,
`tables text[]`, `columns jsonb`, `period_days`, `instructions`), `reader_audit`
(кто/что/сколько/ok), `rate_limits` (reader_id, window_start, count),
`scope_sources` (описание скоупов), `share_events`.

Функции (все `security definer`, сами проверяют токен):
`reader_check(token)`, `reader_manifest(token)` — скоуп/срок/инструкция без
данных, `reader_data(token, space, since)` — данные только из разрешённых таблиц/
колонок и периода; `reader_revoke(uuid)` — только authenticated владелец.
GRANT: anon — execute на manifest/data, authenticated — на revoke.

Инварианты:
- В базе только `sha256(token)`; сам токен `nxs_r_…` показывается владельцу один
  раз. Токен **не в query string** (ревью Синего): основной путь — заголовок
  `Authorization: Bearer …`; для коннекторов без заголовков — одноразовый код
  обмена, который функция гасит сразу.
- Отзыв (`revoked_at = now()`) действует немедленно; каждый вызов учитывается в
  `rate_limits` (час, `pg_advisory_xact_lock`), события — в `reader_audit`.
  Не убирать аудит/лимит и не расширять скоуп «по умолчанию».
- Два уровня: **алгоритм** (границы, достоверность, пометки `sensitive`,
  `limits.truncated`) и **ИИ** (подача). Скрытое не вырезается молча — помечается.
  Нельзя говорить «данных нет / травм нет», если раздел не входит в доступ —
  «в рамках этого доступа не вижу». Публичный финал отдаёт минимум (имя/место/
  результат/серии), без координат, заметок и мед. пометок.
- Формат ответа `reader_data` — `schema: "nexus-reader/1"`; менять поля/структуру
  только вместе с читателями-клиентами и этим документом.
- Скоупы по умолчанию: тренер — shooting (+ finals как соревнования), врач —
  health, второй тренер — finals, notes — не отдаётся без отдельного флага.
- «Вся медкарта» — не скоуп: у врача purpose, период и категории; особо
  чувствительное (психиатрия, инфекции, генетика) — отдельным разрешением.

## 3. Тренерский доступ (share_grants) и зеркало у тренера

- `sql/share-policy.sql` + `sql/schema.sql`: `share_grants` (token_hash, permissions,
  policy, shared_tables, expires_at, revoked_at, coach_chat_*), функции
  `validate_share_token`, `get_share_policy`, `get_shared_table`,
  `get_shared_packages/exercises/shots/comments`, `add_shared_comment`.
  Все RPC читают чужую базу спортсмена по токену (security definer) — менять
  их сигнатуры/права нельзя без обновления тренерской части.
- `coach_access_service.dart`: статус токена — `valid` / `revoked` / `unknown`.
  **`revoked` — только когда `validate_share_token` вернул null.** Сеть/5xx/429 —
  `unknown`, соединение НЕ рвать и локально сохранённые адрес/ключ/токен НЕ
  стирать (иначе сетевой сбой стирает годное подключение). Отозванный токен в
  `get_shared_*` отдаёт пустой список (200) — поэтому и нужен validate.
- Список спортсменов у тренера — `coach_athlete_links` в ЕГО базе (зеркало:
  supabase_url, supabase_anon_key, share_token, token_status; `CoachLinksSync`).
  Это секреты доступа — не выводить в чат/логи; `share_token` пишется в
  локальную базу; в `SecretBox.prefKeys` входят `ai_api_key`, `ai_gemini_key`,
  `ai_tavily_key`, `gdrive_secret`, `finals_voice_key`, а в
  `SecretBox.settingsColumns` — `auth_access_token`, `auth_refresh_token`,
  `chat_access_token`, `chat_refresh_token`, `coach_share_token` (AES-GCM,
  ключ в Keystore/Keychain; `enc1:`-префикс; без ключа — не затирать пустым).
- Удаление/отключение спортсмена у тренера — через `deleteAthlete` (чистит и
  зеркало), `checkTokenStatus` не должен молча менять подключение.

## 4. Вход, приложение, ИИ-доступ

- `SupabaseAuthService`: токены и `project_settings.*_token` — через SecretBox;
  `rest()` при 4xx возвращает текст ошибки сервера; для отсутствующей таблицы —
  коды `PGRST205` / «Could not find the table», а не любая фраза «schema cache»
  (см. `MiniAppsCloud.isMissingTable` — PGRST204/200 ≠ нет таблицы).
- `AppLock`: PIN не хранится — PBKDF2-хэш (v1 40000 итераций, v2 8000 — почему
  см. комментарий), после 5 ошибок — задержка, растущая; биометрия — только
  обёртка; не логировать PIN; `AppLock.external()` — для внешних ссылок/файлов.
- `AiDataAccess`: категории доступа ассистента к локальным данным (`health`,
  `plans`, `notes`, `inbox`, `reminders`, префикс `ai_access_` в color_prefs,
  по умолчанию вкл). Это выбор пользователя — не обходить и не менять ключи.
- `AiSettings.accessMode`: `ownKey` действует только при сохранённом ключе
  (`useOwnKeyMode = accessMode=='ownKey' && key non-empty`); без ключа —
  бесплатный профиль (OpenRouter + `testApiKeys` + `defaultModels`). Свой ключ,
  его адрес и цепочка хранятся отдельно и не стираются. Это защита от 401
  «deepseek-flash» и от отправки встроенных ключей на чужой адрес.
- Публичный проект (мессенджер, чемпионы) — anon/REST: не переносить сюда
  приватные токены; ключи — из конфигурации сборки.

## Что помнить при правках

- Никаких «упрощений» RLS/грантов «чтобы работало» — это сломает защиту
  личных данных. Сначала SELECT и чтение `protect:*`.
- Не менять имена/JSON-поля ответов `reader_data`, `get_shared_*`,
  `validate_share_token` без синхронной правки потребителей.
- Тесты: `coach_links_sync_test`, `secret_box_test`, `db_setup_check_test`,
  `supabase_rest_prefer_test`, `ai_access_mode_test`, `miniapps_missing_table_test`.

## 5. Мини-приложения: расширенные права и временные файлы

- Любая возможность мини-приложения (кроме собственной ячейки `data` строки
  `miniapps`) закрыта, пока не перечислена в `permissions` jsonb:
  `tables`, `write`, `rpc`, `hosts`, `files`, `sensors`, `mic`, `storage`.
  Права проверяет `MiniAppBridgeHost` на устройстве, затем — RLS базы.
- `Nexus.fetch`/`Nexus.openUrl` — только https и только хосты из `hosts`
  (точный домен или `*.example.com`); редирект на чужой хост запрещён; ответ
  ≤ 3 МБ; запросы идут через `http` приложения, не через сеть WebView (CSP
  по-прежнему `connect-src 'none'`). Ключи владельца Nexus/Supabase в HTML не
  попадают; ключи сторонних API пользователь может сам вшить в код (его личная
  строка, RLS owner-only).
- Файлы/фото: только системный выбор пользователя (`pickImage/pickFile`),
  data-URL в JS; пути к файловой системе не отдаются. Микрофон/камера —
  системные разрешения + `permissions.mic/files`; датчики — только пока
  мини-приложение открыто.
- `Nexus.uploadFile` — только при `storage: true`, в приватный бакет
  `miniapp-tmp`, путь `<user_id>/<miniapp_id>/…` (политики storage.objects:
  первая папка = auth.uid()). Хост помнит загруженные в сессии пути и удаляет
  их при закрытии; большие base64 в `data` не хранить.
- Бакет и политики создаются в `sql/miniapps.sql`; `table_docs.miniapps`
  (контракт для ИИ) правится там же, `docs/ai/nexus_ai_guide.md` —
  `tools/sync_ai_guide.ps1`.

## 6. Домашний ПК (`pc_hosts` / `pc_chats` / `pc_messages`)

- Таблицы только для владельца (RLS `owner_id = auth.uid()`); anon на таблицы
  не грантуется. Телефон работает с ними от имени пользователя.
- Приложение Nexus на ПК ходит по anon key только через SECURITY DEFINER RPC:
  `pc_claim_host(p_code)` (одноразовый код, 15 минут), `pc_poll(p_token)`,
  `pc_reply(p_token, …)`. Device token в базе — только sha256 (`token_hash`);
  на ПК — в защищённом хранилище Windows (`remote_device_token`), не в
  `remote.json` и не в логах. `pc_create_host` — только authenticated.
- `pc_poll` отдаёт только pending-сообщения пользователя для хоста этого
  токена и помечает их `running` (`for update skip locked`). `pc_reply` пишет
  только в чат своего хоста. Не расширять эти RPC на чтение других таблиц.
- Каждое задание ПК выполняет через обычный `AiService.chat` (инструменты и
  политики ПК, включая `update_ui`); после ответа оболочка перечитывает
  настройки. Код подключения (base64url `{v,u,a,c}`) содержит anon key личной
  базы и одноразовый код — это не service key; в чатах и логах его не хранить.
- SQL — `sql/home-pc.sql` (`tools/build_personal_sql.py`, `DbSetupCheck.tables`);
  см. `docs/home-pc.md`.
