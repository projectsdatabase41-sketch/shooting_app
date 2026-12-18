# Распределение сырых данных и файлов: Supabase → ИИ-разметка → SQL → Google Диск (черновик 18.12.2026)

Идея владельца: пользователь пишет/диктует/прикрепляет как есть — всё падает «мусором» в одну строку в Supabase. ИИ (ChatGPT/Kimi через плагин Supabase или встроенный) читает сырые данные и **заполняет ячейки**: куда это относится (`table_name`) и структурированные поля. Как только ячейки заполнены, **алгоритм SQL** переносит данные в нужную таблицу. Файлы и фото тоже сначала попадают в Supabase (чтобы ИИ мог их скачать), ИИ даёт им человеческое имя и папку, а на Google Диск их отправляет **детерминированный алгоритм**, а не ИИ (ИИ может забыть/сгаллюцинировать). Ниже — предлагаемая схема, что и как лучше сделать.

## 1. Слои

```
Телефон (APK/веб)                    Личная база Supabase (проект пользователя)                  Google Диск
─────────────────                    ───────────────────────────────────────────────              ────────────
текст/голос ──► inbox_items ───────►  status='new', raw_text (1:1), transcript
фото/файл   ──► Storage bucket ────►  inbox_files (storage_path, original_name, mime, size, sha256)
                                         │
ИИ (Supabase-плагин) читает сырое ──────►│ UPDATE только ai-полей: target_table, ai_payload jsonb,
                                         │ ai_title (человеческое имя файла), target_folder,
                                         │ ai_confidence, ai_note; status='classified'
                                         ▼
                       ТРИГГЕР inbox_apply() (SQL, security definer):
                         • target_table из белого списка → вызов обработчика (apply_*)
                         • вставка строки в целевую таблицу (owner_id/created_at подставляет триггер)
                         • статус 'applied', applied_row_id; при ошибке 'needs_review' + error
                         • если есть файл → drive_archive_queue: status='pending', folder, name
                                         │
Телефонный воркер архивации ◄───────────┘  (раз в N минут/при запуске/возврате в приложение):
   берёт из drive_archive_queue pending → читает файл (локально или из Storage) →
   GDriveService: ensurePath('Nexus/<папка>') + put(имя) → PATCH: drive_file_id, drive_url,
   status='archived'; удаляет объект из Storage (оригинал теперь на Диске).
   Ошибка/нет Диска → строка остаётся pending/failed, файл хранится на телефоне, повтор позже.
```

## 2. Таблицы (эскиз)

**`inbox_items`** — сырые записи (бардак). Пользовательские поля только пишутся; ИИ правит только `ai_*`.
- `id uuid pk`, `owner_id uuid default auth.uid()`, `created_at timestamptz`, `source text` (`text|voice|photo|file`), `raw_text text`, `transcript text`, `file_id uuid null references inbox_files(id)`, `status text default 'new'` (`new|classified|applied|needs_review|rejected`).
- AI-поля: `target_table text` (whitelist: `nutrition_meals`, `fitness_workouts`, `self_reports`, `health_records`, `notes`, `reminders`, `health_plans`, `test_results`, `nothing`), `ai_payload jsonb` (поля будущей строки), `ai_title text` (для файла: «Оливье с майонезом», «Договор с ООО “Контора”»), `ai_folder text` (папка на Диске из фиксированного списка: `Питание`, `Медкарта/Анализы`, `Тренировки`, `Договоры`, `Документы`, `Разное`), `ai_confidence numeric`, `ai_note text`, `ai_model text`.
- Результат: `applied_at timestamptz`, `applied_row_id uuid`, `error text`.

**`inbox_files`** — файлы (временное хранилище для ИИ + учёт архива).
- `id uuid pk`, `owner_id`, `created_at`, `storage_path text` (bucket `inbox-files`, путь `<owner_id>/<id>.<ext>`), `original_name text`, `mime text`, `size int`, `sha256 text`.
- `ai_title text` (переименовал ИИ), `ai_folder text`, `status text`: `uploaded` → `classified` → `archive_pending` → `archived` (или `archive_failed`, `local_only`).
- `drive_file_id text`, `drive_url text`, `archived_at timestamptz`, `linked_table text`, `linked_row_id uuid`.

