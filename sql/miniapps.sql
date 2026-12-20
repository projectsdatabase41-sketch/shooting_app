-- Nexus mini-apps: one row of public.miniapps = one self-contained HTML mini-app
-- (visualisation + logic + its own JSON data). The phone downloads a row on
-- demand (Settings -> Mini-app settings); the app is the WebView host and
-- exposes a small JS bridge (window.Nexus) to this database.
-- Part of the personal database: safe to run on an existing project.

create table if not exists public.miniapps (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null default auth.uid(),
  title       text not null default 'Mini-app',
  icon        text not null default '',
  version     integer not null default 1,
  code        text not null default '',
  code_hash   text generated always as (md5(code)) stored,
  permissions jsonb not null default '{}'::jsonb,
  data        jsonb not null default '{}'::jsonb,
  rev         integer not null default 1,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

alter table public.miniapps enable row level security;
drop policy if exists "miniapps_owner" on public.miniapps;
create policy "miniapps_owner" on public.miniapps
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create or replace function public.miniapps_touch() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;
drop trigger if exists miniapps_touch on public.miniapps;
create trigger miniapps_touch before update on public.miniapps
  for each row execute function public.miniapps_touch();

-- Anyone who edits the row manually (SQL editor, AI) may forget to bump
-- updated_at; several columns get it automatically (code, permissions, data
-- by the touch trigger; title changes are taken from the row itself).
revoke all on public.miniapps from anon;
grant select, insert, update, delete on public.miniapps to authenticated;

-- AI-facing description in table_docs: this is what an external AI reads
-- before creating a mini-app row.
insert into public.table_docs (entry_key, kind, title, body) values (
  'miniapps', 'table', 'miniapps - user mini-apps (one row = one HTML app)',
  $doc$public.miniapps stores Nexus mini-apps. ONE ROW = ONE MINI-APP: a complete self-contained HTML document with inline CSS and vanilla JS in "code" (visualisation, logic, counters, timers, input forms, multi-screen navigation via JS), plus the app's own JSON state in "data" (jsonb). The Nexus app downloads a row from Settings -> Mini-app settings (manual pull-to-refresh) and runs it in a sandboxed WebView.

How to create a mini-app: INSERT a row with title (short name), icon (optional key from the app icon set: dashboard, task, analytics, calendar, finance, storage, note, code, star, game, bug, brain, settings, search, chat...), version 1, code = the whole HTML document, permissions = {"tables":[...],"write":[...],"rpc":[...]} (table names the app may read via Nexus.select, tables it may insert/update via Nexus.insert/Nexus.update, and RPC functions it may call via Nexus.rpc; {} when it only needs its own data), and owner_id = the auth user id of the app's owner. CRITICAL: RLS shows a row only when owner_id = auth.uid(), so a row with another owner_id (an old uuid, another project's user, a random uuid) is INVISIBLE in the Nexus app even though it exists in the table. In the SQL editor set owner_id = (select id from auth.users where email = '<owner email>') - first check select id, email from auth.users. Leave data = '{}' and rev = 1.

Updating: PATCH code (and version + 1). The user's data in "data" must never be overwritten by a code update; the app keeps local data on update and updates only code/permissions/title/version. updated_at changes automatically.

Inside the HTML the host injects window.Nexus (Promise-based; errors reject the promise with Error.message): Nexus.getApp() -> {id,title,version}; Nexus.loadState() -> {data,rev,pending} (local state); Nexus.pullState() -> {data,rev,pending?,offline?,conflict?} (refresh from the database); Nexus.saveState(data, rev) -> {ok,rev,pending?,offline?} or, on a version conflict, {ok:false,conflict:true,rev,data} (optimistic lock: pass the rev you loaded, data must be a JSON object); Nexus.select(table, query) -> {rows:[...]} (query is a PostgREST query string like "select=*&order=created_at.desc&limit=20", the table must be listed in permissions.tables or permissions.write); Nexus.insert(table, row) -> {rows:[...]} and Nexus.update(table, patch, query) -> {rows:[...]} (tables must be in permissions.write; query is required for update, e.g. "id=eq.123"); Nexus.rpc(name, params) -> {result} (functions listed in permissions.rpc); Nexus.theme() -> {theme:{bg,surface,surface2,text,muted,primary,onPrimary,border,error,radius}}; Nexus.toast(text); Nexus.close(). CSS variables are injected into :root: --nexus-bg, --nexus-surface, --nexus-surface-2, --nexus-text, --nexus-muted, --nexus-primary, --nexus-on-primary, --nexus-border, --nexus-error, --nexus-radius.

HTML requirements: one complete document (<!DOCTYPE html><html><head>...</head><body>...</body></html>), all CSS/JS inline, NO external scripts/styles/fonts/images/CDNs (the Content-Security-Policy blocks network access; use data: images or inline SVG/emoji), NO fetch/XHR (data access only through window.Nexus), NO page reloads (multi-screen navigation = show/hide divs in JS), touch-friendly controls, respect the Nexus CSS variables so the app matches the user's theme.$doc$
)
on conflict (entry_key) do update set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Verification (should return 1 row: present = true)
select exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'miniapps') as present;
