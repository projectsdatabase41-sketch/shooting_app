-- Nexus Anthropometry: flexible user template of body measurements (height,
-- weight, girths — or any custom parameters). One row = one measurement of one
-- parameter. The app (AnthropometryScreen) reads/writes it via RLS; the AI may
-- fill rows from photos/files/messages with source = 'ai' (never invent values).
-- Part of the personal database: safe to run on an existing project.

create table if not exists public.anthropometry (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null default auth.uid(),
  measured_at timestamptz not null,
  name        text not null,
  value       double precision not null,
  unit        text not null default '',
  grp         text not null default '',
  note        text not null default '',
  source      text not null default 'user',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create index if not exists anthropometry_owner_name_idx
  on public.anthropometry(owner_id, name, measured_at);

alter table public.anthropometry enable row level security;

drop policy if exists "anthropometry_owner" on public.anthropometry;
create policy "anthropometry_owner" on public.anthropometry
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

revoke all on public.anthropometry from anon;
grant select, insert, update, delete on public.anthropometry to authenticated;

-- AI-facing description in table_docs.
insert into public.table_docs (entry_key, kind, title, body) values (
  'anthropometry', 'table', 'anthropometry - Nexus Anthropometry (flexible body measurements)',
  $doc$Nexus Anthropometry is the user's flexible template of body parameters: height, weight, girths, or any custom ones. One row = one measurement of one parameter.

Columns: id uuid PK; owner_id uuid (RLS owner = auth.uid()); measured_at timestamptz — real measurement date (not now()); name text — parameter name (e.g. 'Рост', 'Вес', 'Обхват груди'); value double precision; unit text (e.g. 'cm', 'kg'); grp text — group (e.g. 'Тело', 'Обхваты'), '' = without group; note text; source text — 'user' (default, entered by the user in the app) or 'ai' (filled by the AI from photos/files/messages); created_at, updated_at.

The AI may insert rows with name, value, unit, measured_at, grp, note and source='ai' when the user asks to record measurements from a photo/file/message. Never invent values: what is not in the source — do not write. owner_id must be set explicitly in SQL Editor (auth.uid() is empty there) = owner id from auth.users.$doc$
)
on conflict (entry_key) do update set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

notify pgrst, 'reload schema';

-- Verification (should return 1 row: present = true)
select exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'anthropometry') as present;
