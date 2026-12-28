import 'package:flutter/services.dart' show rootBundle;
import 'package:sqlite3/common.dart';

import 'db_opener.dart';
import '../i18n/i18n.dart';

/// Обёртка над sqlite3 (без кодогенерации — раздел 0.1 dev-task-spec.md,
/// Dart SDK/build_runner недоступны в среде первичной разработки).
/// Единственная точка доступа к БД — экраны/виджеты никогда не делают
/// SQL напрямую (задача 0.2, DoD структуры проекта).
class LocalDbService {
  /// `CommonDatabase`, а не `Database`: это общий интерфейс пакета
  /// sqlite3, который одинаково реализуют и нативная база (файл на
  /// диске), и wasm-сборка в браузере (файл в IndexedDB). Весь
  /// остальной код работает через `select`/`execute` и о разнице не
  /// знает.
  CommonDatabase? _db;

  CommonDatabase get db {
    final d = _db;
    if (d == null) {
      throw StateError(tr('LocalDbService.open() ещё не вызван'));
    }
    return d;
  }

  Future<void> open({String? overridePath}) async {
    if (_db != null) return;
    // Где именно откроется база, решает платформа — см. db_opener.dart.
    _db = await openAppDatabase(overridePath: overridePath);
    await _migrate();
    // Схема только что накатилась — в браузере её надо сразу закрепить
    // в IndexedDB, иначе при быстром закрытии вкладки следующая сессия
    // получит пустую базу и накатит миграцию заново.
    await flush();
  }

  /// Закрепляет записанное в постоянном хранилище.
  ///
  /// На Windows и Android — пустая операция: sqlite пишет в файл сам.
  /// В браузере — реальный сброс IndexedDB, см. `db_opener_web.dart`.
  Future<void> flush() => flushDatabase();

  Future<void> _migrate() async {
    final sqlFile = await _loadSchemaSql();
    // Каждый CREATE TABLE IF NOT EXISTS / INSERT OR IGNORE — идемпотентен
    // (задача 1.3 DoD: повторный накат на существующую БД не падает).
    for (final statement in _splitStatements(sqlFile)) {
      final s = statement.trim();
      if (s.isEmpty) continue;
      db.execute(s);
    }
    _addMissingColumns();
    _upgradeCommentsLevelCheck();
    _upgradeChatLocalMessagesTypeCheck();
  }

