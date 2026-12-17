-- Nexus: shot note templates (short ready-made phrases for shot reviews),
-- synced between the device and the owner's personal Supabase project.
-- Part of the personal database: safe to run on an existing project.

create table if not exists public.shot_note_templates (
  id          text primary key,
  owner_id    uuid not null default auth.uid(),
  text        text not null,
  direction   text not null default '',
  usage_count integer not null default 0,
  source      text not null default 'builtin',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

alter table public.shot_note_templates enable row level security;
drop policy if exists "shot_note_templates_owner" on public.shot_note_templates;
create policy "shot_note_templates_owner" on public.shot_note_templates
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create or replace function public.shot_note_templates_touch() returns trigger
language plpgsql as $$
begin new.updated_at = now(); return new; end $$;
drop trigger if exists shot_note_templates_touch on public.shot_note_templates;
create trigger shot_note_templates_touch before update on public.shot_note_templates
  for each row execute function public.shot_note_templates_touch();

revoke all on public.shot_note_templates from anon;
grant select, insert, update, delete on public.shot_note_templates to authenticated;

-- AI-facing description in table_docs.
insert into public.table_docs (entry_key, kind, title, body) values (
  'shot_note_templates', 'table', 'shot_note_templates - ready-made shot review phrases',
  $doc$shot_note_templates stores short ready-made phrases for reviews of individual shots (the buttons shown in the note field of the Nexus app). Each row: text (a short first-person phrase, e.g. "I stand right of the target"), direction ('right'/'left'/'up'/'down' or empty - the direction the shot drifts because of this mistake), usage_count (how often the athlete picked it), source ('builtin', 'user' or 'ai'), created_at, updated_at.
The AI may add new rows based on the athlete's shot note history (comments.level = 'shot', comments.text): keep phrases short and template-like, do not duplicate existing text, attach direction when the error pushes shots right/left/up/down (e.g. standing right of the target -> shots go right -> direction 'right').
The app suggests at most 10 phrases per shot, putting direction-matched ones first. Rows are visible only to their owner (RLS owner_id = auth.uid()).$doc$
)
on conflict (entry_key) do update set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Verification (should return 1 row: present = true)
select exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'shot_note_templates') as present;
