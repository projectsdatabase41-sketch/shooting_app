-- Nexus: upgrade of an EXISTING personal database — only the health sync tables + health_inbox + AI table_docs entry.
-- Safe for a project that already has other tables (does not touch them).

-- ============================================================================
-- Синхронизация личных данных здоровья в ЛИЧНЫЙ проект Supabase (BYOS).
--
-- Питание (приёмы пищи и блюда) и физупражнения. Тренировки со стрельбой
-- синхронизируются отдельно (training_sessions/shots), медкарта — своим файлом
-- docs/sql/2026-12-09-health-records.sql.
--
-- Схема по ревью Синего 10.12:
--  * owner_id + RLS «только владелец»;
--  * updated_at ставит СЕРВЕР (триггер), клиент его не передаёт — иначе часы
--    телефона «уводят правку в прошлое»;
--  * deleted_at — tombstone: устройство, которое было офлайн, узнаёт об удалении;
--    чистка просроченных строк отдельной функцией (см. ниже).
--
-- Выполнять в SQL Editor СВОЕГО проекта. Повторный запуск безопасен.
-- ============================================================================

create extension if not exists pgcrypto;

-- Общий триггер: время правки ставит сервер.
create or replace function public.touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Питание: приёмы пищи
-- ---------------------------------------------------------------------------
create table if not exists public.nutrition_meals (
  id          text primary key,
  owner_id    uuid not null references auth.users (id) on delete cascade,
  occurred_at timestamptz not null,
  description text not null default '',
  grams       numeric not null default 0,
  kcal        numeric not null default 0,
  protein_g   numeric not null default 0,
  fat_g       numeric not null default 0,
  carbs_g     numeric not null default 0,
  confidence  numeric not null default 0,
  source      text not null default 'manual',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);
create index if not exists nutrition_meals_owner_time_idx
  on public.nutrition_meals (owner_id, occurred_at desc);

-- ---------------------------------------------------------------------------
-- Питание: справочник блюд
-- ---------------------------------------------------------------------------
create table if not exists public.nutrition_dishes (
  id                text primary key,
  owner_id          uuid not null references auth.users (id) on delete cascade,
  name              text not null,
  kcal_per_100g     numeric not null default 0,
  protein_per_100g  numeric not null default 0,
  fat_per_100g      numeric not null default 0,
  carbs_per_100g    numeric not null default 0,
  default_portion_g numeric not null default 100,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz
);
create index if not exists nutrition_dishes_owner_idx
  on public.nutrition_dishes (owner_id, updated_at desc);

-- ---------------------------------------------------------------------------
-- Физупражнения (дневник нагрузки)
-- ---------------------------------------------------------------------------
create table if not exists public.fitness_workouts (
  id           text primary key,
  owner_id     uuid not null references auth.users (id) on delete cascade,
  occurred_at  timestamptz not null,
  title        text not null default '',
  sets         integer not null default 0,
  reps         integer not null default 0,
  weight_kg    numeric not null default 0,
  rpe          numeric,
  note         text not null default '',
  activity     text not null default 'strength',
  duration_min integer,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz
);
create index if not exists fitness_workouts_owner_time_idx
  on public.fitness_workouts (owner_id, occurred_at desc);

-- ---------------------------------------------------------------------------
-- Самочувствие: одна запись на день. `field_versions` — время правки каждого
-- поля: при синхронизации побеждает более позднее значение ПО ПОЛЮ, иначе два
-- устройства за один день затирают шкалы друг друга (ревью Синего).
-- ---------------------------------------------------------------------------
create table if not exists public.self_reports (
  id             text primary key,
  owner_id       uuid not null references auth.users (id) on delete cascade,
  day            date not null,
  mood           smallint not null default 3,
  energy         smallint not null default 3,
  sleep          smallint not null default 3,
  stress         smallint not null default 3,
  pain           smallint not null default 3,
  appetite       smallint not null default 3,
  focus          smallint not null default 3,
  note           text not null default '',
  field_versions jsonb not null default '{}'::jsonb,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  unique (owner_id, day)
);
create index if not exists self_reports_owner_day_idx
  on public.self_reports (owner_id, day desc);