  /// Догоняет схему на УЖЕ СОЗДАННОЙ базе.
  ///
  /// `CREATE TABLE IF NOT EXISTS` на существующей таблице не делает
  /// ничего — новая колонка из схемы к пользователю, который поставил
  /// приложение раньше, так и не доедет. `ALTER TABLE ADD COLUMN`
  /// повторно тоже не выполнить: sqlite ответит «duplicate column».
  /// Поэтому спрашиваем `PRAGMA table_info` и добавляем только то,
  /// чего нет.
  ///
  /// Список ниже — только колонки, добавленные ПОСЛЕ первого релиза.
  /// Всё, что было изначально, приезжает обычным CREATE TABLE.
  void _addMissingColumns() {
    const additions = <String, Map<String, String>>{
      'share_grants': {
        'policy': "TEXT NOT NULL DEFAULT 'basic'",
        'shared_tables': "TEXT NOT NULL DEFAULT ''"
      },
      'exercises': {
        'deleted_at': 'TEXT',
        'series': 'TEXT',
        'updated_at': 'TEXT',
        'calc_for_bots': 'INTEGER NOT NULL DEFAULT 0',
      },
      'shots': {
        'extra': 'TEXT',
        'counts': 'INTEGER NOT NULL DEFAULT 1',
        'updated_at': 'TEXT',
      },
      'training_sessions': {
        'extra': 'TEXT',
        'updated_at': 'TEXT',
        'pending_delete': 'INTEGER NOT NULL DEFAULT 0',
        'local_hidden': 'INTEGER NOT NULL DEFAULT 0',
      },
      'reminders': {
        'weekdays': 'TEXT',
        // Отзыв 34: тема уже была (title), добавлены текст заметки,
        // точная дата-время разового напоминания и режим «о заметке».
        'text': "TEXT NOT NULL DEFAULT ''",
        'remind_at': 'TEXT',
        'custom': 'INTEGER NOT NULL DEFAULT 0',
      },
      'self_reports': {'field_versions': 'TEXT'},
      'health_plans': {'updated_at': 'TEXT', 'deleted_at': 'TEXT'},
      'test_results': {'updated_at': 'TEXT', 'deleted_at': 'TEXT'},
      'nutrition_meals': {'updated_at': 'TEXT', 'deleted_at': 'TEXT'},
      'nutrition_dishes': {'updated_at': 'TEXT', 'deleted_at': 'TEXT'},
      // Отзыв 23 (уточнение 18.12): ссылка на оригинал файла черновика на
      // Google Диске (для уже созданных баз).
      'task_drafts': {
        'drive_file_id': "TEXT NOT NULL DEFAULT ''",
        'drive_url': "TEXT NOT NULL DEFAULT ''",
      },
      'miniapps_installed': {
        'description': "TEXT NOT NULL DEFAULT ''",
        'manifest': "TEXT NOT NULL DEFAULT '{}'",
      },
      'health_inbox': {
        'file_path': "TEXT NOT NULL DEFAULT ''",
        'kind': "TEXT NOT NULL DEFAULT 'note'",
        'space': "TEXT NOT NULL DEFAULT ''",
        'transcript': "TEXT NOT NULL DEFAULT ''",
        'pinned': 'INTEGER NOT NULL DEFAULT 0',
        'audio_ms': 'INTEGER NOT NULL DEFAULT 0',
        'wave': "TEXT NOT NULL DEFAULT ''",
        // Отзыв 26 №14: несколько фото к одной записи (JSON-массив путей).
        'files_json': "TEXT NOT NULL DEFAULT ''",
      },
      'fitness_workouts': {
        'activity': "TEXT NOT NULL DEFAULT 'strength'",
        'duration_min': 'INTEGER',
        'deleted_at': 'TEXT',
      },
      'health_records': {
        'icd10': 'TEXT',
        'sys': 'INTEGER',
        'dia': 'INTEGER',
        'pulse': 'INTEGER',
        'dose': 'TEXT',
        'frequency': 'TEXT',
        'days': 'INTEGER',
      },
      'project_settings': {
        'remote_config_json': 'TEXT',
        'chat_about': 'TEXT',
        'remote_config_at': 'TEXT',
        'auth_user_id': 'TEXT',
        'auth_access_token': 'TEXT',
        'auth_refresh_token': 'TEXT',
        'auth_expires_at': 'TEXT',
        // Подключение ТРЕНЕРА к чужой (спортсмена) базе — отдельные поля
        // от supabase_url/supabase_anon_key выше: это своя, спортсмена,
        // база, а не та, к которой у этого устройства может быть
        // одновременно и собственный, атлетский, вход (переключатель
        // ролей в настройках это разрешает).
        'coach_supabase_url': 'TEXT',
        'coach_supabase_anon_key': 'TEXT',
        'coach_share_token': 'TEXT',
        // id строки в coach_athletes, чьё подключение сейчас скопировано
        // в три поля выше — какой спортсмен сейчас "активен".
        'coach_active_athlete_id': 'TEXT',
        // Собственная учётная запись пользователя в ОБЩЕМ чате
        // (отдельная от входа в его личную базу тренировок, см.
        // ChatAuthService) — токены, никнейм и код контакта, по
        // которому его добавляют другие.
        'chat_user_id': 'TEXT',
        'chat_access_token': 'TEXT',
        'chat_refresh_token': 'TEXT',
        'chat_expires_at': 'TEXT',
        'chat_nickname': 'TEXT',
        'chat_code': 'TEXT',
        'chat_avatar_base64': 'TEXT',
        'chat_global_push_mode': 'TEXT',
        'chat_personal_push_mode': 'TEXT',
        'chat_privacy_mode': 'TEXT',
        'chat_call_alerts_enabled': 'TEXT',
        // Настройки чата, не завязанные на конкретный аккаунт (перевод,
        // оформление пузырей) — см. ChatPreferences.
        'chat_translation_mode': "TEXT NOT NULL DEFAULT 'off'",
        // Пусто = язык системы устройства (см. ChatPreferences.translationLanguage).
        'chat_translation_language': 'TEXT',
        // Беззвучные диалоги (id через запятую) и число колонок плиток фото
        // в панели собеседника — см. ChatPreferences.
        'chat_muted_ids': 'TEXT',
        'chat_media_columns': 'TEXT',
        // Цвета/тень пузырей — пусто = значение по умолчанию (см.
        // ChatPreferences). Пресеты (chat_appearance_screen.dart) просто
        // заполняют эти же поля разом, отдельно не хранятся.
        'chat_color_mine_bubble': 'TEXT',
        'chat_color_other_bubble': 'TEXT',
        'chat_color_mine_text': 'TEXT',
        'chat_color_other_text': 'TEXT',
        'chat_shadow_enabled': 'INTEGER NOT NULL DEFAULT 1',
        'chat_shadow_intensity': 'TEXT',
        'chat_global_hidden_ids': 'TEXT',
        // Кому уходит «Позвать тренера» с экрана тренировки.
        'chat_coach_contact_id': 'TEXT',
        // На каком сервере мессенджера сделан вход (переезд сервера — войти заново).
        'chat_server_url': 'TEXT',
        // Оформление переписки: размер текста, скругление, фон.
        'chat_font_scale': 'TEXT',
        'chat_bubble_radius': 'TEXT',
        'chat_wallpaper': 'TEXT',
        // Диалоги со включённым автопереводом (id через запятую).
        'chat_auto_translate_ids': 'TEXT',
        'chat_photo_download': 'TEXT',
        // Звук нового сообщения в открытом чате: вкл/выкл, мелодия, громкость.
        'chat_sound_enabled': 'TEXT',
        'chat_sound_name': 'TEXT',
        'chat_sound_volume': 'TEXT',
        // Недавние реакции-смайлики через пробел (новые первыми).
        'chat_recent_reactions': 'TEXT',
      },
      // На части устройств chat_local_messages создалась ещё САМОЙ
      // первой версией чата (только текст, без вложений) — CREATE
      // TABLE IF NOT EXISTS её с тех пор не трогал, поэтому колонки
      // вложений так и не появились. Отсюда падение "no column named
      // msg_type" при любой отправке в личном чате — здесь всё
      // перечислено заново, чтобы догнать схему целиком независимо от
      // того, на каком именно шаге застряла конкретная установка.
      'chat_local_messages': {
        'seen': 'INTEGER NOT NULL DEFAULT 0',
        'msg_type': "TEXT NOT NULL DEFAULT 'text'",
        'attachment_base64': 'TEXT',
        'attachment_name': 'TEXT',
        'attachment_mime': 'TEXT',
        'attachment_size': 'INTEGER',
        'edited': 'INTEGER NOT NULL DEFAULT 0',
        'reply_to_client_message_id': 'TEXT',
        'reply_to_preview': 'TEXT',
        'download_allowed': 'INTEGER NOT NULL DEFAULT 1',
        'call_status': 'TEXT',
        'drive_file_id': 'TEXT',
        'attachment_local_path': 'TEXT',
        'sender_id': 'TEXT',
        'peer_read': 'INTEGER NOT NULL DEFAULT 0',
        'read_reported': 'INTEGER NOT NULL DEFAULT 0',
      },
      'chat_contacts': {
        'alias': "TEXT NOT NULL DEFAULT ''",
        'about': "TEXT NOT NULL DEFAULT ''",
        'kind': "TEXT NOT NULL DEFAULT 'person'",
        'group_json': 'TEXT'
      },
      'chat_global_cache': {
        'download_allowed': 'INTEGER NOT NULL DEFAULT 1',
        'chart_json': 'TEXT',
      },
      'custom_services': {'display_spec': 'TEXT'},
      // Заметки синхронизируются с таблицей notes: id в облаке, «ждёт отправки», «удалена».
      'coach_notes': {
        'cloud_id': 'TEXT',
        'dirty': 'INTEGER NOT NULL DEFAULT 1',
        'deleted': 'INTEGER NOT NULL DEFAULT 0',
        'updated_at': 'TEXT',
      },
    };

    for (final table in additions.keys) {
      final existing = <String>{
        for (final row in db.select('PRAGMA table_info($table)'))
          '${row['name']}',
      };
      // Таблицы нет вовсе (её создаст схема) — PRAGMA вернёт пусто.
      if (existing.isEmpty) continue;
      additions[table]!.forEach((column, type) {
        if (existing.contains(column)) return;
        db.execute('ALTER TABLE $table ADD COLUMN $column $type');
      });
    }
  }

