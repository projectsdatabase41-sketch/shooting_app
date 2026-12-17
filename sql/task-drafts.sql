-- Nexus: task drafts — free-form task ideas saved by the athlete/coach
-- (text, optional file/photo name, voice transcript). The draft stays RAW here.
-- Later the built-in editor ("Собрать с ИИ") or an EXTERNAL AI connected to this
-- database (ChatGPT / Kimi / a PC assistant) reads the draft and writes a
-- ready task into tasks / task_stages / task_steps.
-- Safe to run on an existing personal project.

create table if not exists public.task_drafts (
  id                text primary key,
  owner_id          uuid not null default auth.uid(),
  created_at        timestamptz not null default now(),
  text              text not null default '',
  transcript        text not null default '',
  file_name         text not null default '',
  audio_ms          integer not null default 0,
  status            text not null default 'new',
  converted_task_id uuid,
  error             text not null default '',
  drive_file_id     text not null default '',
  drive_url         text not null default '',
  updated_at        timestamptz not null default now()
);

-- Upgrade for an already existing table (the first version had no Drive link).
alter table public.task_drafts add column if not exists drive_file_id text not null default '';
alter table public.task_drafts add column if not exists drive_url text not null default '';

alter table public.task_drafts enable row level security;
drop policy if exists "task_drafts_owner" on public.task_drafts;
create policy "task_drafts_owner" on public.task_drafts
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create or replace function public.task_drafts_touch() returns trigger
language plpgsql as $$
begin new.updated_at = now(); return new; end $$;
drop trigger if exists task_drafts_touch on public.task_drafts;
create trigger task_drafts_touch before update on public.task_drafts
  for each row execute function public.task_drafts_touch();

revoke all on public.task_drafts from anon;
grant select, insert, update, delete on public.task_drafts to authenticated;

insert into public.table_docs (entry_key, kind, title, body) values
(
  'task_drafts', 'table', 'task_drafts - raw task ideas (drafts) for the AI to assemble',
  $doc$task_drafts stores RAW, unstructured ideas for training tasks, as the user wrote or dictated them in the Nexus app. A row here is NOT a task yet: the athlete will see it only as a draft.
Columns: id (text), created_at, text (what the user typed or dictated — verbatim, 1:1), transcript (speech-to-text of the voice note, if any), file_name (name of an attached photo/document, if any), audio_ms (voice clip length, ms), status ('new' = waiting, 'converted' = already turned into a task, 'rejected'), converted_task_id (uuid of the created task), error, drive_file_id, drive_url.
Attached files and photos: the ORIGINAL binary is uploaded to the owner's Google Drive (folder "Nexus/Tasks originals"; see drive_file_id, drive_url) and is the authoritative source of the document. The database stores ONLY the text form, extracted 1:1 (text + transcript) — there is no binary file content in Supabase; read text/transcript for the content and use drive_url to point the user to the original if needed.
How to assemble a draft into a ready task (when the user asks you to): read rows with status = 'new'; build the plan from text + transcript using the tasks structure described in the table_docs entries for 'tasks', 'task_stages' and 'task_steps'; insert the rows (use gen_random_uuid() for ids); then update the draft: status = 'converted', converted_task_id = the new task id. The task immediately appears in the app under Shooting -> Tasks for the owner of this database. Never invent shooting parameters that are not in the draft; ask the user if the structure cannot be built without an answer. Do not delete drafts unless the user asks.$doc$
),
(
  'tasks', 'table', 'tasks - training tasks (plan header)',
  $doc$tasks is the header of a training task: Task -> task_stages (strictly one after another, ordered by position) -> task_steps (ordered by position).
Columns: id uuid primary key default gen_random_uuid(), title text NOT NULL (short), coach_text text (the original description in full, as written), due_at timestamptz NULL, repeat_rule text NULL ('daily' or comma-separated weekdays 'mon,wed,fri'), group_key uuid NULL, copied_from uuid NULL, status text NOT NULL default 'active' (check: active | removed | archived), created_at timestamptz default now().
The app shows tasks where status is not removed/archived. A task is written in the language of the user's description.$doc$
),
(
  'task_stages', 'table', 'task_stages - stages of a task (ordered)',
  $doc$task_stages: id uuid primary key default gen_random_uuid(), task_id uuid NOT NULL references tasks(id) on delete cascade, position int NOT NULL (0-based order of stages), mode text NOT NULL default 'single' check (single | together | any_order | pick_one).
single = one step shown at once; together = several steps done in one session (one page); any_order = all steps must be done, the athlete picks the order; pick_one = the athlete picks ONE of the offered steps.
Example 'two at once, then a mandatory one, then two in any order': stage 0 together [A,B] -> stage 1 single [C] -> stage 2 any_order [D,E].$doc$
),
(
  'task_steps', 'table', 'task_steps - concrete steps of a stage',
  $doc$task_steps: id uuid primary key default gen_random_uuid(), stage_id uuid NOT NULL references task_stages(id) on delete cascade, position int NOT NULL (0-based order inside the stage), title text NOT NULL (2-6 words), instructions text NOT NULL default '' (full text for the athlete: what and how to do), exercise jsonb NULL, time_limit_sec int NULL, sighting jsonb NULL, note_mode text NOT NULL default 'step' check (shot | series | step | none), keep_stats boolean NOT NULL default false.
exercise — ONLY for a step that explicitly involves shooting: {"target_face_code":"rifle_10m"|"pistol_10m"|"rifle_50m"|"pistol_25m","shots":20,"series_size":10,"position":"prone"|"standing"|"kneeling"}. Do NOT add exercise to a step where no shooting is mentioned (push-ups, warm-up, stretching). sighting — {"required":true,"max_shots":10,"time_sec":300} (only what is known). note_mode: shot = note for every shot, series = after every series, step = report at the end of the step (default), none = no notes. keep_stats: true if the coach asks to keep the shared statistics from the previous step.
Parsing rule: do NOT collapse repeated blocks. If the description lists the same sequence several times in words, these are separate stages in order. Count elements by separators literally.$doc$
)
on conflict (entry_key) do update set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Verification (should return 1 row: present = true)
select exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'task_drafts') as present;
