-- ============================================================
-- shooting_app — облачная база (Supabase / PostgreSQL)
-- Полная схема, создаётся с нуля одним прогоном.
--
-- Снято с работающей базы 2026-09-08. Это ЕДИНСТВЕННЫЙ источник
-- истины для облачной части. Файл sql/schema.sql описывает старую
-- модель приложения (training_sessions, exercises.session_id) — она
-- НЕ применяется к облаку, см. TASK-sync-mapping.md.
--
-- Скрипт идемпотентный: create table if not exists, add column if not
-- exists, drop policy if exists перед create policy. Повторный прогон
-- на живой базе безопасен и ничего не удаляет.
--
-- Порядок таблиц — по зависимостям внешних ключей. Переставлять
-- нельзя: postgres не знает вперёд, что за таблица упомянута в
-- references.
-- ============================================================


-- ------------------------------------------------------------
-- 0. Расширения
-- ------------------------------------------------------------
-- gen_random_uuid() в свежих версиях есть в ядре, но на старых
-- проектах живёт в pgcrypto. Дешевле включить, чем ловить ошибку.
create extension if not exists pgcrypto;


-- ------------------------------------------------------------
-- 1. Служебная функция
-- ------------------------------------------------------------
-- Отметка времени правки. Её ставит база, а не клиент: часы на
-- телефоне могут врать, и тогда при слиянии побеждала бы не более
-- поздняя запись, а более неправильные часы.
create or replace function touch_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;


-- ------------------------------------------------------------
-- 2. Владелец и его настройки
-- ------------------------------------------------------------
-- Ровно одна строка на пользователя. Создаётся ОДИН РАЗ вручную —
-- см. раздел 12, без неё база не отдаёт вообще ничего.
create table if not exists project_settings (
  id                        uuid primary key default gen_random_uuid(),
  owner_user_id             uuid not null unique,
  project_name              text,
  status                    text not null default 'active'
                              check (status in ('active','paused','archived')),
  paused_at                 timestamptz,
  pause_reason              text,
  is_athlete                boolean not null default true,
  is_coach                  boolean not null default false,
  keep_local_packages_count integer not null default 10,
  keep_files_after_sync     boolean not null default true,
  sync_only_wifi            boolean not null default false,
  storage_balance           text not null default 'balanced'
                              check (storage_balance in ('local_first','balanced','cloud_first')),
  created_at                timestamptz not null default now(),
  updated_at                timestamptz not null default now()
);

-- Вся защита строится на одной функции. Она отвечает на вопрос «есть
-- ли у вошедшего строка в project_settings» — и если строки нет, база
-- закрыта полностью, включая чтение.
--
-- SECURITY DEFINER обязателен: без него функция сама упёрлась бы в RLS
-- таблицы project_settings и всегда возвращала false.
--
-- Объявлена ПОСЛЕ таблицы, и это не вкусовщина: postgres проверяет
-- тело sql-функции прямо при создании, и на чистой базе объявление
-- выше падает с «relation public.project_settings does not exist».
create or replace function is_project_owner()
returns boolean
language sql
stable
security definer
set search_path = public, extensions
as $$
  select exists (
    select 1 from public.project_settings
    where owner_user_id = auth.uid()
  );
$$;