  /// Перестраивает `comments`, если её CHECK на `level` не знает про
  /// `'coach'`.
  ///
  /// В отличие от новых колонок, CHECK-ограничение в sqlite не подвинуть
  /// ни `ALTER TABLE ADD COLUMN` (это только про колонки), ни повторным
  /// `CREATE TABLE IF NOT EXISTS` (таблица уже есть — оператор ничего не
  /// делает). Единственный способ — пересоздать таблицу и перелить
  /// строки; без этого вставка комментария с `level = 'coach'` на уже
  /// существующей базе падает с CHECK constraint failed.
  void _upgradeCommentsLevelCheck() {
    final rows = db.select(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'comments'",
    );
    if (rows.isEmpty)
      return; // таблицы ещё нет — её создал CREATE TABLE выше, уже с новым CHECK
    final ddl = rows.first['sql'] as String? ?? '';
    if (ddl.contains("'coach'")) return; // уже обновлена

    db.execute('ALTER TABLE comments RENAME TO comments_pre_coach_level');
    db.execute('''
CREATE TABLE comments (
  id           TEXT PRIMARY KEY,
  session_id   TEXT NOT NULL REFERENCES training_sessions(id) ON DELETE CASCADE,
  level        TEXT NOT NULL CHECK (level IN ('shot','series','session','coach')),
  shot_id      TEXT REFERENCES shots(id) ON DELETE CASCADE,
  series_no    INTEGER,
  author_role  TEXT NOT NULL CHECK (author_role IN ('athlete','coach')),
  text         TEXT NOT NULL,
  created_at   TEXT NOT NULL DEFAULT (datetime('now'))
)''');
    db.execute('INSERT INTO comments SELECT * FROM comments_pre_coach_level');
    db.execute('DROP TABLE comments_pre_coach_level');
    db.execute(
        'CREATE INDEX IF NOT EXISTS idx_comments_session ON comments(session_id)');
    db.execute(
        'CREATE INDEX IF NOT EXISTS idx_comments_shot ON comments(shot_id)');
  }

