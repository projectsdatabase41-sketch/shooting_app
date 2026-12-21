-- Nexus mini-apps: table + demo app in ONE paste (SQL Editor of the personal Supabase project).
-- Idempotent. After running: Settings -> Mini-apps -> pull down -> Load.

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

-- Temporary files for mini-apps (Nexus.uploadFile): a private Storage bucket.
-- Objects live under <owner uuid>/<miniapp uuid>/ and are deleted by the app
-- when the mini-app is closed. RLS: a user sees/creates/deletes only own folder.
insert into storage.buckets (id, name, public)
values ('miniapp-tmp', 'miniapp-tmp', false)
on conflict (id) do nothing;

drop policy if exists "miniapp_tmp_owner_select" on storage.objects;
create policy "miniapp_tmp_owner_select" on storage.objects
  for select to authenticated
  using (bucket_id = 'miniapp-tmp'
         and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "miniapp_tmp_owner_insert" on storage.objects;
create policy "miniapp_tmp_owner_insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'miniapp-tmp'
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "miniapp_tmp_owner_delete" on storage.objects;
create policy "miniapp_tmp_owner_delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'miniapp-tmp'
         and (storage.foldername(name))[1] = auth.uid()::text);

-- AI-facing description in table_docs: this is what an external AI reads
-- before creating a mini-app row.
insert into public.table_docs (entry_key, kind, title, body) values (
  'miniapps', 'table', 'miniapps - user mini-apps (one row = one HTML app)',
  $doc$public.miniapps = Nexus mini-apps. ONE ROW = ONE MINI-APP: a complete self-contained HTML document in "code" plus the app's own JSON state in "data" (jsonb). The Nexus app (Android / Web) downloads the row in "Settings → Mini-apps" (pull-to-refresh), keeps the HTML on the device and runs it in a sandboxed WebView with the JS bridge window.Nexus. The user simply asks "create a mini-app ..." — this document is the whole contract; do not ask the user for column names or for a uid, read them from this project (see OWNER_ID).

TABLE public.miniapps (PostgreSQL / Supabase):
  id           uuid primary key default gen_random_uuid()        -- generated, do not insert
  owner_id     uuid not null default auth.uid()                  -- REQUIRED, see OWNER_ID
  title        text not null default 'Mini-app'                  -- short name shown in the list and on the tile
  icon         text not null default ''                          -- optional key (see ICONS), '' = default tile icon
  version      integer not null default 1                        -- bump +1 when code changes
  code         text not null default ''                          -- the whole HTML document (see HTML CONTRACT)
  code_hash    text GENERATED ALWAYS AS (md5(code)) STORED       -- computed; NEVER insert or update it
  permissions  jsonb not null default '{}'                       -- {"tables":[…],"write":[…],"rpc":[…],"hosts":[…],"files":[…],"sensors":[…],"mic":true,"storage":true} (see PERMISSIONS)
  data         jsonb not null default '{}'                       -- the user's data for this app; NEVER overwrite on a code update
  rev          integer not null default 1                        -- optimistic lock for data; 1 for a new app
  created_at   timestamptz not null default now()
  updated_at   timestamptz not null default now()                -- trigger miniapps_touch sets it on UPDATE; do not set it
RLS policy miniapps_owner: a row is visible and editable ONLY when owner_id = auth.uid(). There is no error for a hidden row — the app simply shows an empty list.

OWNER_ID — the most common mistake (a wrong owner_id = an invisible app):
  A row saved with any other owner_id is NOT shown in Nexus, even though it exists in the table.
  This project normally has exactly one auth user. Steps:
    1) select id, email from auth.users order by created_at;   -- take that id
    2) use it explicitly as owner_id in the INSERT.
  In the SQL editor auth.uid() is NULL, so the column default does not work there.
  NEVER invent a uuid, never take an id from another project, an old example or a chat account.
  Shortcut for a one-user project: owner_id = (select id from auth.users order by created_at limit 1)

