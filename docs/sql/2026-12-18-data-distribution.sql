-- ============================================================================
-- Nexus: распределение сырых данных и файлов (решения владельца 18.12.2026).
-- Единый «бардак» inbox_items объединяет раздельные целевые таблицы
-- АЛГОРИТМОМ: ИИ (внешний или встроенный) только заполняет ai-поля строки,
-- триггер inbox_apply() переносит строку в таблицу из target_table.
-- Ошибся таблицей — правишь target_table/ai_payload, строка ПЕРЕЕЗЖАЕТ
-- (старая запись удаляется из applied_table, новая вставляется в новую).
-- Файлы: Supabase Storage (bucket inbox-files) — буфер для ИИ; затем
-- drive_archive_queue перемещает файл на Google Диск (если подключён) или
-- обратно на устройство (если Диска нет). В базе остаются текст 1:1 и ссылка.
-- Скрипт идемпотентный; применять в SQL Editor ЛИЧНОЙ базы владельца.
-- ============================================================================

create extension if not exists pgcrypto;

-- 1. Реестр целевых таблиц (белый список для target_table) ------------------
create table if not exists public.inbox_targets (
  table_name text primary key,
  title      text not null default '',
  folder     text not null default 'other',
  active     boolean not null default true
);
alter table public.inbox_targets enable row level security;
drop policy if exists inbox_targets_read on public.inbox_targets;
create policy inbox_targets_read on public.inbox_targets for select using (true);
grant select on public.inbox_targets to anon, authenticated;

insert into public.inbox_targets (table_name, title, folder) values
  ('nutrition_meals',  'Питание: приём пищи',           'health.nutrition'),
  ('nutrition_dishes', 'Питание: блюдо справочника',     'health.nutrition'),
  ('fitness_workouts', 'Фитнес: тренировка/нагрузка',    'health.fitness'),
  ('self_reports',     'Самочувствие за день',           'health.wellbeing'),
  ('health_records',   'Медкарта: запись',               'health.medical'),
  ('health_plans',     'План здоровья',                  'health.plans'),
  ('test_results',     'Результат теста',                'health.plans'),
  -- Черновик задания (идея задания текстом/голосом/файлом) тоже может
  -- прийти через общий inbox: ИИ ставит target_table='task_drafts' и payload
  -- с полями text/transcript/file_name; триггер вставит строку в task_drafts.
  ('task_drafts',      'Черновик задания (идея для ИИ)', 'shooting.tasks')
on conflict (table_name) do update
  set title = excluded.title, folder = excluded.folder, active = true;

-- 2. Словарь папок Google Диска: Nexus/<пространство>/<папка данных> --------
create table if not exists public.drive_folders (
  folder_key text primary key,
  path       text not null,
  title      text not null default ''
);
alter table public.drive_folders enable row level security;
drop policy if exists drive_folders_read on public.drive_folders;
create policy drive_folders_read on public.drive_folders for select using (true);
grant select on public.drive_folders to anon, authenticated;

insert into public.drive_folders (folder_key, path, title) values
  ('health.medical',   'Nexus/Здоровье/Медкарта',        'Здоровье · Медкарта'),
  ('health.fitness',   'Nexus/Здоровье/Физупражнения',  'Здоровье · Физупражнения'),
  ('health.nutrition', 'Nexus/Здоровье/Питание',         'Здоровье · Питание'),
  ('health.wellbeing', 'Nexus/Здоровье/Самочувствие',    'Здоровье · Самочувствие'),
  ('health.plans',     'Nexus/Здоровье/Планы и тесты',   'Здоровье · Планы и тесты'),
  ('shooting.tasks',   'Nexus/Стрельба/Задания',         'Стрельба · Задания'),
  ('shooting.trainings','Nexus/Стрельба/Тренировки',     'Стрельба · Тренировки'),
  ('shooting.targets', 'Nexus/Стрельба/Мишени',          'Стрельба · Мишени'),
  ('notes',            'Nexus/Заметки',                  'Заметки'),
  ('docs',             'Nexus/Документы',                'Документы'),
  ('other',            'Nexus/Разное',                   'Разное')
on conflict (folder_key) do update
  set path = excluded.path, title = excluded.title;