  /// Тот же приём, что `_upgradeCommentsLevelCheck` — пересоздаёт
  /// `chat_local_messages`, если её CHECK на `msg_type` ещё не знает
  /// про `'call'` ("Позвать тренера"): иначе `INSERT` с msg_type='call'
  /// падает с CHECK constraint failed на уже установленных копиях.
  void _upgradeChatLocalMessagesTypeCheck() {
    final rows = db.select(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'chat_local_messages'",
    );
    if (rows.isEmpty)
      return; // таблицы ещё нет — её создал CREATE TABLE выше, уже с новым CHECK
    final ddl = rows.first['sql'] as String? ?? '';
    if (ddl.contains("'call'")) return; // уже обновлена

    db.execute(
        'ALTER TABLE chat_local_messages RENAME TO chat_local_messages_pre_call_type');
    db.execute('''
CREATE TABLE chat_local_messages (
  id                  TEXT PRIMARY KEY,
  client_message_id   TEXT NOT NULL,
  contact_id          TEXT NOT NULL REFERENCES chat_contacts(id) ON DELETE CASCADE,
  direction           TEXT NOT NULL CHECK (direction IN ('outgoing','incoming')),
  text                TEXT,
  status              TEXT NOT NULL DEFAULT 'sending' CHECK (status IN ('sending','sent','delivered','error')),
  seen                INTEGER NOT NULL DEFAULT 0,
  msg_type            TEXT NOT NULL DEFAULT 'text' CHECK (msg_type IN ('text','image','video','audio','file','call')),
  attachment_base64   TEXT,
  attachment_name     TEXT,
  attachment_mime     TEXT,
  attachment_size     INTEGER,
  edited              INTEGER NOT NULL DEFAULT 0,
  reply_to_client_message_id TEXT,
  reply_to_preview    TEXT,
  drive_file_id       TEXT,
  attachment_local_path TEXT,
  download_allowed    INTEGER NOT NULL DEFAULT 1,
  call_status         TEXT,
  sender_id           TEXT,
  peer_read           INTEGER NOT NULL DEFAULT 0,
  read_reported       INTEGER NOT NULL DEFAULT 0,
  created_at          TEXT NOT NULL DEFAULT (datetime('now'))
)''');
    // Явный список колонок по ИМЕНИ с обеих сторон — а не SELECT * —
    // потому что физический порядок колонок в старой таблице мог
    // разъехаться с порядком ниже из-за более ранних ALTER TABLE ADD
    // COLUMN (см. _addMissingColumns, который выполняется раньше и уже
    // догнал старую таблицу до этого набора колонок). Позиционная
    // вставка при разном порядке молча запишет значения не в те поля.
    db.execute('''
INSERT INTO chat_local_messages
  (id, client_message_id, contact_id, direction, text, status, seen, msg_type,
   attachment_base64, attachment_name, attachment_mime, attachment_size,
   edited, reply_to_client_message_id, reply_to_preview,
   drive_file_id, attachment_local_path, download_allowed, call_status, sender_id, peer_read, read_reported, created_at)
SELECT id, client_message_id, contact_id, direction, text, status, seen, msg_type,
   attachment_base64, attachment_name, attachment_mime, attachment_size,
   edited, reply_to_client_message_id, reply_to_preview,
   drive_file_id, attachment_local_path, download_allowed, call_status, sender_id, peer_read, read_reported, created_at
FROM chat_local_messages_pre_call_type''');
    db.execute('DROP TABLE chat_local_messages_pre_call_type');
    db.execute(
        'CREATE INDEX IF NOT EXISTS idx_chat_local_messages_contact ON chat_local_messages(contact_id)');
  }

