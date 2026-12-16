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