-- 3. Признак подключённого Google Диска у владельца --------------------------
create table if not exists public.integration_status (
  owner_id        uuid primary key default auth.uid(),
  drive_connected boolean not null default false,
  updated_at      timestamptz not null default now()
);
alter table public.integration_status enable row level security;
drop policy if exists integration_status_owner on public.integration_status;
create policy integration_status_owner on public.integration_status
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());
revoke all on public.integration_status from anon;
grant select, insert, update, delete on public.integration_status to authenticated;

-- 4. Файлы: буфер в Storage + учёт архивации ---------------------------------
create table if not exists public.inbox_files (
  id            uuid primary key default gen_random_uuid(),
  owner_id      uuid not null default auth.uid(),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  storage_path  text not null default '',
  original_name text not null default '',
  mime          text not null default 'application/octet-stream',
  size          bigint not null default 0,
  sha256        text not null default '',
  ai_title      text not null default '',
  ai_folder     text not null default '',
  linked_table  text not null default '',
  linked_row_id uuid,
  status        text not null default 'uploaded',
  drive_file_id text not null default '',
  drive_url     text not null default '',
  archived_at   timestamptz
);
alter table public.inbox_files enable row level security;
drop policy if exists inbox_files_owner on public.inbox_files;
create policy inbox_files_owner on public.inbox_files
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());
revoke all on public.inbox_files from anon;
grant select, insert, update, delete on public.inbox_files to authenticated;

-- 5. Очередь перемещения файлов: на Диск или обратно на устройство -----------
create table if not exists public.drive_archive_queue (
  id            bigserial primary key,
  owner_id      uuid not null default auth.uid(),
  file_id       uuid not null references public.inbox_files(id) on delete cascade,
  destination   text not null default 'drive' check (destination in ('drive', 'device')),
  folder_path   text not null default '',
  file_name     text not null default '',
  status        text not null default 'pending',
  attempts      int not null default 0,
  next_retry_at timestamptz not null default now(),
  last_error    text not null default '',
  drive_file_id text not null default '',
  drive_url     text not null default '',
  created_at    timestamptz not null default now(),
  archived_at   timestamptz
);
create unique index if not exists drive_archive_queue_file_uidx on public.drive_archive_queue (file_id);
alter table public.drive_archive_queue enable row level security;
drop policy if exists drive_archive_queue_owner on public.drive_archive_queue;
create policy drive_archive_queue_owner on public.drive_archive_queue
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());
revoke all on public.drive_archive_queue from anon;
grant select, insert, update, delete on public.drive_archive_queue to authenticated;

-- 6. Единый «бардак» ---------------------------------------------------------
create table if not exists public.inbox_items (
  id              uuid primary key default gen_random_uuid(),
  owner_id        uuid not null default auth.uid(),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  source          text not null default 'text',
  raw_text        text not null default '',
  transcript      text not null default '',
  file_id         uuid references public.inbox_files(id) on delete set null,
  status          text not null default 'new',
  -- заполняет ИИ (внешний или встроенный):
  target_table    text,
  ai_payload      jsonb,
  ai_title        text,
  ai_folder       text,
  ai_confidence   numeric,
  ai_note         text,
  ai_model        text,
  -- результат алгоритма:
  applied_table   text,
  applied_row_id  uuid,
  applied_at      timestamptz,
  apply_revision  int not null default 0,
  error           text
);
alter table public.inbox_items enable row level security;
drop policy if exists inbox_items_owner on public.inbox_items;
create policy inbox_items_owner on public.inbox_items
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());
revoke all on public.inbox_items from anon;
grant select, insert, update, delete on public.inbox_items to authenticated;

-- 7. Журнал переездов строк --------------------------------------------------
create table if not exists public.inbox_apply_log (
  id         bigserial primary key,
  inbox_id   uuid not null,
  owner_id   uuid,
  from_table text,
  from_row   uuid,
  to_table   text,
  to_row     uuid,
  at         timestamptz not null default now()
);
alter table public.inbox_apply_log enable row level security;
drop policy if exists inbox_apply_log_owner on public.inbox_apply_log;
create policy inbox_apply_log_owner on public.inbox_apply_log for select using (owner_id = auth.uid());
revoke all on public.inbox_apply_log from anon;
grant select on public.inbox_apply_log to authenticated;

