-- local_schema.sql — локальная БД sqlite3 (LocalDbService).
-- Задача 1.3 dev-task-spec.md. Идемпотентно: IF NOT EXISTS везде,
-- повторный накат на уже существующую БД не падает.

CREATE TABLE IF NOT EXISTS project_settings (
  id                  INTEGER PRIMARY KEY CHECK (id = 1), -- одна строка
  is_athlete          INTEGER NOT NULL DEFAULT 1,
  is_coach            INTEGER NOT NULL DEFAULT 0,
  work_mode           TEXT NOT NULL DEFAULT 'athlete' CHECK (work_mode IN ('athlete','coach')),
  storage_keep_count  INTEGER NOT NULL DEFAULT 200,
  supabase_url        TEXT,
  supabase_anon_key   TEXT,
  connected_email     TEXT,
  -- Сессия Supabase Auth личной базы. Токены лежат здесь, а не в
  -- памяти: иначе каждый запуск приложения требовал бы пароль, а
  -- пользователь просил обратного — вход один раз.
  auth_user_id        TEXT,
  auth_access_token   TEXT,
  auth_refresh_token  TEXT,
  auth_expires_at     TEXT,
  -- Подключение ТРЕНЕРА к базе спортсмена — отдельно от supabase_url/
  -- supabase_anon_key выше (собственная база этого устройства).
  coach_supabase_url       TEXT,
  coach_supabase_anon_key  TEXT,
  coach_share_token        TEXT
);

CREATE TABLE IF NOT EXISTS target_faces (
  code                  TEXT PRIMARY KEY,
  name                  TEXT NOT NULL,
  distance_m            REAL NOT NULL,
  caliber_mm            REAL NOT NULL,
  bullseye_diameter_mm  REAL NOT NULL,
  blank_size_mm         REAL
);