**`drive_archive_queue`** (что и куда уходит на Диск) — отдельная таблица, как предложил владелец.
- `id bigserial pk`, `owner_id`, `file_id uuid references inbox_files(id)`, `folder_path text` (например `Nexus/Медкарта/Анализы`), `file_name text`, `status text default 'pending'` (`pending|uploading|archived|failed`), `attempts int default 0`, `next_retry_at timestamptz`, `last_error text`, `drive_file_id text`, `drive_url text`, `created_at`, `archived_at`.
- Заполняется триггером `inbox_apply()` (папка/имя = `ai_folder`/`ai_title`, иначе `original_name`/папка по `target_table`). Телефонный воркер (или Edge Function, см. §5) только исполняет очередь.

**Реестр получателей `inbox_targets`** (таблица-белый список): `table_name pk`, `handler text` (имя функции/или `columns jsonb`), `folder text` (папка Диска по умолчанию). Добавить новую целевую таблицу = добавить строку + обработчик. Это защищает от того, что ИИ напишет в `target_table` что-то несуществующее.

## 3. SQL-распределение (триггер)

`AFTER UPDATE OF status, target_table, ai_payload ON inbox_items WHEN (new.status = 'classified')` → `inbox_apply()`:
1. `target_table` берём из `inbox_targets`; если нет — `needs_review`, `error='unknown target'`.
2. `ai_payload` проверяем: только ключи-колонки целевой таблицы (сверка с `information_schema.columns`), обязательные поля есть, числа/даты приводимы. `owner_id` = `owner_id` строки inbox, `id` = `gen_random_uuid()` (или из payload), `created_at`/`updated_at` = now()/не передаются.
3. Вставка: проще и безопаснее — **отдельные обработчики на цель** (`apply_inbox_nutrition_meals(p_payload jsonb, p_owner uuid) returns uuid`, …), выбор по `handler` из реестра; динамический SQL с `format('%I')` по белому списку колонок — запасной вариант. Обработчик возвращает id вставленной строки.
4. `applied_row_id`, `status='applied'`; если есть `file_id` → строка в `drive_archive_queue` (`pending`), затем `inbox_files.status='archive_pending'` (после архивации воркер ставит `archived` и удаляет объект из Storage).
5. Любая ошибка → `status='needs_review'`, `error` (сырые данные и ответ ИИ не теряются, можно поправить и перезапустить: `status='classified'` снова).

**Права ИИ.** Плагин Supabase ходит от имени пользователя (authenticated). Чтобы ИИ не мог писать в целевые таблицы и не мог испортить сырой текст: `REVOKE UPDATE` на `inbox_items` и выдать `GRANT UPDATE (target_table, ai_payload, ai_title, ai_folder, ai_confidence, ai_note, ai_model, status)` — column-level privileges Postgres; для `inbox_files` ИИ получает `UPDATE (ai_title, ai_folder, status)`; INSERT/DELETE в целевые таблицы у ИИ нет (вставку делает триггер `security definer`). Тогда «галлюцинация» ИИ ограничена: максимум неверная классификация, которую видно в `ai_*` и можно поправить; данные не теряются. Отдельный вариант — отдельная роль/ключ для ИИ (service-роль не давать).

## 4. Файлы: где живут и как выбирают имя

- При добавлении записи с фото/файлом приложение загружает файл в **Supabase Storage** (приватный bucket `inbox-files`) и создаёт `inbox_files` + `inbox_items.file_id`. Только после этого ИИ может скачать файл (Storage API / signed URL) и посмотреть его.
- ИИ возвращает `ai_title` — человеческое имя («Оливье с майонезом», «Договор с ООО “Контора”.pdf») и `ai_folder`. Файл при этом остаётся в Storage до архивации.
- «Ничего не показывать»: при подключённом Google Диске архивация идёт молча, пользователю не показываем очередь.
- **Диск не подключён:** файл остаётся на телефоне (локальная копия — достоверный носитель), `inbox_files.status='local_only'` (или `archive_pending` без попыток); в Supabase — только текст 1:1 и метаданные. Когда Диск подключат — воркер дошлёт накопленное и обновит ссылки.
- **Ошибка Диска:** файл остаётся на телефоне и в Storage (буфер), строка очереди — `failed`/`pending`, `attempts++`, `last_error`; ретраи с backoff при запуске/возврате в приложение; после успеха — `drive_file_id`, `drive_url`, `archived`, объект Storage удаляется (или помечается удалённым), в базе остаётся только текст 1:1 + ссылка на оригинал.
- Альтернативный путь «ещё раз загрузить в Supabase и оттуда распределить файл»: если локальная копия потеряна, воркер берёт объект из Storage и отправляет его на Диск.

## 5. Кто исполняет отправку на Диск