-- ------------------------------------------------------------
-- 3. Справочник мишеней
-- ------------------------------------------------------------
-- Геометрию приложение берёт из своих констант
-- (lib/models/target_face.dart). Эта таблица — якорь для внешних
-- ключей и читаемая расшифровка кода. Коды должны совпадать с теми,
-- что знает приложение, буква в букву.
create table if not exists target_faces (
  id                 uuid primary key default gen_random_uuid(),
  code               text not null unique,
  name               text not null,
  distance_m         numeric(5,2) not null,
  default_caliber_mm numeric(4,2) not null,
  scoring_type       text not null default 'decimal'
                       check (scoring_type in ('decimal','integer')),
  max_score          numeric(4,1) not null default 10.9,
  ring_config        jsonb not null default '[]'::jsonb,
  is_system          boolean not null default true,
  is_active          boolean not null default true,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

-- ring_diameters_mm — ДИАМЕТРЫ колец от десятки к единице, в мм.
-- gauging = inward: очко считается по краю пробоины, ближайшему к
-- центру. inner_ten_diameter_mm — внутренняя десятка (у мишени № 8
-- её нет: там десятка и так меньше пули).
insert into target_faces
  (code, name, distance_m, default_caliber_mm, ring_config)
values
  ('rifle_10m',  '№ 8, пневматическая винтовка 10 м', 10, 4.5,
   '{"gauging":"inward","blank_size_mm":80,"bullseye_diameter_mm":30.5,"inner_ten_diameter_mm":null,
     "ring_diameters_mm":[0.5,5.5,10.5,15.5,20.5,25.5,30.5,35.5,40.5,45.5]}'::jsonb),
  ('pistol_10m', '№ 9, пневматический пистолет 10 м', 10, 4.5,
   '{"gauging":"inward","blank_size_mm":170,"bullseye_diameter_mm":59.5,"inner_ten_diameter_mm":5,
     "ring_diameters_mm":[11.5,27.5,43.5,59.5,75.5,91.5,107.5,123.5,139.5,155.5]}'::jsonb),
  ('rifle_50m',  '№ 7, малокалиберная винтовка 50 м', 50, 5.6,
   '{"gauging":"inward","blank_size_mm":250,"bullseye_diameter_mm":112.4,"inner_ten_diameter_mm":5,
     "ring_diameters_mm":[10.4,26.4,42.4,58.4,74.4,90.4,106.4,122.4,138.4,154.4]}'::jsonb),
  ('pistol_25m', '№ 4, пистолет 25 м', 25, 5.6,
   '{"gauging":"inward","blank_size_mm":550,"bullseye_diameter_mm":200,"inner_ten_diameter_mm":25,
     "ring_diameters_mm":[50,100,150,200,250,300,350,400,450,500]}'::jsonb)
on conflict (code) do nothing;


-- ------------------------------------------------------------
-- 4. Каталог упражнений (шаблоны)
-- ------------------------------------------------------------
-- Шаблон описывает, ЧТО стреляем: сколько выстрелов, по какой
-- мишени, сколько серий. Ищется по name + target_face_id и
-- переиспользуется между тренировками — иначе история распадётся на
-- десяток одинаковых упражнений.
create table if not exists exercise_templates (
  id                 uuid primary key default gen_random_uuid(),
  code               text not null unique,
  name               text not null,
  weapon_type        text not null check (weapon_type in ('rifle','pistol')),
  ammo_type          text not null check (ammo_type in ('air','smallbore','centerfire','custom')),
  distance_m         numeric(5,2) not null,
  shots_count        integer not null,
  series_count       integer,
  shots_per_series   integer,
  target_face_id     uuid references target_faces(id) on delete set null,
  time_limit_minutes integer,
  official_code      text,
  is_custom          boolean not null default false,
  is_active          boolean not null default true,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  extra              jsonb
);

-- Заводские упражнения по правилам ISSF. Мишень берётся по коду —
-- подставлять сюда старые коды (air_rifle_10m и подобные) нельзя,
-- приложение их не знает и покажет мишень без колец.
insert into exercise_templates
  (code, name, weapon_type, ammo_type, distance_m, shots_count,
   series_count, shots_per_series, target_face_id, is_custom)
select v.code, v.name, v.weapon, v.ammo, v.dist, v.shots,
       v.series, v.per_series, f.id, false
from (values
    ('VP60M',    'ВП-60, мужчины',   'rifle',  'air',       10, 60, 6, 10, 'rifle_10m'),
    ('VP60ZH',   'ВП-60, женщины',   'rifle',  'air',       10, 60, 6, 10, 'rifle_10m'),
    ('PP60M',    'ПП-60, мужчины',   'pistol', 'air',       10, 60, 6, 10, 'pistol_10m'),
    ('PP60ZH',   'ПП-60, женщины',   'pistol', 'air',       10, 60, 6, 10, 'pistol_10m'),
    ('MV60L',    'МВ-60 лёжа',       'rifle',  'smallbore', 50, 60, 6, 10, 'rifle_50m'),
    ('MV3X20M',  'МВ 3х20, мужчины', 'rifle',  'smallbore', 50, 60, 6, 10, 'rifle_50m'),
    ('MV3X20ZH', 'МВ 3х20, женщины', 'rifle',  'smallbore', 50, 60, 6, 10, 'rifle_50m')
  ) as v(code, name, weapon, ammo, dist, shots, series, per_series, face_code)
join target_faces f on f.code = v.face_code
on conflict (code) do nothing;


-- ------------------------------------------------------------
-- 5. Тренировка
-- ------------------------------------------------------------
-- Одна строка = один выход на рубеж. В приложении это TrainingSession.
-- Может содержать несколько упражнений; приложение пока пишет одно.
--
-- time_is_approximate — время восстановлено из отчёта прибора, а не
-- записано живьём. Разница важна: по approximate нельзя строить
-- выводы про темп стрельбы.
--
-- extra — разметка события:
--   {"event":{"kind":"championship","stage":"final","title":"..."}}
--   kind: training | control | regional | championship | final
create table if not exists training_packages (
  id                        uuid primary key default gen_random_uuid(),
  started_at                timestamptz not null,
  ended_at                  timestamptz,
  time_is_approximate       boolean not null default false,
  local_time_offset_minutes integer,
  title                     text,
  location                  text,
  note                      text,
  package_status            text not null default 'draft'
                              check (package_status in ('draft','active','completed','archived')),
  editor_mode               text not null default 'athlete'
                              check (editor_mode in ('athlete','coach')),
  is_locked_by_athlete      boolean not null default false,
  local_version             integer not null default 1,
  created_at                timestamptz not null default now(),
  updated_at                timestamptz not null default now(),
  extra                     jsonb
);

create index if not exists idx_training_packages_started_at
  on training_packages (started_at desc);


-- ------------------------------------------------------------
-- 6. Упражнение внутри тренировки
-- ------------------------------------------------------------
-- Это НЕ каталог, а снимок исполнения: что именно отстреляли в этой
-- тренировке. Ссылка на шаблон лежит в extra.template_id — без неё
-- синхронизация не свяжет тренировку с упражнением и заведёт дубликат.
--
-- discipline — код мишени, тот же, что в target_faces.code.
create table if not exists exercises (
  id                  uuid primary key default gen_random_uuid(),
  package_id          uuid not null references training_packages(id) on delete cascade,
  exercise_name       text,
  discipline          text not null,
  distance_meters     numeric(5,2) not null,
  target_face_id      uuid references target_faces(id) on delete set null,
  decimal_scoring     boolean not null default true,
  expected_shots      integer,
  started_at          timestamptz,
  time_is_approximate boolean not null default false,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  extra               jsonb
);

create index if not exists idx_exercises_package_id on exercises (package_id);


-- ------------------------------------------------------------
-- 7. Файлы: фото мишеней и отчёты приборов
-- ------------------------------------------------------------
create table if not exists file_assets (
  id                      uuid primary key default gen_random_uuid(),
  package_id              uuid not null references training_packages(id) on delete cascade,
  exercise_id             uuid references exercises(id) on delete set null,
  kind                    text not null check (kind in ('photo','pdf')),
  usage                   text not null default 'shot_analysis'
                            check (usage in ('shot_analysis','attachment')),
  local_path              text,
  remote_path             text,
  file_name               text,
  mime_type               text,
  size_bytes              bigint,
  upload_status           text not null default 'local_only'
                            check (upload_status in ('local_only','pending_upload','uploading','uploaded','error')),
  processing_status       text not null default 'none'
                            check (processing_status in ('none','queued','processing','needs_review','confirmed','failed')),
  keep_after_processing   boolean not null default true,
  created_at              timestamptz not null default now(),
  updated_at              timestamptz not null default now()
);

create index if not exists idx_file_assets_package_id on file_assets (package_id);


-- ------------------------------------------------------------
-- 8. Разбор фотографии мишени
-- ------------------------------------------------------------
-- Одна работа = один снимок.
--
-- Тип мишени в разбор ПРИХОДИТ из упражнения и по фото не
-- определяется: тренировка создаётся раньше съёмки, человек уже
-- выбрал упражнение. Снятая под углом мишень 10 м похожа на 50 м, и
-- ошибка опознания испортит всё, что считается дальше.
create table if not exists photo_import_jobs (
  id                   uuid primary key default gen_random_uuid(),
  package_id           uuid not null references training_packages(id) on delete cascade,
  exercise_id          uuid references exercises(id) on delete set null,
  file_asset_id        uuid not null references file_assets(id) on delete cascade,
  status               text not null default 'created'
                         check (status in ('created','processing','needs_review','confirmed','failed')),
  detected_shots_count integer not null default 0,
  confirmed_at         timestamptz,
  error_message        text,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now()
);


-- ------------------------------------------------------------
-- 9. Выстрел
-- ------------------------------------------------------------
-- x_mm/y_mm — миллиметры от центра мишени, ось X вправо, ось Y ВВЕРХ.
-- Перевёрнутый знак Y зеркалит группу, при этом сумма очков сходится
-- идеально и ошибка не видна глазом.
--
-- final_score — результат КАК ЕСТЬ. Для выстрелов из прибора или
-- правленых вручную он источник истины и по координатам не
-- пересчитывается: на границе десятой доли пересчёт даст 10.5 там,
-- где прибор написал 10.4.
--
-- counts = false — пристрелка: видна на мишени, в сумму не идёт.
-- Флаг живёт на выстреле, а не вычисляется из упражнения при чтении:
-- шаблон могут переписать, а отстрелянная тренировка меняться не должна.
--
-- shot_time_ms — СМЕЩЕНИЕ от начала упражнения в миллисекундах.
-- Тип integer, epoch туда не влезает.
--
-- extra — показатели прибора структурой, под ключом с его именем:
--   {"scatt":{"aim_time_s":18.4,"hold_10_5_pct":35,"speed_1s_mm_s":23.2}}
-- Новых колонок под каждый прибор не заводить: приборов станет больше.
create table if not exists shots (
  id                   uuid primary key default gen_random_uuid(),
  exercise_id          uuid not null references exercises(id) on delete cascade,
  shot_no              integer not null,
  series_no            integer,
  x_mm                 numeric(8,3),
  y_mm                 numeric(8,3),
  input_angle_degrees  numeric(6,2),
  coordinate_source    text not null default 'manual'
                         check (coordinate_source in ('tap','score_angle','file_import','pdf','photo','auto','manual_corrected')),
  reported_score       numeric(4,1),
  computed_score       numeric(4,1),
  final_score          numeric(4,1) not null,
  source               text not null default 'manual'
                         check (source in ('manual','file_import','pdf','photo','auto','manual_corrected')),
  photo_import_id      uuid references photo_import_jobs(id) on delete set null,
  is_manually_corrected boolean not null default false,
  confirmed            boolean not null default false,
  shot_time_ms         integer,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  counts               boolean not null default true,
  extra                jsonb,
  unique (exercise_id, shot_no)
);

create index if not exists idx_shots_exercise on shots (exercise_id);


-- ------------------------------------------------------------
-- 10. Комментарии
-- ------------------------------------------------------------
-- Текст, который читают люди: мысли спортсмена, разбор тренера.
-- Показатели приборов сюда писать НЕЛЬЗЯ, даже с пометкой «данные
-- SCATT»: по строке «время прицеливания 18.4 с» ассистент ничего не
-- посчитает, а личные заметки утонут в машинном потоке. Числа — в
-- shots.extra.
create table if not exists comments (
  id          uuid primary key default gen_random_uuid(),
  package_id  uuid not null references training_packages(id) on delete cascade,
  level       text not null check (level in ('shot','series','session','coach')),
  shot_id     uuid references shots(id) on delete cascade,
  series_no   integer,
  author_role text not null check (author_role in ('athlete','coach')),
  text        text not null,
  created_at  timestamptz not null default now(),
  -- Уровень определяет, какое поле заполнено. Без этой проверки
  -- заводятся комментарии «к серии», не привязанные ни к чему.
  constraint comments_level_fields check (
       (level = 'shot'   and shot_id is not null and series_no is null)
    or (level = 'series' and series_no is not null and shot_id is null)
    or (level in ('session','coach') and shot_id is null and series_no is null)
  )
);

create index if not exists idx_comments_package on comments (package_id);


-- ------------------------------------------------------------
-- 11. Дневник, не привязанный к тренировке
-- ------------------------------------------------------------
-- Имя с приставкой training_ намеренно: простое notes слишком легко
-- сталкивается с чужой таблицей в той же базе, а create table if not
-- exists на существующей таблице молча ничего не делает — и
-- приложение начало бы писать в чужие записи.
create table if not exists training_notes (
  id          uuid primary key default gen_random_uuid(),
  topic       text not null default '',
  body        text not null default '',
  is_favorite boolean not null default false,
  is_trashed  boolean not null default false,
  trashed_at  timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);


-- ------------------------------------------------------------
-- 12. Тренерская часть
-- ------------------------------------------------------------
-- У тренера своя база. К базе спортсмена он подключается по токену,
-- на чтение и комментарии; отдельной регистрации нет.
create table if not exists remote_athlete_sources (
  id                     uuid primary key default gen_random_uuid(),
  athlete_label          text not null,
  project_url            text not null,
  access_token_reference text,
  status                 text not null default 'active'
                           check (status in ('active','paused','revoked','error','archived')),
  last_fetched_at        timestamptz,
  last_error             text,
  archive_enabled        boolean not null default true,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);

-- Копия чужой тренировки целиком. Нужна, чтобы дневник тренера не
-- рассыпался, если спортсмен отозвал доступ.
create table if not exists archived_packages (
  id                  uuid primary key default gen_random_uuid(),
  remote_source_id    uuid references remote_athlete_sources(id) on delete cascade,
  original_package_id uuid not null,
  athlete_label       text,
  source_project_url  text,
  started_at          timestamptz,
  fetched_at          timestamptz not null default now(),
  package_json        jsonb not null,
  checksum            text,
  note                text,
  created_at          timestamptz not null default now()
);

create index if not exists idx_archived_packages_remote_source_id
  on archived_packages (remote_source_id);

-- Хранится только хеш токена: исходный показывается один раз и
-- восстановлению не подлежит.
--
-- revoked_at обязан проверяться ПРИ КАЖДОМ обращении — на этом
-- держится обещание «отозвал доступ, и он пропал немедленно».
create table if not exists share_grants (
  id           uuid primary key default gen_random_uuid(),
  token_hash   text not null unique,
  label        text,
  description  text,
  permissions  text[] not null default array['read_archive'],
  created_by   uuid,
  created_at   timestamptz not null default now(),
  expires_at   timestamptz,
  revoked_at   timestamptz,
  revoked_by   uuid,
  last_used_at timestamptz
);

create table if not exists share_events (
  id             uuid primary key default gen_random_uuid(),
  share_grant_id uuid references share_grants(id) on delete cascade,
  event_type     text not null
                   check (event_type in ('created','revoked','paused','resumed','used','denied')),
  details        jsonb not null default '{}'::jsonb,
  created_at     timestamptz not null default now()
);


-- ------------------------------------------------------------
-- 13. Инструкция по базе — внутри самой базы
-- ------------------------------------------------------------
-- К базе подключаются разные ИИ, и каждый заново догадывается о
-- правилах. Догадки расходятся, данные портятся тихо. Содержимое
-- наполняется отдельным файлом sql/table-docs.sql.
create table if not exists table_docs (
  id         uuid primary key default gen_random_uuid(),
  entry_key  text not null unique,
  kind       text not null check (kind in ('table','rule')),
  title      text not null,
  body       text not null,
  updated_at timestamptz not null default now()
);


-- ------------------------------------------------------------
-- 14. Отметки времени правки
-- ------------------------------------------------------------
-- Слияние при синхронизации решается по updated_at: выигрывает более
-- поздняя запись. Без этих триггеров колонка стоит на месте с момента
-- вставки, и правило слияния молча перестаёт работать.
do $$
declare
  t text;
begin
  foreach t in array array[
    'project_settings','target_faces','exercise_templates','training_packages',
    'exercises','file_assets','photo_import_jobs','shots','training_notes',
    'remote_athlete_sources','table_docs'
  ] loop
    execute format('drop trigger if exists touch_%1$s on %1$I', t);
    execute format(
      'create trigger touch_%1$s before update on %1$I
         for each row execute function touch_updated_at()', t);
  end loop;
end $$;


-- ------------------------------------------------------------
-- 15. Защита строк (RLS)
-- ------------------------------------------------------------
-- Правило одно: данные видит владелец базы. Проверка вынесена в
-- is_project_owner(), чтобы не повторять подзапрос пятнадцать раз.
do $$
declare
  t text;
begin
  foreach t in array array[
    'project_settings','target_faces','exercise_templates','training_packages',
    'exercises','file_assets','photo_import_jobs','shots','comments',
    'training_notes','remote_athlete_sources','archived_packages',
    'share_grants','share_events','table_docs'
  ] loop
    execute format('alter table %I enable row level security', t);
  end loop;

  -- Все таблицы, кроме project_settings и table_docs, — по одному правилу.
  foreach t in array array[
    'target_faces','exercise_templates','training_packages','exercises',
    'file_assets','photo_import_jobs','shots','comments','training_notes',
    'remote_athlete_sources','archived_packages','share_grants','share_events'
  ] loop
    execute format('drop policy if exists %I on %I', t || '_owner_all', t);
    execute format(
      'create policy %I on %I for all using (is_project_owner()) with check (is_project_owner())',
      t || '_owner_all', t);
  end loop;
end $$;

-- Правила из первой версии схемы назывались иначе. Если их не снять,
-- на таблице окажется две политики с одинаковым смыслом — работать
-- будет, но разбираться потом невозможно.
drop policy if exists "owner comments" on comments;
drop policy if exists "owner training_notes" on training_notes;
drop policy if exists "owner table_docs" on table_docs;

-- project_settings — особый случай. Проверка здесь идёт напрямую по
-- auth.uid(), а не через is_project_owner(): иначе получается замкнутый
-- круг, где строку нельзя прочитать, пока она не создана, и нельзя
-- создать, потому что нельзя прочитать.
drop policy if exists project_settings_owner_all on project_settings;
create policy project_settings_owner_all on project_settings
  for all using (owner_user_id = auth.uid())
  with check (owner_user_id = auth.uid());

-- Отдельное правило на вставку — чтобы приложение могло завести
-- строку само, сразу после регистрации, не идя в SQL editor.
drop policy if exists "bootstrap own project_settings" on project_settings;
create policy "bootstrap own project_settings" on project_settings
  for insert with check (owner_user_id = auth.uid());

-- Инструкцию может читать любой вошедший: данных спортсмена в ней нет.
drop policy if exists table_docs_owner_all on table_docs;
create policy table_docs_owner_all on table_docs
  for all using (is_project_owner()) with check (is_project_owner());
drop policy if exists "read table_docs" on table_docs;
create policy "read table_docs" on table_docs
  for select using (true);


-- ------------------------------------------------------------
-- 16. Сброс кеша PostgREST
-- ------------------------------------------------------------
-- Слово «cache» в тексте ошибки — не фигура речи. PostgREST держит
-- структуру таблиц в памяти, и без этой строки можно добавить колонку
-- и ещё минуту получать «Could not find the column».
notify pgrst, 'reload schema';