CREATE (SQL editor, any SQL-capable client, or a Supabase connector with write access):
  insert into public.miniapps (title, icon, version, code, permissions, data, rev, owner_id)
  values (
    'Blood pressure diary',             -- title
    'analytics',                        -- icon key or ''
    1,                                  -- version
    $html$<!DOCTYPE html> … </html>$html$,   -- the complete document; dollar-quoting saves escaping
    '{}'::jsonb,                        -- permissions; '{}' when the app keeps everything in its own data
    '{}'::jsonb,                        -- data for a new app
    1,                                  -- rev
    (select id from auth.users order by created_at limit 1)   -- OWNER_ID, see above
  )
  returning id, title, version;
  Only title, code and owner_id are essential (title/code have defaults, but supply them).
  Do NOT mention code_hash, created_at, updated_at (computed / default), and do not generate id (unless you need it for the answer).
  After the INSERT tell the user: open Nexus → Settings → Mini-apps → pull the list down (refresh from the database) → "Load" at the app. The tile appears on the home screen.

UPDATE the code (never touch data or rev when only the HTML changes — the user's data must survive):
  update public.miniapps
     set code = $html$…new complete HTML…$html$, version = version + 1
   where id = '<id>';
  updated_at and code_hash recalculate automatically. data/rev stay as they are.
  Rename / change icon: update … set title = '…', icon = '…' where id = '<id>';
DELETE: delete from public.miniapps where id = '<id>'; (the installed copy stays on the phone until removed in the app)

ICONS (optional; any other string = default tile icon):
  dashboard, task, analytics, calendar, finance, storage, note, code, star, game, bug, brain, settings, search, chat, cloud, link, api, folder, mail, spreadsheet, document, database, terminal, video, image, music, shopping, globe, lock, bookmark

HTML CONTRACT — a single self-contained document; everything else is blocked by the WebView:
  - One complete document: <!DOCTYPE html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no"><title>…</title><style>…</style></head><body>…<script>…</script></body></html>. All CSS in <style>, all JS in <script> (vanilla JS, no frameworks, no build step).
  - NO external resources directly in HTML: no <script src>, <link href>, @import, CDN, external fonts/images. Content-Security-Policy blocks the direct network (default-src 'none'; connect-src 'none'). Use inline SVG, emoji, data: URIs and the data: URLs returned by Nexus.pickImage/pickFile. The internet is reachable ONLY through Nexus.fetch (hosts allowed in permissions.hosts) and Nexus.openUrl.
  - NO window.fetch / XMLHttpRequest / WebSocket / localStorage / IndexedDB (blocked or useless here). All data goes through window.Nexus (own state in "data", permitted tables through Nexus.select/insert/update/rpc, the internet through Nexus.fetch).
  - NO page navigation or reload: the WebView cancels URL changes. Multi-screen = show/hide divs or innerHTML in JS.
  - Touch-friendly: buttons at least ~44 px high, no hover-only controls, works at 320–430 px width (and on a tablet). Optionally respect safe areas (env(safe-area-inset-*)).
  - Theme: the host injects CSS variables on :root — --nexus-bg, --nexus-surface, --nexus-surface-2, --nexus-text, --nexus-muted, --nexus-primary, --nexus-on-primary, --nexus-border, --nexus-error, --nexus-radius. Use them with fallbacks, e.g. background: var(--nexus-bg, #111318); color: var(--nexus-text, #f4f5f7); so the app matches the user's theme.
  - The document must render even if window.Nexus is absent (opened in a browser for a test) — wrap every Nexus call in try/catch.

window.Nexus JS BRIDGE (all methods return Promises; on failure they reject with Error.message):
  Nexus.getApp() -> {id, title, version}
  Nexus.loadState() -> {data, rev, pending}                       // local copy of this app's "data"
  Nexus.pullState() -> {data, rev, pending?, offline?, conflict?} // fresh data from the database
  Nexus.saveState(data, rev) -> {ok, rev, pending?, offline?} | {ok:false, conflict:true, rev, data}
        // optimistic lock: pass the rev you loaded; data must be a JSON object; if conflict:true use fresh r.data/r.rev (merge and save again or show it)
  Nexus.select(table, query) -> {rows:[…]}   // query is a PostgREST query string, e.g. "select=*&order=created_at.desc&limit=20"; table must be in permissions.tables or permissions.write
  Nexus.insert(table, row) -> {rows:[…]}     // table must be in permissions.write
  Nexus.update(table, patch, query) -> {rows:[…]}  // table in permissions.write; query is REQUIRED, e.g. "id=eq.123"
  Nexus.rpc(name, params) -> {result}        // names listed in permissions.rpc
  Nexus.theme() -> {theme:{bg,surface,surface2,text,muted,primary,onPrimary,border,error,radius}}
  Nexus.toast(text)  — short notice inside the app;  Nexus.close() — close the mini-app
  Nexus.fetch(url, {method:"GET", headers:{}, body, timeoutSec:20}) -> {status, headers, body} | {status, headers, bodyBase64}
        // https only; url host MUST match permissions.hosts (exact host or "*.example.com" for subdomains). Redirects to a non-allowed host are rejected. Methods GET/POST/PUT/PATCH/DELETE/HEAD; timeout ≤ 30 s; response ≤ 3 MB. body may be a string or an object (sent as JSON). Use it for REST APIs, webhooks, public sites; do not use window.fetch.
  Nexus.openUrl(url) -> {ok:true}   // open an allowed https URL in the phone's browser
  Nexus.pickImage({source:"gallery"|"camera", maxSize:1600, quality:80}) -> {name, mime, size, dataUrl}   // needs permissions.files "image" (gallery) or "camera"; the image is resized/compressed by the host; user picks it in the system picker
  Nexus.pickFile({extensions:["pdf","csv"]}) -> {name, mime, size, dataUrl}   // needs permissions.files "document"; file ≤ 5 MB; dataUrl = data:<mime>;base64,…
  Nexus.uploadFile(name, dataUrl, mime?) -> {bucket, path, size}   // needs permissions.storage:true and a signed-in personal database; uploads the picked/generated file ONCE to Supabase Storage bucket "miniapp-tmp" under the user's folder; these files are deleted automatically when the mini-app is closed. Do NOT put big base64 in data/saveState.
  Nexus.startRecording({maxSeconds:30}) -> {ok, maxSeconds, mime};  Nexus.stopRecording() -> {name, mime, size, seconds, dataUrl}   // needs permissions.mic:true; max 60 s
  Nexus.transcribe({seconds:8}) -> {text}   // needs permissions.mic:true; system speech recognition (on-device/OS service), returns recognized text
  Nexus.motion() -> {accel:{x,y,z}|null, gyro:{x,y,z}|null, t}   // needs permissions.sensors ("accel"/"gyro"); latest sample, poll every 50–100 ms while the screen needs it
PERMISSIONS (jsonb, default '{}'):
  {"tables":["fitness_workouts"], "write":["fitness_workouts"], "rpc":[], "hosts":["api.example.com"], "files":["image","camera","document"], "sensors":["accel","gyro"], "mic":true, "storage":true}
  Every capability is DENIED unless listed: tables = tables/views READ via Nexus.select; write = tables INSERT/UPDATE; rpc = RPC names; hosts = internet hosts for Nexus.fetch/Nexus.openUrl (exact host or "*.example.com" — subdomains only; https only); files = "image" (gallery), "camera" (take a photo), "document" (file picker); sensors = "accel" and/or "gyro"; mic = true allows startRecording/stopRecording/transcribe; storage = true allows uploadFile.
  Keep '{}' when the app only needs its own "data" (Nexus.loadState/saveState/pullState). Do not grant more than the app uses.
  API keys, tokens, links: if the user asks to embed them, put them as constants at the top of <script> and pass them via Nexus.fetch headers/query — the code lives only in the user's personal row (RLS owner-only). Never put the user's Nexus/Supabase auth token or service key into the HTML.
  Files/photos: pick via Nexus.pickImage/pickFile (result contains dataUrl), process in JS; if the file must leave the phone, call Nexus.uploadFile once — the host deletes uploaded objects on close. Keep "data" small (text/numbers, not base64 images).
  Data in other app tables follows the general Nexus rules (owner_id = auth.uid(), RLS) — see table_docs.nexus_ai_guide.

MINIMAL SELF-SAVING PATTERN (copy this shape for apps with state):
  let state = {items: []}, rev = 1;
  async function load(){ try{ const s = await Nexus.pullState(); if (s && s.data && typeof s.data === 'object') state = s.data; rev = (s && s.rev) || 1; }catch(e){} render(); }
  async function save(){ try{ const r = await Nexus.saveState(state, rev); if (r && r.ok) rev = r.rev; else if (r && r.conflict){ state = r.data; rev = r.rev; render(); } }catch(e){} }
  render() redraws the UI from state; call save() after each user change.
  Store arbitrary JSON in data, e.g. {"items":[…],"history":[…]}.

CHECKLIST BEFORE YOU ANSWER THE USER:
  1. code is ONE complete HTML document, all CSS/JS inline, no direct external URLs/fetch (internet only through Nexus.fetch + permissions.hosts).
  2. Own state is saved through window.Nexus (loadState/pullState/saveState), not localStorage.
  3. INSERT sets owner_id to a real auth.users id of THIS project (never a random uuid, never relied on auth.uid() in the SQL editor).
  4. INSERT does not list code_hash/updated_at; data '{}', rev 1 for a new app; on a code update data/rev are untouched and version = version + 1.
  5. permissions is '{}' unless the app really needs other tables, RPC, hosts, files, sensors, mic or storage; list only what the code uses.
  6. End with how to open it: Nexus → Settings → Mini-apps → pull the list down → "Load".
$doc$
)
on conflict (entry_key) do update set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Verification (should return 1 row: present = true)
select exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'miniapps') as present;


