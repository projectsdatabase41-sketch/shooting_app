-- Nexus miniapp lifecycle (personal database).
--
-- An installed miniapp may own namespaced tables (ma_*).  The installation
-- registry records the manifest and the exact list of objects that belong to
-- the app.  Physical DROP TABLE is intentionally NOT done by the mobile app:
-- the owner's web AI (or the owner in SQL Editor) performs it after the app
-- queues a cleanup request.  This file only enqueues and tracks the request.

create table if not exists public.miniapp_installations (
  id              uuid primary key default gen_random_uuid(),
  owner_id        uuid not null default auth.uid(),
  app_id          text not null,
  title           text not null default '',
  role            text not null default 'owner',
  manifest        jsonb not null default '{}'::jsonb,
  code_hash       text not null default '',
  permissions     jsonb not null default '{}'::jsonb,
  status          text not null default 'installed',
  provider_app_id text not null default '',
  installed_at    timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  delete_requested_at timestamptz,
  unique (owner_id, app_id)
);

create table if not exists public.miniapp_cleanup_queue (
  id           uuid primary key default gen_random_uuid(),
  owner_id     uuid not null default auth.uid(),
  app_id       text not null,
  title        text not null default '',
  tables       text[] not null default '{}'::text[],
  functions    text[] not null default '{}'::text[],
  status       text not null default 'pending',
  requested_at timestamptz not null default now(),
  processed_at timestamptz,
  error        text
);

alter table public.miniapp_installations enable row level security;
alter table public.miniapp_cleanup_queue enable row level security;

drop policy if exists "miniapp_installations_owner" on public.miniapp_installations;
create policy "miniapp_installations_owner" on public.miniapp_installations
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

drop policy if exists "miniapp_cleanup_owner" on public.miniapp_cleanup_queue;
create policy "miniapp_cleanup_owner" on public.miniapp_cleanup_queue
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

revoke all on public.miniapp_installations from anon;
revoke all on public.miniapp_cleanup_queue from anon;
grant select, insert, update, delete on public.miniapp_installations to authenticated;
grant select, insert, update, delete on public.miniapp_cleanup_queue to authenticated;

create or replace function public.miniapp_installations_touch() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;
drop trigger if exists miniapp_installations_touch on public.miniapp_installations;
create trigger miniapp_installations_touch before update on public.miniapp_installations
  for each row execute function public.miniapp_installations_touch();

