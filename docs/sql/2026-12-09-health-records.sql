-- Таблица медкарты в ЛИЧНОМ проекте Supabase пользователя (BYOS).
--
-- Выполнить в SQL Editor своего проекта Supabase. Приложение отправляет и
-- читает эти строки напрямую с устройства по вашему токену; нашего сервера
-- в цепочке нет. Данные медицинские, поэтому доступ — только владельцу.

create table if not exists public.health_records (
  id          text primary key,
  owner_id    uuid not null references auth.users (id) on delete cascade,
  occurred_at timestamptz not null,
  discipline  text not null default 'other',
  kind        text not null default 'complaint',
  title       text not null,
  note        text not null default '',
  source      text not null default 'owner',
  icd10       text,
  sys         integer,
  dia         integer,
  pulse       integer,
  dose        text,
  frequency   text,
  days        integer,
  created_at  timestamptz not null default now()
);

create index if not exists health_records_owner_time_idx
  on public.health_records (owner_id, occurred_at desc);

alter table public.health_records enable row level security;

drop policy if exists health_records_owner on public.health_records;
create policy health_records_owner on public.health_records
  for all
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

revoke all on public.health_records from anon;
grant select, insert, update, delete on public.health_records to authenticated;