-- 8. Алгоритм распределения --------------------------------------------------
create or replace function public.inbox_apply() returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  t             text;
  k             text;
  typ           text;
  cols          text := '';
  vals          text := '';
  v_row_id      uuid;
  v_payload     jsonb;
  v_old_table   text;
  v_old_row     uuid;
  v_folder_path text;
  v_dest        text;
  v_file        public.inbox_files;
  v_name        text;
begin
  new.updated_at := now();

  -- Переезд: строка уже применена, но поменяли target_table или ai_payload.
  if tg_op = 'UPDATE' and new.status <> 'classified' then
    if old.applied_row_id is not null and
       (new.target_table is distinct from old.target_table or
        new.ai_payload is distinct from old.ai_payload) then
      new.status := 'classified';
    else
      return new;
    end if;
  end if;

  if new.status is distinct from 'classified' then
    return new;
  end if;

  t := nullif(trim(coalesce(new.target_table, '')), '');
  if t is null or not exists (select 1 from public.inbox_targets where table_name = t and active) then
    new.status := 'needs_review';
    new.error := format('Неизвестная целевая таблица: %s', coalesce(t, '(пусто)'));
    return new;
  end if;

  v_payload := coalesce(new.ai_payload, '{}'::jsonb);
  if jsonb_typeof(v_payload) <> 'object' then
    new.status := 'needs_review';
    new.error := 'ai_payload должен быть JSON-объектом';
    return new;
  end if;

  v_old_table := case when tg_op = 'UPDATE' then old.applied_table else null end;
  v_old_row   := case when tg_op = 'UPDATE' then old.applied_row_id else null end;

  begin
    -- id, если его нет в payload
    if exists (select 1 from information_schema.columns c
                where c.table_schema = 'public' and c.table_name = t and c.column_name = 'id')
       and not (v_payload ? 'id') then
      select c.data_type into typ from information_schema.columns c
        where c.table_schema = 'public' and c.table_name = t and c.column_name = 'id';
      cols := quote_ident('id');
      vals := case when typ = 'uuid' then 'gen_random_uuid()' else 'gen_random_uuid()::text' end;
    end if;

    -- только реальные колонки целевой таблицы; значения — текст с приведением
    for k in select jsonb_object_keys(v_payload) loop
      continue when k in ('id', 'owner_id', 'applied_at');
      if exists (select 1 from information_schema.columns c
                  where c.table_schema = 'public' and c.table_name = t and c.column_name = k) then
        if cols <> '' then cols := cols || ', '; vals := vals || ', '; end if;
        cols := cols || quote_ident(k);
        vals := vals || coalesce(quote_literal(v_payload ->> k), 'NULL');
      end if;
    end loop;

    if exists (select 1 from information_schema.columns c
                where c.table_schema = 'public' and c.table_name = t and c.column_name = 'owner_id') then
      if cols <> '' then cols := cols || ', '; vals := vals || ', '; end if;
      cols := cols || 'owner_id';
      vals := vals || quote_literal(new.owner_id::text);
    end if;

    if cols = '' then
      raise exception 'ai_payload пуст — нечего вставлять';
    end if;

    execute format('insert into public.%I (%s) values (%s) returning id', t, cols, vals) into v_row_id;

    -- старая запись (переезд в другую таблицу или пересборка) удаляется
    if v_old_row is not null and (v_old_table is distinct from t or v_old_row is distinct from v_row_id) then
      if v_old_table is not null and exists (select 1 from public.inbox_targets where table_name = v_old_table) then
        -- id целевых таблиц бывает text или uuid: сравниваем как текст.
        execute format('delete from public.%I where id::text = $1::text', v_old_table) using v_old_row;
      end if;
      insert into public.inbox_apply_log (inbox_id, owner_id, from_table, from_row, to_table, to_row)
        values (new.id, new.owner_id, v_old_table, v_old_row, t, v_row_id);
    end if;

    new.applied_table := t;
    new.applied_row_id := v_row_id;
    new.applied_at := now();
    new.apply_revision := (case when tg_op = 'UPDATE' then coalesce(old.apply_revision, 0) else 0 end) + 1;
    new.status := 'applied';
    new.error := '';
  exception when others then
    new.status := 'needs_review';
    new.error := sqlerrm;
    return new;
  end;

  -- файл → в очередь перемещения (Диск или обратно на устройство)
  if new.file_id is not null then
    select * into v_file from public.inbox_files where id = new.file_id;
    if found then
      v_name := coalesce(nullif(v_file.ai_title, ''), nullif(v_file.original_name, ''), 'файл');
      select coalesce(
               (select path from public.drive_folders where folder_key = v_file.ai_folder),
               (select path from public.drive_folders where folder_key = coalesce((select folder from public.inbox_targets where table_name = t), 'other')),
               (select path from public.drive_folders where folder_key = 'other'),
               'Nexus/Разное') into v_folder_path;
      v_dest := case when exists (select 1 from public.integration_status s
                                   where s.owner_id = new.owner_id and s.drive_connected)
                     then 'drive' else 'device' end;
      insert into public.drive_archive_queue (owner_id, file_id, destination, folder_path, file_name, status)
      values (new.owner_id, new.file_id, v_dest, v_folder_path, v_name, 'pending')
      on conflict (file_id) do update
        set destination = excluded.destination, folder_path = excluded.folder_path,
            file_name = excluded.file_name, status = 'pending', attempts = 0,
            next_retry_at = now(), last_error = '';
      update public.inbox_files
         set status = 'archive_pending', linked_table = t, linked_row_id = v_row_id, updated_at = now()
       where id = new.file_id;
    end if;
  end if;

  return new;