- **Вариант A (рекомендую начать с него): воркер на телефоне.** В приложении уже есть `GDriveService` (Apps Script-мост, токен хранится зашифрованным локально). Воркер раз в несколько минут (и при запуске/возврате в приложение) забирает `drive_archive_queue` где `status in (pending, failed) and next_retry_at<=now`, загружает файл и патчит строки Supabase. Плюсы: не храним Google-токен в базе/облаке, работает офлайн-очередь. Минус: архив идёт, когда телефон с приложением в сети.
- **Вариант B (позже, «чтобы работало без телефона»): Supabase Edge Function + Database Webhook.** Токен Google (refresh token) кладётся в Supabase Vault, Edge Function по webhook `drive_archive_queue INSERT` сама заливает на Диск и патчит строки. Полностью серверный алгоритм, но добавляет секрет Google в облако и требует развёртывания функции.
- В обоих вариантах ИИ не участвует в загрузке на Диск.

## 6. Что это меняет в уже сделанном

- Сейчас (коммит `2827840`) черновики заданий: файл загружается на Диск с телефона, в базе только текст + `drive_file_id`/`drive_url`. По новой схеме: файл сначала в Supabase Storage (чтобы ИИ видел содержимое), ИИ даёт имя/папку, затем воркер (или Edge Function) архивирует на Диск и убирает бинарник из Storage; в базе — текст 1:1 + ссылка. `task_drafts` и `health_inbox` могут быть объединены в общий `inbox_items` (или остаться раздельными, но с общим механизмом `inbox_files` + `drive_archive_queue` + триггер).
- Для `health_inbox` файлы уже сейчас уходят на Диск (`_uploadToDrive` в `lib/screens/health_inbox_screen.dart`) — но ссылка на Диск в базе не сохраняется; новая схема это исправляет.

## 7. Вопросы, которые стоит решить перед реализацией

1. Делаем **одну общую** таблицу `inbox_items` для всех заметок/черновиков (заметки, задания, медданные) или оставляем отдельные (`health_inbox`, `task_drafts`) с общими `inbox_files`/`drive_archive_queue`?
2. Воркер архивации — **вариант A (телефон)** сразу, или сразу **B (Edge Function)**?
3. Файл при подключённом Диске: удалять объект из Supabase Storage после архивации (в базе только текст + ссылка) — согласны? (Иначе Storage будет дублировать Диск.)
4. Если Диск не подключён: файл остаётся только на телефоне (в Supabase Storage не грузим?), или всё же грузим в Storage, чтобы ИИ мог его прочитать, пока Диск не подключён?
5. Кто такой «ИИ» для этих таблиц: только внешний (ChatGPT/Kimi через Supabase-плагин), или встроенный ассистент тоже размечает? (Схема одна и та же — column-level права.)
6. Список папок на Диске и таблиц-получателей — предложенный выше или свой?

## 8. Ответы владельца (18.12.2026) — принятые решения

1. **Целевые базы остаются раздельными** (медданные, физуха, питание, тренировки, заметки…), а «бардак» — единая `inbox_items` — объединяет их **алгоритмом** (триггер + реестр `inbox_targets`). Если ИИ ошибся с таблицей — достаточно исправить `target_table` (и при необходимости `ai_payload`), и строка **переезжает**: триггер удаляет ранее вставленную строку из `applied_table` (по `applied_row_id`) и вставляет в новую целевую таблицу; при той же таблице, но изменённом payload — обновляет строку. Это главный механизм исправления ошибок разметки, без ручного переноса.
   - Служебные поля строки inbox: `applied_table text`, `applied_row_id uuid`, `applied_at timestamptz`, `apply_revision int`. Триггер `AFTER UPDATE OF status, target_table, ai_payload` при `status='classified'` ИЛИ (`applied_row_id IS NOT NULL` и изменились `target_table`/`ai_payload`) выполняет «переезд» (delete old → insert/update new) и снова ставит `applied`. История переездов — в `inbox_apply_log` (кто/когда/откуда/куда), чтобы было видно, что ИИ ошибся и что поправили.