-- ---------------------------------------------------------------------------
-- Планы по здоровью и результаты тестов
-- ---------------------------------------------------------------------------
create table if not exists public.health_plans (
  id         text primary key,
  owner_id   uuid not null references auth.users (id) on delete cascade,
  kind       text not null default 'maintain',
  start      timestamptz not null,
  "end"      timestamptz,
  target     text not null default '',
  done       integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index if not exists health_plans_owner_idx
  on public.health_plans (owner_id, start desc);

create table if not exists public.test_results (
  id          text primary key,
  owner_id    uuid not null references auth.users (id) on delete cascade,
  kind        text not null,
  value       numeric not null default 0,
  unit        text not null default '',
  occurred_at timestamptz not null,
  note        text not null default '',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);
create index if not exists test_results_owner_time_idx
  on public.test_results (owner_id, occurred_at desc);

-- ---------------------------------------------------------------------------
-- Триггеры updated_at (пересоздаём на всех шести — идемпотентно)
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['nutrition_meals', 'nutrition_dishes', 'fitness_workouts', 'self_reports', 'health_plans', 'test_results']
  loop
    execute format('drop trigger if exists %I_touch on public.%I', t, t);
    execute format(
      'create trigger %I_touch before update on public.%I '
      'for each row execute function public.touch_updated_at()', t, t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- RLS: только владелец
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['nutrition_meals', 'nutrition_dishes', 'fitness_workouts', 'self_reports', 'health_plans', 'test_results']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I_owner on public.%I', t, t);
    execute format(
      'create policy %I_owner on public.%I for all '
      'using (auth.uid() = owner_id) with check (auth.uid() = owner_id)', t, t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Чистка удалённых строк (tombstone живёт 7 дней — запас для офлайн-устройств).
-- Без pg_cron функцию можно звать вручную; приложение её не требует.
-- ---------------------------------------------------------------------------
create or replace function public.health_sync_purge() returns integer
language plpgsql security definer set search_path = public as $$
declare removed integer := 0; n integer;
begin
  delete from nutrition_meals where deleted_at is not null and deleted_at < now() - interval '7 days';
  get diagnostics n = row_count; removed := removed + n;
  delete from nutrition_dishes where deleted_at is not null and deleted_at < now() - interval '7 days';
  get diagnostics n = row_count; removed := removed + n;
  delete from fitness_workouts where deleted_at is not null and deleted_at < now() - interval '7 days';
  get diagnostics n = row_count; removed := removed + n;
  delete from self_reports where deleted_at is not null and deleted_at < now() - interval '7 days';
  get diagnostics n = row_count; removed := removed + n;
  delete from health_plans where deleted_at is not null and deleted_at < now() - interval '7 days';
  get diagnostics n = row_count; removed := removed + n;
  delete from test_results where deleted_at is not null and deleted_at < now() - interval '7 days';
  get diagnostics n = row_count; removed := removed + n;
  return removed;
end $$;
revoke all on function public.health_sync_purge() from public;
grant execute on function public.health_sync_purge() to authenticated;

-- Проверка после запуска: три таблицы должны быть видны.
select table_name from information_schema.tables
 where table_schema = 'public'
   and table_name in ('nutrition_meals', 'nutrition_dishes', 'fitness_workouts', 'self_reports', 'health_plans', 'test_results')
 order by 1;


-- health_inbox — таблица НЕОТСОРТИРОВАННЫХ («сырых») заметок пользователя (бардак).
-- Запись попадает сюда как есть и НЕ разбирается автоматически: структурировать
-- её может любой ИИ с доступом к базе (телефон, ПК, внешний чат через плагин),
-- раскладывая заметки по нужным таблицам (питание, тренировки, самочувствие и т.д.).
-- Строки health_inbox — это черновик/входящие, а не готовая структурированная таблица.
-- Отзыв 19: неразобранные записи (health_inbox) уходят в личную базу Supabase,
-- чтобы их можно было сортировать с настольного приложения.
create table if not exists public.health_inbox (
  id text primary key,
  owner_id uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  source text,
  raw_text text,
  status text not null default 'new',
  error text,
  file_path text,
  kind text,
  space text,
  transcript text,
  pinned integer not null default 0,
  audio_ms integer not null default 0,
  wave text,
  updated_at timestamptz not null default now()
);
alter table public.health_inbox enable row level security;
drop policy if exists "health_inbox_owner" on public.health_inbox;
create policy "health_inbox_owner" on public.health_inbox
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create or replace function public.health_inbox_touch() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;
drop trigger if exists health_inbox_touch on public.health_inbox;
create trigger health_inbox_touch before update on public.health_inbox
  for each row execute function public.health_inbox_touch();

-- Grants: the app talks to the table as the signed-in owner (role authenticated).
revoke all on public.health_inbox from anon;
grant select, insert, update, delete on public.health_inbox to authenticated;

-- AI-facing description: an external AI connected to this database must know
-- what health_inbox is and how it differs from notes.
insert into public.table_docs (entry_key, kind, title, body) values (
  'health_inbox', 'table', 'health_inbox - raw unsorted notes (inbox)',
  $doc$health_inbox holds RAW UNSORTED NOTES from the Nexus app (the user's "messy inbox"). Each row is what the user wrote or dictated (raw_text / transcript), not a structured record.
It is NOT the notes table: notes is the long-term memory / knowledge base. health_inbox holds incoming health-diary entries (food, workouts, wellbeing, reminders) that have not been sorted yet.
Read it with: select id, created_at, source, coalesce(nullif(raw_text, ''), transcript) as text, status from public.health_inbox order by created_at desc.
status is 'new' until the entry is parsed. When you sort an entry, write structured rows into the proper tables (nutrition_meals, fitness_workouts, self_reports, health_plans, reminders - see their table_docs entries) and then set health_inbox.status = 'parsed' for that row. Never delete inbox rows unless the user explicitly asks.
If the table is empty although the user added notes in the app: the app must be signed in to the SAME Supabase project, and the health_inbox part of the personal install SQL (docs/sql/2026-12-15-health-inbox.sql) must be applied. Rows are visible only to their owner (Row Level Security owner_id = auth.uid()).$doc$
)
on conflict (entry_key) do update set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Verification (should return 7 rows, all present = true)
select table_name, true as present
from information_schema.tables
where table_schema = 'public'
  and table_name in ('nutrition_meals','nutrition_dishes','fitness_workouts','self_reports','health_plans','test_results','health_inbox')
order by table_name;