CREATE TABLE IF NOT EXISTS exercises (
  id               TEXT PRIMARY KEY,
  code             TEXT NOT NULL,
  name             TEXT NOT NULL,
  target_face_code TEXT NOT NULL REFERENCES target_faces(code),
  total_shots      INTEGER NOT NULL,
  series_size      INTEGER NOT NULL,
  gender           TEXT NOT NULL DEFAULT 'mixed' CHECK (gender IN ('male','female','mixed')),
  created_at       TEXT NOT NULL DEFAULT (datetime('now')),
  -- Мягкое удаление: упражнение уходит из выбора при создании
  -- тренировки, но остаётся в базе, чтобы прошлые тренировки не
  -- потеряли название. Прямое удаление строки невозможно —
  -- training_sessions.exercise_id ссылается на неё.
  deleted_at       TEXT,
  -- Описание серий: JSON-массив {name, shot_count, time_limit_s,
  -- counts}. Пусто — упражнение старого вида, все серии одинаковы.
  series           TEXT,
  -- Время последней правки. Нужно синхронизации: при расхождении
  -- выигрывает более поздняя запись.
  updated_at       TEXT,
  -- Упражнение, по которому считают сложность ботов в финале (решение
  -- владельца 10.12). Отмечается эмблемой у упражнения: считается, что
  -- стрельба в нём идёт по правилам (изготовка, дистанция, калибр,
  -- экипировка), поэтому по её результатам можно настраивать ботов.
  -- Самодельные упражнения вроде «стрельба на одной ноге» не отмечаются.
  calc_for_bots    INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS training_sessions (
  id                TEXT PRIMARY KEY,
  exercise_id       TEXT NOT NULL REFERENCES exercises(id),
  target_face_code  TEXT NOT NULL REFERENCES target_faces(code),
  status            TEXT NOT NULL DEFAULT 'notStarted'
                     CHECK (status IN ('notStarted','running','paused','finished')),
  started_at        TEXT,
  finished_at       TEXT,
  pause_intervals   TEXT NOT NULL DEFAULT '[]', -- JSON [{paused_at, resumed_at}]
  synced_to_cloud   INTEGER NOT NULL DEFAULT 0,
  created_at        TEXT NOT NULL DEFAULT (datetime('now')),
  -- Показатели, которых нет в колонках: из SCATT сюда уезжают скорость,
  -- стабильность прицеливания, темп, настройки прибора. JSON-строка.
  -- В интерфейсе не показывается — это материал для ассистента.
  extra             TEXT,
  updated_at        TEXT,
  -- Пометка на удаление (пункт 6 списка правок): тренировка, уже
  -- отправленная в облако, пропадает из приложения сразу, но строка
  -- остаётся до тех пор, пока синхронизация не подтвердит удаление
  -- облачной копии — иначе следующий pull привёз бы её обратно.
  pending_delete    INTEGER NOT NULL DEFAULT 0,
  -- Удалена только с этого телефона (пункт списка правок: "удаление
  -- двойное") — облачная копия остаётся, поэтому строка не должна
  -- попасть ни в _loadSessions (скрыта), ни в pushDeletions (её не
  -- нужно стирать в облаке).
  local_hidden      INTEGER NOT NULL DEFAULT 0
);

-- Список спортсменов, подключённых тренером (мульти-спортсменский
-- режим — решение пользователя: было одно сохранённое подключение на
-- всё приложение, стало несколько, как со списком упражнений).
-- Активное подключение по-прежнему копируется в project_settings.coach_*
-- (CoachAccessService.selectAthlete) — весь остальной код тренера
-- (CoachDiaryScreen и её RPC) продолжает работать без изменений.
CREATE TABLE IF NOT EXISTS coach_athletes (
  id                  TEXT PRIMARY KEY,
  name                TEXT NOT NULL,
  supabase_url        TEXT NOT NULL,
  supabase_anon_key   TEXT NOT NULL,
  share_token         TEXT NOT NULL,
  sort_order          INTEGER NOT NULL DEFAULT 0,
  created_at          TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Какая колонка в подключённой таблице базы знаний содержит основной
-- текст — определяется один раз (см.
-- lib/services/knowledge_column_discovery.dart: пробуем строку из
-- таблицы, отдаём список колонок ИИ, он выбирает) и кешируется здесь,
-- а не переспрашивается на каждый поиск. Запись стирается при удалении
-- таблицы из подключённых — при повторном подключении таблицы с тем же
-- именем колонки перепроверяются заново, а не берутся на веру.
CREATE TABLE IF NOT EXISTS ai_knowledge_columns (
  table_name      TEXT PRIMARY KEY,
  content_column  TEXT NOT NULL,
  all_columns     TEXT NOT NULL,
  discovered_at   TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Публичный чат между пользователями приложения (разные личные базы,
-- сообщения транзитом через отдельный общий проект — см.
-- lib/services/chat_settings.dart). История и контакты живут ТОЛЬКО на
-- устройстве, сервер их не хранит дольше доставки.
CREATE TABLE IF NOT EXISTS chat_contacts (
  id             TEXT PRIMARY KEY,
  nickname       TEXT NOT NULL,
  chat_code      TEXT NOT NULL,
  avatar_base64  TEXT,
  about          TEXT NOT NULL DEFAULT '',
  kind           TEXT NOT NULL DEFAULT 'person',
  group_json     TEXT,
  added_at       TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS chat_local_messages (
  id                  TEXT PRIMARY KEY,
  client_message_id   TEXT NOT NULL,
  contact_id          TEXT NOT NULL REFERENCES chat_contacts(id) ON DELETE CASCADE,
  direction           TEXT NOT NULL CHECK (direction IN ('outgoing','incoming')),
  text                TEXT,
  status              TEXT NOT NULL DEFAULT 'sending' CHECK (status IN ('sending','sent','delivered','error')),
  -- Только для входящих: открыл ли получатель ветку с этим сообщением
  -- после его получения — сервер уже ничего не хранит к этому моменту
  -- (см. ChatSyncService.pollIncoming), это чисто локальная отметка "непрочитано".
  seen                INTEGER NOT NULL DEFAULT 0,
  -- Вложения (фото/видео/файл/голосовое) — тот же принцип "только
  -- транзит", что у текста: сервер хранит сам файл (Storage) до
  -- получения, а локально он остаётся ЦЕЛИКОМ, как base64 — тот же
  -- приём, что уже применён для аватара (AvatarUtils), только без
  -- ограничения на размер: локальная база не пытается его сжать,
  -- сжатие уже произошло на отправке.
  msg_type            TEXT NOT NULL DEFAULT 'text' CHECK (msg_type IN ('text','image','video','audio','file','call')),
  attachment_base64   TEXT,
  attachment_name     TEXT,
  attachment_mime     TEXT,
  attachment_size     INTEGER,
  -- Большие вложения (свыше лимита Storage, см. ChatMediaUtils.maxAttachmentBytes)
  -- идут не через attachment_base64, а через отдельный Google Drive
  -- (см. ChatDriveService) — drive_file_id заполнен, пока файл ещё не
  -- скачан получателем (или ждёт подтверждения у отправителя).
  -- attachment_local_path — путь к уже скачанному файлу НА УСТРОЙСТВЕ
  -- (не base64: 5ГБ строкой в SQLite не кладут).
  drive_file_id       TEXT,
  attachment_local_path TEXT,
  -- Правка текста задним числом — правится локально сразу и рассылается
  -- собеседнику отдельным "edit"-сигналом (см. sql/chat-schema.sql),
  -- который применяется к уже сохранённой строке, а не создаёт новую.
  edited              INTEGER NOT NULL DEFAULT 0,
  -- Ответ на сообщение (свайп по пузырю) — храним и id оригинала (чтобы
  -- при тапе можно было бы прыгнуть к нему в будущем), и короткий текст
  -- превью на случай, если оригинал уже не найдётся локально.
  reply_to_client_message_id TEXT,
  reply_to_preview    TEXT,
  -- Разрешил ли ОТПРАВИТЕЛЬ скачивание этого вложения — его собственная
  -- настройка (ChatPreferences.photoDownloadMode), переданная вместе с
  -- сообщением на отправке, а не настройка получателя. По умолчанию 1:
  -- свои же вложения (direction='outgoing') всегда можно переслать себе,
  -- да и старые строки до этой колонки не должны внезапно потерять кнопку.
  download_allowed    INTEGER NOT NULL DEFAULT 1,
  -- Только для msg_type='call' — что стало с вызовом: NULL, пока
  -- собеседник никак не отреагировал, 'acknowledged', когда тренер
  -- нажал "Иду" (спортсмен видит, что его заметили), 'cancelled',
  -- когда сам спортсмен отменил вызов (помощь больше не нужна) — и
  -- своя копия, и копия у тренера помечаются одинаково через тот же
  -- сигнальный механизм, что у edit/delete (см. ChatSyncService).
  call_status         TEXT CHECK (call_status IN ('acknowledged','cancelled')),
  -- Только входящие в группе: кто написал.
  sender_id           TEXT,
  -- Своё: собеседник прочитал. Входящее: «прочитано» уже отправлено.
  peer_read           INTEGER NOT NULL DEFAULT 0,
  read_reported       INTEGER NOT NULL DEFAULT 0,
  created_at          TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_chat_local_messages_contact ON chat_local_messages(contact_id);

-- Реакции (смайлики) на сообщения: не больше одной от человека на сообщение.
CREATE TABLE IF NOT EXISTS chat_reactions (
  client_message_id TEXT NOT NULL,
  user_id           TEXT NOT NULL,
  emoji             TEXT NOT NULL,
  PRIMARY KEY (client_message_id, user_id)
);

-- Вложения, которые пользователь уже сохранил в папку Nexus (кнопка «Загрузить»
-- показывается один раз).
CREATE TABLE IF NOT EXISTS chat_saved_attachments (
  client_message_id TEXT PRIMARY KEY
);

-- Финалы по правилам ISSF: сохранённый ход (выстрелы, паузы, места).
CREATE TABLE IF NOT EXISTS finals_runs (
  id           TEXT PRIMARY KEY,
  format_id    TEXT NOT NULL,
  finished_at  TEXT NOT NULL,
  user_place   INTEGER,
  user_total   REAL NOT NULL DEFAULT 0,
  json         TEXT NOT NULL
);



-- Кэш последней загруженной ленты общего чата — сам общий чат хранится
-- на сервере (chat_global_messages), но экран раньше перечитывал его
-- заново при КАЖДОМ открытии, показывая пустой экран с крутилкой на
-- время запроса. Тут — снимок последнего успешного fetchRecent(),
-- полностью перезаписывается им же (не инкрементальный кэш): экран
-- сперва рисует то, что здесь лежит, мгновенно, и обновляет в фоне.
CREATE TABLE IF NOT EXISTS chat_global_cache (
  id                    TEXT PRIMARY KEY,
  sender_id             TEXT NOT NULL,
  text                  TEXT,
  attachment_path       TEXT,
  attachment_name       TEXT,
  attachment_mime       TEXT,
  attachment_size       INTEGER,
  reply_to_id           TEXT,
  reply_to_preview      TEXT,
  sender_nickname       TEXT,
  sender_avatar_base64  TEXT,
  -- Разрешил ли отправитель скачивание — то же поле, что у личного чата
  -- (см. chat_local_messages.download_allowed), приезжает вместе со
  -- строкой из chat_global_messages.
  download_allowed      INTEGER NOT NULL DEFAULT 1,
  -- График в сообщении (кнопка "AI") — тот же ```chart JSON, что и
  -- в чате с ассистентом (см. AiService.splitChart/AiChartView).
  chart_json            TEXT,
  created_at            TEXT NOT NULL
);

-- Дневник тренера (раздел 8 ТЗ): темы + заметки, живёт только на
-- устройстве тренера (не привязан ни к одному спортсмену). Содержимое —
-- обычный текст плюс необязательный блок графика/таблицы, тем же
-- форматом, что и ```chart в чате с ассистентом — переиспользуем
-- AiChartView для отрисовки вместо отдельного markdown-рендерера.
CREATE TABLE IF NOT EXISTS coach_notes (
  id          TEXT PRIMARY KEY,
  topic       TEXT NOT NULL,
  content     TEXT NOT NULL,
  chart_json  TEXT,
  created_at  TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Плитки сторонних сервисов (раздел настроек "Сервисы") — пользователь
-- сам описывает подключение (ссылка / cURL / JSON, см.
-- ServiceConnectionParser), получаются одни и те же поля ниже.
-- headers хранятся JSON-строкой — сама таблица key-value для заголовков
-- ради обычно одной-двух записей избыточна.
CREATE TABLE IF NOT EXISTS custom_services (
  id          TEXT PRIMARY KEY,
  name        TEXT NOT NULL,
  icon_name   TEXT NOT NULL DEFAULT 'link',
  url         TEXT NOT NULL,
  method      TEXT NOT NULL DEFAULT 'GET',
  headers_json TEXT,
  body        TEXT,
  display_spec TEXT,
  created_at  TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS shots (
  id                  TEXT PRIMARY KEY,
  session_id          TEXT NOT NULL REFERENCES training_sessions(id) ON DELETE CASCADE,
  shot_number         INTEGER NOT NULL,
  series_no           INTEGER NOT NULL,
  x_mm                REAL NOT NULL,
  y_mm                REAL NOT NULL,
  score                REAL NOT NULL,
  time                TEXT NOT NULL,
  is_favorite         INTEGER NOT NULL DEFAULT 0,
  is_manually_edited  INTEGER NOT NULL DEFAULT 0,
  is_trashed          INTEGER NOT NULL DEFAULT 0, -- корзина текущей тренировки (B.5)
  -- Показатели выстрела из внешних приборов (время прицеливания,
  -- удержание, скорость). JSON-строка, приложением не толкуется.
  extra               TEXT,
  -- Идёт ли выстрел в зачёт. Пристрелка пишется и видна на мишени, но
  -- в сумму и статистику не входит. Флаг на ВЫСТРЕЛЕ, а не только в
  -- описании упражнения: шаблон могут потом поменять, а уже отстрелянная
  -- тренировка должна остаться такой, какой была.
  counts              INTEGER NOT NULL DEFAULT 1,
  updated_at          TEXT
);

CREATE INDEX IF NOT EXISTS idx_shots_session ON shots(session_id);

-- 'coach' — отдельный от 'session' уровень: страница "Тренер" читает и
-- пишет ИМЕННО его, без фильтра по автору. Раньше страница фильтровала
-- 'session' по author_role=coach, и сообщение спортсмена, отправленное
-- прямо оттуда, тут же пропадало из вида (не от того автора) и
-- всплывало в общей ленте "Заметки" — при том, что задумывался
-- двусторонний чат.
CREATE TABLE IF NOT EXISTS comments (
  id           TEXT PRIMARY KEY,
  session_id   TEXT NOT NULL REFERENCES training_sessions(id) ON DELETE CASCADE,
  level        TEXT NOT NULL CHECK (level IN ('shot','series','session','coach')),
  shot_id      TEXT REFERENCES shots(id) ON DELETE CASCADE,
  series_no    INTEGER,
  author_role  TEXT NOT NULL CHECK (author_role IN ('athlete','coach')),
  text         TEXT NOT NULL,
  created_at   TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_comments_session ON comments(session_id);
CREATE INDEX IF NOT EXISTS idx_comments_shot ON comments(shot_id);

-- Заметки — самостоятельный дневник, не привязанный к тренировке.
-- Имя с приставкой training_ — чтобы совпадать с облачной схемой, где
-- простое «notes» слишком легко сталкивается с чужой таблицей.
-- Тема придумывается ассистентом при сохранении, но остаётся обычным
-- редактируемым текстом. Удаление двухступенчатое: сначала корзина,
-- очистка корзины удаляет строку насовсем.
CREATE TABLE IF NOT EXISTS training_notes (
  id           TEXT PRIMARY KEY,
  topic        TEXT NOT NULL DEFAULT '',
  body         TEXT NOT NULL DEFAULT '',
  is_favorite  INTEGER NOT NULL DEFAULT 0,
  is_trashed   INTEGER NOT NULL DEFAULT 0,
  trashed_at   TEXT,
  created_at   TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at   TEXT
);

CREATE INDEX IF NOT EXISTS idx_training_notes_trashed ON training_notes(is_trashed);

CREATE TABLE IF NOT EXISTS share_grants (
  id            TEXT PRIMARY KEY,
  token_hash    TEXT NOT NULL,
  athlete_label TEXT NOT NULL DEFAULT '',
  created_at    TEXT NOT NULL DEFAULT (datetime('now')),
  revoked_at    TEXT
);

-- color_prefs — ЧИСТО ЛОКАЛЬНАЯ таблица (часть A.2 логики-спека), не
-- входит в sql/schema.sql (Supabase) и не синхронизируется в облако.
CREATE TABLE IF NOT EXISTS color_prefs (
  key  TEXT PRIMARY KEY,
  hex  TEXT NOT NULL -- формат #RRGGBB или #AARRGGBB
);

-- Мини-приложения (HTML из строки `miniapps` личной базы Supabase):
-- локальная установленная копия — код для офлайна + последняя известная
-- ячейка data её же строки. Обновление кода не трогает data/rev.
CREATE TABLE IF NOT EXISTS miniapps_installed (
  id           TEXT PRIMARY KEY,
  title        TEXT NOT NULL DEFAULT '',
  icon         TEXT NOT NULL DEFAULT '',
  version      INTEGER NOT NULL DEFAULT 1,
  updated_at   TEXT NOT NULL DEFAULT '',
  code_hash    TEXT NOT NULL DEFAULT '',
  code         TEXT NOT NULL DEFAULT '',
  permissions  TEXT NOT NULL DEFAULT '{}',
  data         TEXT NOT NULL DEFAULT '{}',
  rev          INTEGER NOT NULL DEFAULT 1,
  pending      INTEGER NOT NULL DEFAULT 0,
  installed_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Справочник мишеней — сидируется один раз при первом запуске
-- (см. LocalDbService.seedTargetFaces), приложение стартует иначе
-- полностью пустым (раздел 10 ТЗ: без демо-тренировок и упражнений).
INSERT OR IGNORE INTO target_faces (code, name, distance_m, caliber_mm, bullseye_diameter_mm, blank_size_mm) VALUES
  ('rifle_10m', '№ 8, пневматическая винтовка 10 м', 10, 4.5, 30.5, 80),
  ('pistol_10m', '№ 9, пневматический пистолет 10 м', 10, 4.5, 59.5, 170),
  ('rifle_50m', '№ 7, малокалиберная винтовка 50 м', 50, 5.6, 112.4, 250),
  ('pistol_25m', '№ 4, пистолет 25 м', 25, 5.6, 200, 550);

-- Правка чисел в уже созданных базах: INSERT OR IGNORE существующие
-- строки не трогает, а в первых версиях сюда попали неверные значения
-- (бланк № 8 — 170 вместо 80, яблоко пистолетной — 26.5 вместо 59.5,
-- мишень 50 м была подписана «№ 12» вместо «№ 7»). На расчёты это не
-- влияет — геометрия живёт в константах TargetFace, — но справочник,
-- который врёт, однажды кто-нибудь прочитает.
UPDATE target_faces SET name = '№ 8, пневматическая винтовка 10 м', bullseye_diameter_mm = 30.5, blank_size_mm = 80
  WHERE code = 'rifle_10m';

UPDATE target_faces SET name = '№ 9, пневматический пистолет 10 м', bullseye_diameter_mm = 59.5, blank_size_mm = 170
  WHERE code = 'pistol_10m';

UPDATE target_faces SET name = '№ 7, малокалиберная винтовка 50 м'
  WHERE code = 'rifle_50m';

-- Дневник нагрузки (модуль fitness). Новые таблицы добавлены после первого
-- релиза — на уже существующих базах CREATE TABLE IF NOT EXISTS доедет
-- при следующем запуске, поэтому схемы здесь, а не только в embedded-копии.
CREATE TABLE IF NOT EXISTS fitness_workouts (
  id          TEXT PRIMARY KEY,
  occurred_at TEXT NOT NULL,
  title       TEXT NOT NULL,
  sets        INTEGER NOT NULL DEFAULT 0,
  reps        INTEGER NOT NULL DEFAULT 0,
  weight_kg   REAL NOT NULL DEFAULT 0,
  rpe         REAL,
  note        TEXT NOT NULL DEFAULT '',
  updated_at  TEXT,
  activity    TEXT NOT NULL DEFAULT 'strength',
  duration_min INTEGER,
  deleted_at   TEXT
);

CREATE INDEX IF NOT EXISTS idx_fitness_workouts_time
  ON fitness_workouts(occurred_at);

-- Дневник питания (модуль nutrition).
CREATE TABLE IF NOT EXISTS nutrition_meals (
  id           TEXT PRIMARY KEY,
  occurred_at  TEXT NOT NULL,
  description  TEXT NOT NULL,
  grams        REAL NOT NULL DEFAULT 0,
  kcal         REAL NOT NULL DEFAULT 0,
  protein_g    REAL NOT NULL DEFAULT 0,
  fat_g        REAL NOT NULL DEFAULT 0,
  carbs_g      REAL NOT NULL DEFAULT 0,
  confidence   REAL NOT NULL DEFAULT 0,
  source       TEXT NOT NULL DEFAULT 'manual',
  updated_at   TEXT,
  deleted_at   TEXT
);

CREATE INDEX IF NOT EXISTS idx_nutrition_meals_time
  ON nutrition_meals(occurred_at);

-- Медкарта (модуль medical). Только устройство, без синхронизации.
CREATE TABLE IF NOT EXISTS health_records (
  id          TEXT PRIMARY KEY,
  occurred_at TEXT NOT NULL,
  discipline  TEXT NOT NULL DEFAULT 'other',
  kind        TEXT NOT NULL DEFAULT 'complaint',
  title       TEXT NOT NULL,
  note        TEXT NOT NULL DEFAULT '',
  source      TEXT NOT NULL DEFAULT 'owner',
  icd10       TEXT,
  sys         INTEGER,
  dia         INTEGER,
  pulse       INTEGER,
  dose        TEXT,
  frequency   TEXT,
  days        INTEGER
);

CREATE INDEX IF NOT EXISTS idx_health_records_time
  ON health_records(occurred_at);
CREATE INDEX IF NOT EXISTS idx_health_records_discipline
  ON health_records(discipline, occurred_at);

-- Шаблоны тренировок (модуль fitness): название, тип нагрузки и список
-- упражнений. Создаёт пользователь; библиотеки из интернета не подключаем.
CREATE TABLE IF NOT EXISTS fitness_templates (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL,
  activity   TEXT NOT NULL DEFAULT 'strength',
  exercises  TEXT NOT NULL DEFAULT '[]',
  created_at TEXT NOT NULL
);

-- Блюда для быстрого ввода питания: КБЖУ на 100 г и типичная порция.
CREATE TABLE IF NOT EXISTS nutrition_dishes (
  id                TEXT PRIMARY KEY,
  name              TEXT NOT NULL,
  kcal_per_100g     REAL NOT NULL DEFAULT 0,
  protein_per_100g  REAL NOT NULL DEFAULT 0,
  fat_per_100g      REAL NOT NULL DEFAULT 0,
  carbs_per_100g    REAL NOT NULL DEFAULT 0,
  default_portion_g REAL NOT NULL DEFAULT 100,
  created_at        TEXT NOT NULL,
  updated_at        TEXT,
  deleted_at        TEXT
);

-- Самочувствие за день (модуль fitness, пространство «Здоровье»): семь шкал
-- 1–5 и заметка. Одна запись на день, повторная перезаписывает.
CREATE TABLE IF NOT EXISTS self_reports (
  id         TEXT PRIMARY KEY,
  day        TEXT NOT NULL UNIQUE,
  mood       INTEGER NOT NULL DEFAULT 3,
  energy     INTEGER NOT NULL DEFAULT 3,
  sleep      INTEGER NOT NULL DEFAULT 3,
  stress     INTEGER NOT NULL DEFAULT 3,
  pain       INTEGER NOT NULL DEFAULT 3,
  appetite   INTEGER NOT NULL DEFAULT 3,
  focus      INTEGER NOT NULL DEFAULT 3,
  note       TEXT NOT NULL DEFAULT '',
  updated_at TEXT NOT NULL,
  -- Время правки каждого поля (JSON): при синхронизации побеждает более
  -- позднее значение по полю, а не вся строка целиком (ревью Синего).
  field_versions TEXT
);

-- Планы по здоровью (набор/похудение/поддержание) и результаты тестов.
CREATE TABLE IF NOT EXISTS health_plans (
  id         TEXT PRIMARY KEY,
  kind       TEXT NOT NULL DEFAULT 'maintain',
  start      TEXT NOT NULL,
  end        TEXT,
  target     TEXT NOT NULL DEFAULT '',
  done       INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT,
  deleted_at TEXT
);

CREATE TABLE IF NOT EXISTS test_results (
  id          TEXT PRIMARY KEY,
  kind        TEXT NOT NULL,
  value       REAL NOT NULL DEFAULT 0,
  unit        TEXT NOT NULL DEFAULT '',
  occurred_at TEXT NOT NULL,
  note        TEXT NOT NULL DEFAULT '',
  updated_at  TEXT,
  deleted_at  TEXT
);

-- Ежедневные напоминания пространства «Здоровье».
CREATE TABLE IF NOT EXISTS reminders (
  id      TEXT PRIMARY KEY,
  title   TEXT NOT NULL,
  hour    INTEGER NOT NULL DEFAULT 8,
  minute  INTEGER NOT NULL DEFAULT 0,
  enabled INTEGER NOT NULL DEFAULT 1,
  -- Дни недели через запятую, 1 = понедельник … 7 = воскресенье (отзыв 12,
  -- 10.12: не хватало выбора дня недели). Пусто — каждый день.
  weekdays TEXT
);

-- Инбокс «бардака»: заметки как есть и предложения разбора ИИ.
-- Ничего не применяется автоматически.
CREATE TABLE IF NOT EXISTS health_inbox (
  id         TEXT PRIMARY KEY,
  created_at TEXT NOT NULL,
  source     TEXT NOT NULL DEFAULT 'text',
  raw_text   TEXT NOT NULL DEFAULT '',
  status     TEXT NOT NULL DEFAULT 'new',
  error      TEXT NOT NULL DEFAULT '',
  file_path  TEXT NOT NULL DEFAULT '',
  -- Отзыв 13: тип записи, пространство, расшифровка голоса и закрепление.
  kind       TEXT NOT NULL DEFAULT 'note',
  space      TEXT NOT NULL DEFAULT '',
  transcript TEXT NOT NULL DEFAULT '',
  pinned     INTEGER NOT NULL DEFAULT 0,
  -- Запись голоса как в мессенджере: длительность и волна для карточки.
  audio_ms   INTEGER NOT NULL DEFAULT 0,
  wave       TEXT NOT NULL DEFAULT '',
  -- Отзыв 26 №14: несколько фото к одной записи — JSON-массив путей
  -- (file_path остаётся первым файлом для совместимости).
  files_json TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS health_inbox_suggestions (
  id          TEXT PRIMARY KEY,
  inbox_id    TEXT NOT NULL,
  target_type TEXT NOT NULL,
  payload_json TEXT NOT NULL DEFAULT '{}',
  confidence  REAL NOT NULL DEFAULT 0.5,
  decision    TEXT NOT NULL DEFAULT 'pending'
);

-- Отзыв 21: готовые шаблоны отзывов к выстрелам (короткие фразы-причины
-- ошибок). direction — куда уходит выстрел из-за этой ошибки (right/left/
-- up/down), чтобы для выстрела справа первой предлагалась «Стою правее
-- мишени». Шаблоны пополняет ИИ по истории заметок или сам пользователь.
CREATE TABLE IF NOT EXISTS shot_note_templates (
  id          TEXT PRIMARY KEY,
  text        TEXT NOT NULL,
  direction   TEXT NOT NULL DEFAULT '',
  usage_count INTEGER NOT NULL DEFAULT 0,
  source      TEXT NOT NULL DEFAULT 'builtin',
  created_at  TEXT NOT NULL,
  updated_at  TEXT,
  deleted_at  TEXT
);

-- Отзыв 23: черновики заданий — свободный текст идеи задания (плюс фото/файл/
-- голос), который сохраняется как есть. Позже его собирает в готовое задание
-- ИИ в приложении или внешний ИИ (ChatGPT/Kimi) через личную базу (таблица
-- task_drafts), после чего задание появляется в tasks.
CREATE TABLE IF NOT EXISTS task_drafts (
  id                TEXT PRIMARY KEY,
  created_at        TEXT NOT NULL,
  text              TEXT NOT NULL DEFAULT '',
  transcript        TEXT NOT NULL DEFAULT '',
  file_path         TEXT NOT NULL DEFAULT '',
  file_name         TEXT NOT NULL DEFAULT '',
  audio_ms          INTEGER NOT NULL DEFAULT 0,
  wave              TEXT NOT NULL DEFAULT '',
  status            TEXT NOT NULL DEFAULT 'new',
  converted_task_id TEXT NOT NULL DEFAULT '',
  error             TEXT NOT NULL DEFAULT '',
  drive_file_id     TEXT NOT NULL DEFAULT '',
  drive_url         TEXT NOT NULL DEFAULT '',
  updated_at        TEXT,
  deleted_at        TEXT
);

-- Антропометрия (модули fitness и medical): гибкий шаблон параметров
-- тела. Пользователь сам добавляет параметры (рост, вес, обхваты — или
-- любые свои), а ИИ потом может заполнять их по фото/файлам. Одна строка
-- — одно измерение одного параметра; мягкое удаление через deleted_at.
CREATE TABLE IF NOT EXISTS anthropometry (
  id          TEXT PRIMARY KEY,
  measured_at TEXT NOT NULL,
  name        TEXT NOT NULL,
  value       REAL NOT NULL,
  unit        TEXT NOT NULL DEFAULT '',
  grp         TEXT NOT NULL DEFAULT '',
  note        TEXT NOT NULL DEFAULT '',
  source      TEXT NOT NULL DEFAULT 'user',
  created_at  TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at  TEXT,
  deleted_at  TEXT
);

CREATE INDEX IF NOT EXISTS idx_anthropometry_name
  ON anthropometry(name, measured_at);


-- Отзыв 30.12: таблицы, которых не было в local_schema.sql (no such table crash)
CREATE TABLE IF NOT EXISTS chat_inbox_links (
  recipient_id TEXT PRIMARY KEY,
  nickname     TEXT NOT NULL DEFAULT '',
  url          TEXT NOT NULL,
  anon_key     TEXT NOT NULL,
  token        TEXT NOT NULL,
  updated_at   TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS coach_note_files (
  id          TEXT PRIMARY KEY,
  note_id     TEXT NOT NULL,
  name        TEXT NOT NULL,
  mime        TEXT,
  size        INTEGER NOT NULL DEFAULT 0,
  data        BLOB NOT NULL,
  created_at  TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS miniapp_cleanup_local (
  id           TEXT PRIMARY KEY,
  app_id       TEXT NOT NULL,
  title        TEXT NOT NULL DEFAULT '',
  tables       TEXT NOT NULL DEFAULT '[]',
  functions    TEXT NOT NULL DEFAULT '[]',
  status       TEXT NOT NULL DEFAULT 'pending',
  requested_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS miniapp_installations (
  app_id          TEXT PRIMARY KEY,
  title           TEXT NOT NULL DEFAULT '',
  role            TEXT NOT NULL DEFAULT 'owner',
  manifest        TEXT NOT NULL DEFAULT '{}',
  code_hash       TEXT NOT NULL DEFAULT '',
  permissions     TEXT NOT NULL DEFAULT '{}',
  status          TEXT NOT NULL DEFAULT 'installed',
  provider_app_id TEXT NOT NULL DEFAULT '',
  updated_at      TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS miniapp_partner_links (
  provider_app_id TEXT PRIMARY KEY,
  title           TEXT NOT NULL DEFAULT '',
  url             TEXT NOT NULL,
  anon_key        TEXT NOT NULL,
  token           TEXT NOT NULL,
  scopes          TEXT NOT NULL DEFAULT '[]',
  label           TEXT NOT NULL DEFAULT '',
  added_at        TEXT NOT NULL DEFAULT (datetime('now'))
);