-- Queue a physical cleanup.  Object names come ONLY from the registered
-- manifest and must use the ma_ namespace; the client cannot pass arbitrary
-- table names.  The app should call this before deleting its miniapps row.
create or replace function public.miniapp_request_delete(p_app_id text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_manifest jsonb;
  v_title text := '';
  v_tables text[] := '{}'::text[];
  v_functions text[] := '{}'::text[];
  v_id uuid;
  v_tables_json jsonb;
  v_functions_json jsonb;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if p_app_id is null or length(trim(p_app_id)) = 0 then
    raise exception 'app_id required';
  end if;

  select id into v_id from public.miniapp_cleanup_queue
   where owner_id = v_uid and app_id = p_app_id and status in ('pending', 'processing')
   limit 1;
  if v_id is not null then
    return v_id;
  end if;

  select manifest, coalesce(title, '') into v_manifest, v_title
    from public.miniapp_installations
   where owner_id = v_uid and app_id = p_app_id
   for update;
  if not found then
    select coalesce(title, '') into v_title from public.miniapps
     where owner_id = v_uid and id::text = p_app_id limit 1;
    if not found then
      raise exception 'miniapp not found';
    end if;
    v_manifest := '{}'::jsonb;
  end if;

  v_tables_json := case when jsonb_typeof(v_manifest->'owned_tables') = 'array'
                        then v_manifest->'owned_tables' else '[]'::jsonb end;
  v_functions_json := case when jsonb_typeof(v_manifest->'owned_functions') = 'array'
                           then v_manifest->'owned_functions' else '[]'::jsonb end;

  select coalesce(array_agg(distinct t), '{}'::text[]) into v_tables
    from jsonb_array_elements_text(v_tables_json) t
   where t ~ '^ma_[a-z0-9_]+$' and length(t) <= 63;
  select coalesce(array_agg(distinct f), '{}'::text[]) into v_functions
    from jsonb_array_elements_text(v_functions_json) f
   where f ~ '^ma_[a-z0-9_]+$' and length(f) <= 63;

  update public.miniapp_installations
     set status = 'deleting', delete_requested_at = now()
   where owner_id = v_uid and app_id = p_app_id;

  insert into public.miniapp_cleanup_queue(owner_id, app_id, title, tables, functions)
  values (v_uid, p_app_id, v_title, v_tables, v_functions)
  returning id into v_id;
  return v_id;
end $$;

revoke all on function public.miniapp_request_delete(text) from public;
grant execute on function public.miniapp_request_delete(text) to authenticated;

-- Called by the executor after DROP TABLE / DROP FUNCTION has finished (or
-- failed).  A service-role AI can also update the queue row directly.
create or replace function public.miniapp_cleanup_done(p_id uuid, p_error text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  update public.miniapp_cleanup_queue
     set status = case when p_error is null then 'done' else 'failed' end,
         processed_at = now(),
         error = p_error
   where id = p_id and owner_id = v_uid;
  if not found then
    raise exception 'cleanup request not found';
  end if;
end $$;

revoke all on function public.miniapp_cleanup_done(uuid, text) from public;
grant execute on function public.miniapp_cleanup_done(uuid, text) to authenticated;

insert into public.table_docs (entry_key, kind, title, body) values (
  'miniapp_lifecycle', 'table', 'miniapp_installations, miniapp_cleanup_queue - installed miniapp manifests and pending physical cleanup',
  $doc$These tables belong to the personal Nexus database and are used for miniapps that own tables.

miniapp_installations: one row per installed miniapp. app_id is the miniapps.id (or a stable library id); title; role = owner | provider | client; manifest jsonb; permissions jsonb; code_hash; provider_app_id for the paired client/provider app; status = installed | deleting. The manifest MUST have owned_tables and owned_functions arrays. Every owned table/function MUST use the ma_ prefix (for example ma_shop_cart, ma_shop_quote). A cleanup request only accepts names from this manifest matching ^ma_[a-z0-9_]+$, so an attacker cannot drop core tables through miniapp_request_delete.

miniapps.manifest shape: {"manifest_version":1,"role":"owner|provider|client","description":"...","owned_tables":["ma_..."],"owned_functions":["ma_..."],"provider_app_id":"...","data_disclosure":{"sees":"...","stores":"...","sends":"...","others_see":"...","deletion":"..."}}. data_disclosure is plain-language text, all five fields are required for publication. Never put keys, tokens, or service_role in code/manifest. A mini-app that only uses its own `data` cell may keep manifest = {}.

miniapp_cleanup_queue: rows with status pending are work for the owner's web AI (or for the owner in SQL Editor). The executor must export the app data first, revoke shares/connections, then DROP TABLE IF EXISTS public.<table> CASCADE for every table in "tables" (and DROP FUNCTION for functions), then update status to done (or call miniapp_cleanup_done(id)). The app never runs DROP itself and never has a service_role key. Never drop tables that are not in this queue. miniapps row deletion alone does NOT delete ma_* tables.

RPCs: miniapp_request_delete(p_app_id text) authenticated -> queue id; marks installation deleting and enqueues its manifest-owned ma_* objects. miniapp_cleanup_done(p_id uuid, p_error text default null) authenticated -> marks done/failed. Calling delete from the app is the only step the user needs; physical cleanup is asynchronous.
$doc$
)
on conflict (entry_key) do update set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Verification: should return one row with present = true.
select exists (select 1 from information_schema.tables
               where table_schema = 'public' and table_name = 'miniapp_installations') as present;
