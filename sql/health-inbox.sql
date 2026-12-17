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