2. **Резерв ключей Google Диска — в базе в зашифрованном виде.** Два взаимозаменяемых исполнителя архивации: телефон (локальный `GDriveService`) и серверный воркер (Edge Function). Токены/URL Apps Script хранятся: локально — как сейчас (SecretBox/DPAPI), и резервная копия в Supabase — в шифрованном хранилище (Supabase Vault / pgsodium, доступ только через security-definer RPC владельцу и Edge Function с service-role; через REST-API с anon/authenticated ciphertext не читается). Если телефон недоступен — архивирует Edge Function по резерву; если воркер/облако — работает телефон. Ключи и ссылки в открытом виде в таблицах не лежат.
3. **После успешной архивации файл из Supabase Storage удаляется.** В базе остаются обработанные текстовые данные (1:1) и ссылка на исходник (`drive_file_id`, `drive_url`) — для ИИ и алгоритмов.
4. **Диск не подключён:** файл всё равно загружается в Supabase (иначе ИИ его не увидит), ИИ его размечает; после этого файл при синхронизации **возвращается на устройство** (скачивается из Storage в локальное хранилище, проверка sha256) и удаляется из Storage. Файл не удаляется никогда — он только **перемещается**: либо на Google Диск, либо обратно на смартфон. Состояния `inbox_files.status`: `uploaded` → `classified` → `archive_pending` → `archived` (на Диске) / `on_device` (возвращён на устройство) / `failed` (ретрай). У очереди `drive_archive_queue` появилось поле `destination text` (`drive` | `device`): заполняется триггером по флагу подключённого Диска у владельца (`integration_status.drive_connected`), при ошибке Диска — ретраи, при отключённом — `device`.
5. **Размечать может и внешний ИИ (ChatGPT/Kimi через плагин), и встроенный ассистент** — оба пишут разметку **в Supabase** в одни и те же поля `inbox_items` (`target_table`, `ai_payload`, `ai_title`, `ai_folder`, …) и ставят `status='classified'`; дальше работает один и тот же SQL-алгоритм. У встроенного ассистента тот же путь: он не вставляет строки в целевые таблицы напрямую, а заполняет inbox-строку (через `SupabaseAuthService.rest` под владельцем).
6. **Структура папок на Google Диске** (внутри существующей папки `Nexus`, где лежит история чатов мессенджера): `Nexus/<Пространство>/<Папка данных>/…`. Пространства добавляются — добавляется папка. Предлагаемая раскладка:
   - `Nexus/Здоровье/Медкарта/` — документы и фото медкарты (анализы, выписки, снимки);
   - `Nexus/Здоровье/Физупражнения/` — файлы по тренировкам/нагрузке;
   - `Nexus/Здоровье/Питание/` — фото/документы еды;
   - `Nexus/Здоровье/Планы и тесты/`;
   - `Nexus/Стрельба/Задания/` — черновики и материалы заданий (то, что раньше шло в `Nexus/Задания/Оригиналы`);
   - `Nexus/Стрельба/Тренировки/`, `Nexus/Стрельба/Мишени/`;
   - `Nexus/Заметки/`, `Nexus/Документы/`, `Nexus/Разное/`.
   `ai_folder` у ИИ — значение из фиксированного словаря (`health.medical`, `health.fitness`, `health.nutrition`, `health.plans`, `shooting.tasks`, `shooting.trainings`, `notes`, `docs`, `other`), а полный путь `Nexus/...` собирает триггер/воркер по словарю `drive_folders` (таблица «что куда уходит»). Так ИИ не выбирает произвольные пути и не ломает структуру; новые пространства = новая строка в словаре.

## 9. Статус реализации

**Сделано (18.12.2026, утро):**
- `docs/sql/2026-12-18-data-distribution.sql` — SQL-ядро: таблицы `inbox_items`, `inbox_files`, `drive_archive_queue`, `inbox_targets`, `drive_folders`, `inbox_apply_log`, `integration_status`; RLS/гранты; приватный bucket `inbox-files` + политики Storage; триггер `inbox_apply()`; инструкции в `table_docs` (`inbox_items`, `inbox_files`, `drive_archive_queue`, `inbox_targets`, `drive_folders`).
- Скрипт применён в личной базе владельца (`BS-SHOOTING_desktop`): проверка вернула 7/7 объектов `present = true`.
- Smoke-тест триггера в SQL Editor: строка `inbox_items` разметена на `nutrition_meals` → `status='applied'`, строка появилась в `nutrition_meals`; затем у применённой строки изменены `target_table='fitness_workouts'` и `ai_payload` → строка **переехала**: старая запись в `nutrition_meals` удалена (0), новая в `fitness_workouts` создана (1), в `inbox_apply_log` — 1 запись о переезде, `apply_revision=2`, `applied_table='fitness_workouts'`. Тестовые строки после проверки удалены.
- По пути исправлено: сравнение `id` при удалении старой строки — `id::text = $1::text` (id целевых таблиц бывает `text`, а в журнале `uuid`); INSERT в SQL Editor без JWT требует явного `owner_id` (в приложении его подставит `auth.uid()` по умолчанию).