exception when others then
  new.status := 'needs_review';
  new.error := sqlerrm;
  return new;
end $$;

drop trigger if exists inbox_items_apply on public.inbox_items;
create trigger inbox_items_apply
  before insert or update on public.inbox_items
  for each row execute function public.inbox_apply();

-- 9. Storage: приватный bucket inbox-files, путь <owner_id>/<file> -----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('inbox-files', 'inbox-files', false, 52428800)
on conflict (id) do update set public = false;

drop policy if exists inbox_files_storage_owner on storage.objects;
create policy inbox_files_storage_owner on storage.objects
  for all to authenticated
  using (bucket_id = 'inbox-files' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'inbox-files' and (storage.foldername(name))[1] = auth.uid()::text);

-- 10. Инструкции для ИИ в самой базе (table_docs) -----------------------------
insert into public.table_docs (entry_key, kind, title, body) values
(
  'inbox_items', 'table', 'inbox_items — сырые записи «бардака»: ИИ заполняет ai-поля, SQL переносит строку в целевую таблицу',
  $doc$inbox_items — единая входная таблица («бардак»). Пользователь кладёт сюда сырой текст (raw_text) или расшифровку голоса (transcript), файл — через file_id (таблица inbox_files). Читать: select * from inbox_items where owner_id = auth.uid() and status = 'new'.
Как размечать (ИИ — внешний ChatGPT/Kimi или встроенный ассистент): прочитать raw_text/transcript и файл из inbox_files (storage_path в bucket inbox-files), затем заполнить ТОЛЬКО ai-поля строки и поставить status='classified':
  target_table — одна из таблиц реестра inbox_targets (select table_name, title, folder from inbox_targets where active);
  ai_payload — JSON-объект с полями целевой таблицы (имена колонок как в таблице; id/owner_id можно не указывать — подставит алгоритм; обязательные NOT NULL поля нужны);
  ai_title — для файла: человеческое имя («Оливье с майонезом», «Договор с ООО Контора.pdf»);
  ai_folder — папка на Google Диске из словаря drive_folders (folder_key: health.medical, health.fitness, health.nutrition, health.wellbeing, health.plans, shooting.tasks, shooting.trainings, shooting.targets, notes, docs, other);
  ai_confidence, ai_note, ai_model — уверенность 0..1, пояснение, имя модели.
ПРИМЕР: update inbox_items set target_table='nutrition_meals', ai_payload='{"occurred_at":"2026-12-18T09:00:00+05","description":"Овсянка","grams":250,"kcal":300,"protein_g":10,"fat_g":6,"carbs_g":45,"confidence":0.9,"source":"inbox"}'::jsonb, ai_folder='health.nutrition', ai_confidence=0.9, ai_model='chatgpt', status='classified' where id='...';
После этого SQL-триггер inbox_apply() сам вставит строку в целевую таблицу, поставит status='applied', applied_table/applied_row_id/applied_at и (если есть файл) строку в drive_archive_queue. Если цель неверна — просто исправьте target_table (и при необходимости ai_payload) у применённой строки: триггер удалит старую запись из applied_table и вставит в новую таблицу (переезд), в inbox_apply_log останется запись. Статусы: new → classified → applied | needs_review (смотри error). В целевые таблицы напрямую не пиши.$doc$
),
(
  'inbox_files', 'table', 'inbox_files — файлы «бардака»: буфер в Supabase Storage для ИИ, затем перемещение на Google Диск или на устройство',
  $doc$inbox_files — учёт файлов записей бардака. Строка создаётся приложением: storage_path (bucket inbox-files, путь <owner_id>/<file>), original_name, mime, size, sha256, status='uploaded'. Файл скачивается ИИ по storage API (bucket приватный, доступ владельцу по JWT). ИИ заполняет ai_title (человеческое имя по содержимому, например название блюда или «Договор с ООО Контора») и ai_folder (folder_key из drive_folders) и может поставить status='classified'. Когда строка inbox_items с этим file_id применена, триггер создаёт задачу в drive_archive_queue и ставит сюда status='archive_pending', linked_table/linked_row_id. Дальше детерминированный воркер (приложение или Edge Function) перемещает файл: на Google Диск (если подключён → status='archived', drive_file_id, drive_url, archived_at, объект Storage удаляется) или обратно на устройство (если Диска нет → status='on_device', Storage удаляется). В базе остаются только текст 1:1 и ссылка на оригинал; бинарных данных в таблицах нет.$doc$
),
(
  'drive_archive_queue', 'table', 'drive_archive_queue — очередь перемещения файлов: что, куда и с каким именем уходит на Google Диск или на устройство',
  $doc$drive_archive_queue заполняется триггером inbox_apply(): file_id, destination ('drive' — если у владельца подключён Google Диск, иначе 'device'), folder_path (например Nexus/Здоровье/Медкарта), file_name (ai_title или original_name), status ('pending' → 'uploading' → 'archived' | 'on_device' | 'failed'), attempts, next_retry_at, last_error, drive_file_id, drive_url, archived_at. Обрабатывает очередь воркер (телефонное приложение или серверная Edge Function): НЕ ИИ. ИИ только заполняет ai_title/ai_folder в inbox_files и target_table/ai_payload в inbox_items.$doc$
),
(
  'inbox_targets', 'table', 'inbox_targets — белый список целевых таблиц для target_table',
  $doc$inbox_targets: table_name (значение для inbox_items.target_table), title (что это), folder (папка Диска по умолчанию из drive_folders), active. Новая целевая таблица добавляется строкой в этот реестр (и должна существовать в public с колонкой id).$doc$
),
(
  'drive_folders', 'table', 'drive_folders — словарь папок Google Диска: Nexus/<пространство>/<папка данных>',
  $doc$drive_folders: folder_key (значение для inbox_files.ai_folder), path (полный путь на Диске от корня, например Nexus/Здоровье/Медкарта), title. ИИ выбирает только folder_key из этого словаря; полный путь берёт алгоритм.$doc$
)
on conflict (entry_key) do update
  set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Дополнение к инструкции task_drafts (созданной sql/task-drafts.sql):
-- как создать черновик задания через общий inbox_items.
update public.table_docs
   set body = body || $more$

Создание черновика задания через общий inbox (решения 18.12.2026): черновик можно положить как строку inbox_items (source='text'|'voice'|'file', raw_text — текст идеи, transcript — расшифровка голоса, file_id — файл из inbox_files) и разметить: target_table='task_drafts', ai_payload={"text":"...","transcript":"...","file_name":"...","audio_ms":0}, ai_folder='shooting.tasks', status='classified'. Триггер inbox_apply() сам вставит строку в task_drafts (id подставит алгоритм) и поставит файл в очередь drive_archive_queue (папка Nexus/Стрельба/Задания).$more$
 where entry_key = 'task_drafts';

-- Проверка: какие объекты созданы (все present = true)
select name, exists (
  select 1 from information_schema.tables
  where table_schema = 'public' and table_name = name
) as present
from unnest(array['inbox_items','inbox_files','drive_archive_queue','inbox_targets','drive_folders','inbox_apply_log','integration_status']) as name
order by name;