-- Демо-миниприложение Nexus: «Счётчик и таймер».
-- Запускать ПОСЛЕ sql/miniapps.sql (в SQL Editor личной базы).
-- Владелец = первый пользователь auth.users (личная база одного владельца).
-- Если знаете свой auth uid — подставьте его вместо подзапроса.

insert into public.miniapps (owner_id, title, icon, version, code, permissions)
select (select id from auth.users order by created_at limit 1),
       'Счётчик и таймер', 'task', 1, $app$<!DOCTYPE html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Счётчик и таймер</title>
<style>
  * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
  html, body { margin: 0; padding: 0; background: var(--nexus-bg, #101014); }
  body {
    color: var(--nexus-text, #f2f2f5);
    font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
    padding: 16px 16px 32px;
    min-height: 100vh;
  }
  h1 { font-size: 20px; margin: 4px 0 2px; }
  .muted { color: var(--nexus-muted, #9a9aa5); font-size: 13px; }
  .card {
    background: var(--nexus-surface, #1b1b22);
    border: 1px solid var(--nexus-border, #2c2c36);
    border-radius: var(--nexus-radius, 16px);
    padding: 18px;
    margin-top: 14px;
  }
  .big {
    font-size: 64px;
    font-weight: 700;
    text-align: center;
    line-height: 1.1;
    margin: 6px 0 12px;
    font-variant-numeric: tabular-nums;
  }
  .row { display: flex; gap: 10px; justify-content: center; flex-wrap: wrap; }
  button {
    font: inherit;
    font-weight: 600;
    border: none;
    border-radius: 14px;
    padding: 14px 18px;
    min-width: 64px;
    min-height: 48px;
    background: var(--nexus-surface-2, #262630);
    color: var(--nexus-text, #f2f2f5);
    cursor: pointer;
  }
  button.primary { background: var(--nexus-primary, #6c8cff); color: var(--nexus-on-primary, #08101f); }
  button:active { transform: scale(0.97); }
  .timer { font-size: 36px; text-align: center; margin: 4px 0 12px; font-variant-numeric: tabular-nums; }
  .status { margin-top: 12px; min-height: 18px; font-size: 12px; color: var(--nexus-muted, #9a9aa5); text-align: center; }
  .screen { display: none; }
  .screen.active { display: block; }
  .nav { display: flex; gap: 8px; margin-top: 14px; }
  .nav button { flex: 1; }
</style>
</head>
<body>
  <div id="screen-home" class="screen active">
    <h1>Счётчик</h1>
    <div class="muted">Данные хранятся в вашей личной базе.</div>
    <div class="card">
      <div class="big" id="count">0</div>
      <div class="row">
        <button id="minus" aria-label="Уменьшить">−</button>
        <button id="plus" class="primary" aria-label="Увеличить">+</button>
        <button id="reset">Сброс</button>
      </div>
      <div class="status" id="status"></div>
    </div>
    <div class="nav">
      <button onclick="show('screen-timer')">Таймер →</button>
    </div>
  </div>

  <div id="screen-timer" class="screen">
    <h1>Таймер</h1>
    <div class="muted">Идёт на смартфоне, в базу не пишется.</div>
    <div class="card">
      <div class="timer" id="timer">00:00</div>
      <div class="row">
        <button id="t-start" class="primary">Старт</button>
        <button id="t-pause">Пауза</button>
        <button id="t-reset">Сброс</button>
      </div>
    </div>
    <div class="nav">
      <button onclick="show('screen-home')">← Счётчик</button>
    </div>
  </div>

<script>
(function () {
  'use strict';
  var state = { count: 0 };
  var rev = 1;
  var saving = false;

  function $(id) { return document.getElementById(id); }
  function setStatus(text) { $('status').textContent = text || ''; }
  function render() { $('count').textContent = String(state.count); }
  function show(id) {
    var all = document.querySelectorAll('.screen');
    for (var i = 0; i < all.length; i++) all[i].classList.remove('active');
    $(id).classList.add('active');
  }
  window.show = show;

  function adopt(data, newRev) {
    state = Object.assign({ count: 0 }, data || {});
    if (typeof state.count !== 'number' || !isFinite(state.count)) state.count = 0;
    rev = newRev || rev;
    render();
  }

  async function init() {
    try {
      var st = await Nexus.loadState();
      adopt(st.data, st.rev || 1);
      if (st.pending) setStatus('Есть несохранённые изменения');
      else setStatus('Загружено');
      var fresh = await Nexus.pullState();
      if (fresh) {
        adopt(fresh.data, fresh.rev || rev);
        if (fresh.offline) setStatus('Нет сети — данные с устройства');
        else if (fresh.conflict) setStatus('Данные обновлены с другого устройства');
        else setStatus('Данные актуальны');
      }
    } catch (e) {
      setStatus('Мост недоступен: ' + (e && e.message ? e.message : e));
    }
  }

  async function persist() {
    if (saving) return;
    saving = true;
    try {
      var r = await Nexus.saveState(state, rev);
      if (r && r.ok === false && r.conflict) {
        adopt(r.data, r.rev);
        setStatus('Данные изменились в другом месте — показаны свежие');
      } else {
        rev = r.rev || rev;
        setStatus(r.pending ? 'Сохранено на устройстве (нет сети)' : 'Сохранено');
      }
    } catch (e) {
      setStatus('Ошибка сохранения: ' + (e && e.message ? e.message : e));
    } finally {
      saving = false;
    }
  }

  $('plus').addEventListener('click', function () { state.count += 1; render(); persist(); });
  $('minus').addEventListener('click', function () { state.count -= 1; render(); persist(); });
  $('reset').addEventListener('click', function () {
    state.count = 0; render(); persist();
  });

  // Таймер — локальный, на устройстве.
  var timerLeft = 0;       // секунды
  var timerRunning = false;
  var timerHandle = null;
  var timerTotal = 0;

  function fmt(s) {
    var m = Math.floor(s / 60);
    var r = s % 60;
    return (m < 10 ? '0' : '') + m + ':' + (r < 10 ? '0' : '') + r;
  }
  function drawTimer() { $('timer').textContent = fmt(timerLeft); }
  function tick() {
    if (!timerRunning) return;
    timerLeft += 1;
    drawTimer();
  }
  $('t-start').addEventListener('click', function () {
    if (timerRunning) return;
    if (timerLeft === 0) timerTotal = 0;
    timerRunning = true;
    if (timerHandle) clearInterval(timerHandle);
    timerHandle = setInterval(tick, 1000);
  });
  $('t-pause').addEventListener('click', function () {
    timerRunning = false;
    if (timerHandle) { clearInterval(timerHandle); timerHandle = null; }
  });
  $('t-reset').addEventListener('click', function () {
    timerRunning = false;
    if (timerHandle) { clearInterval(timerHandle); timerHandle = null; }
    timerLeft = 0;
    drawTimer();
  });

  render();
  drawTimer();
  init();
})();
</script>
</body>
</html>
$app$, '{}'::jsonb
where not exists (
  select 1 from public.miniapps where title = 'Счётчик и таймер'
);

select id, title, version, length(code) as code_chars, rev
from public.miniapps order by updated_at desc;