**Дальше (план):** телефонный воркер архивации (Storage → Google Диск / возврат на устройство, ретраи, статусы; `integration_status.drive_connected`); перевод `health_inbox` и `task_drafts` на общий inbox (ИИ размечает в Supabase); зашифрованный резерв ключей Google + Edge Function; финалы (`finals_shots`, результаты участников, имена помощников/судей, очистка только данных подключения, защита от двойной публикации); отзывы 22; позже — SQL-вычисления внутри таблиц результатов (суммы/средние/максимумы/линии прогресса). 

**Сделано (18.12.2026, день):**
- `lib/services/inbox_service.dart`: `InboxService` (upload файла в Supabase Storage bucket `inbox-files` + строка `inbox_files`; `addItem` — сырая строка `inbox_items`; `classify` — заполнение ai-полей и `status='classified'`; скачивание/удаление объекта Storage) и `InboxArchiveWorker` — телефонный воркер очереди `drive_archive_queue`: обновляет `integration_status.drive_connected`; для `destination='drive'` загружает файл на Google Диск (`GDriveService.ensurePath(folder_path)` + `put(file_name)`), для `device` (Диск не подключён) скачивает файл из Storage обратно в `Documents/Nexus/Inbox` с проверкой sha256; после успеха патчит очередь и `inbox_files` (`archived` / `on_device`, `drive_file_id`, `drive_url`, `archived_at`), удаляет объект Storage; при ошибке — `failed`, `attempts`, `next_retry_at` (backoff до 60 мин), `last_error`. Вызывается из `main.dart` при запуске/возврате в приложение (и может зваться после сохранения файла).
- Дальше: подключить `InboxService` к экранам (health_inbox, task_drafts, фото/файлы), затем резерв ключей + Edge Function, финалы, отзывы 22.

**Сделано (18.12.2026, день, раунд 2):**
- Экран «Неразобранные записи» (`lib/screens/health_inbox_screen.dart`): при добавлении записи сырьё теперь уходит в новый единый inbox — `InboxService.addItem` (`inbox_items`: raw_text, transcript, source, status='new'), а файл/фото предварительно загружается в Supabase Storage (`inbox_files`, bucket `inbox-files`); голосовые записи (source='voice') в архив не отдаются — их текст уже в `transcript`. Старая прямая загрузка на Google Диск из этого экрана убрана: файл теперь перемещает воркер по очереди `drive_archive_queue` (Диск или обратно на устройство). Ошибка отправки в новый inbox показывается в снекбаре («сохранена на устройстве, но не отправлена в базу»).
- `InboxArchiveWorker.start(db)` — запуск при старте/возврате в приложение + периодический проход каждые 3 минуты, пока приложение открыто (чтобы файл, размеченный ИИ, уехал без перезапуска).

**Сделано (18.12.2026, раунд 4):** черновики заданий переведены на общий inbox.
- `inbox_targets`: добавлена цель `task_drafts` (папка `shooting.tasks` → `Nexus/Стрельба/Задания`); в `table_docs.task_drafts` дописано, как создать черновик через `inbox_items` (`target_table='task_drafts'`, `ai_payload` с `text`/`transcript`/`file_name`/`audio_ms`). SQL перезапущен в базе владельца (7/7 объектов, `present=true`).
- Приложение (`athlete_tasks_screen._addDraft`): новый черновик с файлом/фото загружает его в Supabase Storage (`InboxService.uploadFileToStorage`), создаёт сырую строку `inbox_items` (`addItem`), сразу размечает её `classify(targetTable:'task_drafts', ai_payload {...}, ai_folder:'shooting.tasks', ai_model:'app')` → SQL-триггер вставляет строку в `task_drafts` и ставит файл в `drive_archive_queue`; приложение забирает созданный черновик в локальный кэш (`TaskDraftsSync.pull`), запускает воркер. Прямая загрузка на Диск из черновика убрана (файл перемещает воркер: на Диск или обратно на устройство). Без подключённой личной базы черновик остаётся локально. При ошибке отправки — локальное сохранение и сообщение.