  Future<String> _loadSchemaSql() async {
    try {
      // lib/db/local_schema.sql упакован как asset (pubspec.yaml) — это
      // единственный источник истины для схемы.
      return await rootBundle.loadString('lib/db/local_schema.sql');
    } catch (_) {
      // Фолбэк на встроенную копию — на случай запуска вне обычного
      // Flutter asset-бандла (например, из unit-теста без binding).
      return _embeddedSchema;
    }
  }

  List<String> _splitStatements(String sql) {
    // Простой сплиттер по ';' в конце строки — схема не использует
    // сложные хранимые процедуры/триггеры с внутренними ';'.
    return sql
        .split(';\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  void close() {
    _db?.close();
    _db = null;
  }

  static const String _embeddedSchema = r'''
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
  updated_at       TEXT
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
  pending_delete    INTEGER NOT NULL DEFAULT 0,
  local_hidden      INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS ai_knowledge_columns (
  table_name      TEXT PRIMARY KEY,
  content_column  TEXT NOT NULL,
  all_columns     TEXT NOT NULL,
  discovered_at   TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Дневник нагрузки пространства «Здоровье» (модуль fitness).
-- Обычные персональные записи, не медицинские данные: диагнозов,
-- лекарств и витальных показателей здесь нет — для них отдельный контур.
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
  duration_min INTEGER
);

CREATE INDEX IF NOT EXISTS idx_fitness_workouts_time
  ON fitness_workouts(occurred_at);

CREATE TABLE IF NOT EXISTS fitness_templates (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL,
  activity   TEXT NOT NULL DEFAULT 'strength',
  exercises  TEXT NOT NULL DEFAULT '[]',
  created_at TEXT NOT NULL
);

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
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS health_inbox (
  id         TEXT PRIMARY KEY,
  created_at TEXT NOT NULL,
  source     TEXT NOT NULL DEFAULT 'text',
  raw_text   TEXT NOT NULL DEFAULT '',
  status     TEXT NOT NULL DEFAULT 'new',
  error      TEXT NOT NULL DEFAULT '',
  file_path  TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS health_inbox_suggestions (
  id          TEXT PRIMARY KEY,
  inbox_id    TEXT NOT NULL,
  target_type TEXT NOT NULL,
  payload_json TEXT NOT NULL DEFAULT '{}',
  confidence  REAL NOT NULL DEFAULT 0.5,
  decision    TEXT NOT NULL DEFAULT 'pending'
);

CREATE TABLE IF NOT EXISTS reminders (
  id        TEXT PRIMARY KEY,
  title     TEXT NOT NULL,
  text      TEXT NOT NULL DEFAULT '',
  hour      INTEGER NOT NULL DEFAULT 8,
  minute    INTEGER NOT NULL DEFAULT 0,
  enabled   INTEGER NOT NULL DEFAULT 1,
  weekdays  TEXT,
  remind_at TEXT,
  custom    INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS health_plans (
  id         TEXT PRIMARY KEY,
  kind       TEXT NOT NULL DEFAULT 'maintain',
  start      TEXT NOT NULL,
  end        TEXT,
  target     TEXT NOT NULL DEFAULT '',
  done       INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS test_results (
  id          TEXT PRIMARY KEY,
  kind        TEXT NOT NULL,
  value       REAL NOT NULL DEFAULT 0,
  unit        TEXT NOT NULL DEFAULT '',
  occurred_at TEXT NOT NULL,
  note        TEXT NOT NULL DEFAULT ''
);

-- Дневник питания (модуль nutrition). Обычные записи: описание еды и
-- оценка КБЖУ с уверенностью. Не медицинские данные.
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
  source       TEXT NOT NULL DEFAULT 'manual'
);

CREATE INDEX IF NOT EXISTS idx_nutrition_meals_time
  ON nutrition_meals(occurred_at);

CREATE TABLE IF NOT EXISTS nutrition_dishes (
  id                TEXT PRIMARY KEY,
  name              TEXT NOT NULL,
  kcal_per_100g     REAL NOT NULL DEFAULT 0,
  protein_per_100g  REAL NOT NULL DEFAULT 0,
  fat_per_100g      REAL NOT NULL DEFAULT 0,
  carbs_per_100g    REAL NOT NULL DEFAULT 0,
  default_portion_g REAL NOT NULL DEFAULT 100,
  created_at        TEXT NOT NULL
);

-- Медкарта (модуль medical). Только устройство: эти строки не синхронизируются
-- с личной базой. Дисциплина и тип записи — закрытые списки в модели.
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

CREATE TABLE IF NOT EXISTS coach_athletes (
  id                  TEXT PRIMARY KEY,
  name                TEXT NOT NULL,
  supabase_url        TEXT NOT NULL,
  supabase_anon_key   TEXT NOT NULL,
  share_token         TEXT NOT NULL,
  sort_order          INTEGER NOT NULL DEFAULT 0,
  created_at          TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS coach_notes (
  id          TEXT PRIMARY KEY,
  topic       TEXT NOT NULL,
  content     TEXT NOT NULL,
  chart_json  TEXT,
  created_at  TEXT NOT NULL DEFAULT (datetime('now'))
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

CREATE TABLE IF NOT EXISTS chat_contacts (
  id             TEXT PRIMARY KEY,
  nickname       TEXT NOT NULL,
  chat_code      TEXT NOT NULL,
  avatar_base64  TEXT,
  added_at       TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS chat_local_messages (
  id                  TEXT PRIMARY KEY,
  client_message_id   TEXT NOT NULL,
  contact_id          TEXT NOT NULL REFERENCES chat_contacts(id) ON DELETE CASCADE,
  direction           TEXT NOT NULL CHECK (direction IN ('outgoing','incoming')),
  text                TEXT,
  status              TEXT NOT NULL DEFAULT 'sending' CHECK (status IN ('sending','sent','delivered','error')),
  seen                INTEGER NOT NULL DEFAULT 0,
  msg_type            TEXT NOT NULL DEFAULT 'text' CHECK (msg_type IN ('text','image','video','audio','file')),
  attachment_base64   TEXT,
  attachment_name     TEXT,
  attachment_mime     TEXT,
  attachment_size     INTEGER,
  created_at          TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_chat_local_messages_contact ON chat_local_messages(contact_id);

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
  description  TEXT NOT NULL DEFAULT '',
  version      INTEGER NOT NULL DEFAULT 1,
  updated_at   TEXT NOT NULL DEFAULT '',
  code_hash    TEXT NOT NULL DEFAULT '',
  code         TEXT NOT NULL DEFAULT '',
  permissions  TEXT NOT NULL DEFAULT '{}',
  manifest     TEXT NOT NULL DEFAULT '{}',
  data         TEXT NOT NULL DEFAULT '{}',
  rev          INTEGER NOT NULL DEFAULT 1,
  pending      INTEGER NOT NULL DEFAULT 0,
  installed_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Trust layer: installed miniapp manifest registry and the local view of
-- physical cleanup requests.  The cloud queue is authoritative; the local
-- copy lets Settings show "waiting for physical deletion" without a network
-- round-trip and survives offline.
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

CREATE TABLE IF NOT EXISTS miniapp_cleanup_local (
  id           TEXT PRIMARY KEY,
  app_id       TEXT NOT NULL,
  title        TEXT NOT NULL DEFAULT '',
  tables       TEXT NOT NULL DEFAULT '[]',
  functions    TEXT NOT NULL DEFAULT '[]',
  status       TEXT NOT NULL DEFAULT 'pending',
  requested_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Messenger personal-inbox links cached on this device.  Keeping the
-- capability locally lets friends keep writing after the shared project is
-- switched off (and offline); the token is a write-only capability.
CREATE TABLE IF NOT EXISTS chat_inbox_links (
  recipient_id TEXT PRIMARY KEY,
  nickname     TEXT NOT NULL DEFAULT '',
  url          TEXT NOT NULL,
  anon_key     TEXT NOT NULL,
  token        TEXT NOT NULL,
  updated_at   TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Scoped provider capabilities imported from a nexus-partner: link code.
-- The buyer's mini-apps use them through MiniAppPartnerClient; they are not
-- database credentials and cannot read provider tables directly.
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

-- Отзыв 21: шаблоны отзывов к выстрелам (то же, что в local_schema.sql).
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

-- Отзыв 23: черновики заданий (то же, что в local_schema.sql).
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
-- тела (то же, что в local_schema.sql).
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
''';
}