**Сделано (18.12.2026, раунд 5): зашифрованный резерв ключей Google + серверный воркер.**
- `docs/sql/2026-12-18-integration-secrets.sql` (применён в базе владельца): таблицы `integration_secrets` (owner_id, kind, ciphertext bytea; RLS + `revoke all` — прямого доступа по REST нет) и служебная `integration_secret_keys` (симметричный ключ, тоже без доступа по API); функции `save_integration_secret(kind, jsonb)` / `get_integration_secret(kind)` / `delete_integration_secret(kind)` (только свой резерв, authenticated) и `get_integration_secret_service(owner, kind)` (только service_role) — шифрование/расшифровка `pgp_sym_encrypt/pgp_sym_decrypt` внутри базы.
- Приложение: `IntegrationSecretService` — `backupDrive()` (вызывается после успешного подключения Google Диска в `gdrive_screen._connect`), `forgetDrive()` (при отключении Диска), `restoreDriveIfMissing()` (при запуске приложения: если локально ключей Диска нет — восстановить из зашифрованного резерва). Локальная копия остаётся как раньше (SecretBox/DPAPI). Так телефонный воркер и серверный взаимозаменяемы.
- `supabase/functions/inbox-archive/index.ts` + `README.md` — серверный (Edge Function, Deno) исполнитель `drive_archive_queue` для `destination='drive'`: читает резерв ключей через service-role RPC, скачивает файл из Storage, загружает через мост Apps Script (`ensurePath`/`put`), патчит очередь и `inbox_files`, удаляет объект Storage; ошибки → `failed`/`attempts`/`next_retry_at`/`last_error`. Защита вызова заголовком `x-cron-secret` (или service-role Bearer). Инструкция деплоя и примера `pg_cron + pg_net` — в README. **Не задеплоено** (нужен Supabase access token/CLI — нет в этой среде); файл готов к `supabase functions deploy inbox-archive`.

**Сделано (18.12.2026, раунд 16): Edge Function задеплоена и работает по расписанию.**
- `inbox-archive` задеплоена через Supabase Dashboard (Edge Functions → Editor) в личный проект `fiwpmxfonmyadatggtuj`; добавлен секрет `CRON_SECRET` (Edge Function Secrets).
- Ручной вызов с `apikey`/`Authorization: Bearer <publishable key>` и `x-cron-secret` → `200 {"ok":true,"processed":0,"checked":0}`.
- В личной базе: `pg_cron` + `pg_net`, задача `nexus-inbox-archive` каждые 3 минуты, `net.http_post(... timeout_milliseconds := 30000)`. Без таймаута холодный старт не укладывался в 5 с (в `net._http_response` — `Timeout of 5000 ms reached`). После правки: последний ответ `status_code=200`, `timed_out=false`, `error_msg=NULL` (успешных ответов ≥2). Проверка личной/публичной базы разведена: в личной 13/13 личных объектов и 0 публичных, в публичной 4/4 публичных и 0 личных.

**Сделано (18.12.2026, раунд 17): встроенный ИИ размечает через общий inbox.**
- `health_inbox_screen._apply`: после подтверждения предложения встроенного ИИ (fitness_workout / nutrition_meal / self_report) приложение вызывает `_classifyViaInbox` → `InboxService.classify(inboxId, targetTable, ai_payload, model:'app-ai', confidence)` — пишет те же ai-поля строки `inbox_items` в Supabase, что и внешний ИИ; строку в целевую таблицу переносит SQL-триггер, затем `PersonalHealthSync.pull()` забирает её в локальные таблицы. Путь единый с внешним ИИ (один алгоритм). Если строки inbox нет/база не подключена/ошибка — fallback на прежний локальный путь (локальная запись + очередь PersonalHealthSync).

**Проверено (18.12.2026, раунд 18): SQL-триггер и файловая очередь на тестовой строке (потом удалена).**
- Создана временная `inbox_files` (original_name `IMG_0001.jpg`, ai_title «Овсянка с ягодами», ai_folder `health.nutrition`) и строка `inbox_items` с `file_id`, размечена в `nutrition_meals` → `status=applied`, `applied_table=nutrition_meals`; в `drive_archive_queue` появилась строка: `destination='device'` (Диск не подключён), `folder_path='Nexus/Здоровье/Питание'`, `file_name='Овсянка с ягодами'`, `status='pending'`; `inbox_files.status='archive_pending'`.
- Включили `integration_status.drive_connected=true` и повторно поставили `status='classified'` → та же строка очереди (on conflict) переключилась на `destination='drive'` с тем же folder_path и file_name — маршрут «Диск/устройство» управляется флагом подключённого Диска.
- Временные строки удалены; контрольный запрос: items_left=0, files_left=0, queue_left=0, meals_left=0.
