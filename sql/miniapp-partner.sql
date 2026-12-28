-- Nexus mini-app partner access (personal database of the provider app).
--
-- A provider app (for example a 3D-print shop) can let a buyer's mini-app call
-- specific read-only/order RPCs without sharing database credentials.  The
-- owner issues a scoped capability token; the provider's own SECURITY DEFINER
-- RPC validates it by calling miniapp_partner_check(p_token, 'catalog').
-- Only the sha256 of the token is stored here.  The buyer never gets SELECT
-- rights on provider tables and cannot name arbitrary tables.
--
-- Run in the provider's PERSONAL database.  See docs/chat-personal-inbox.md
-- for the similar inbox capability pattern and docs/miniapps-partner.md.

create table if not exists public.miniapp_partner_grants (
  id             uuid primary key default gen_random_uuid(),
  owner_id       uuid not null default auth.uid(),
  partner_app_id text not null,
  label          text not null default '',
  token_hash     text not null,
  scopes         jsonb not null default '["catalog"]'::jsonb,
  active         boolean not null default true,
  created_at     timestamptz not null default now(),
  revoked_at     timestamptz,
  last_used_at   timestamptz,
  unique (owner_id, partner_app_id)
);

create index if not exists miniapp_partner_grants_hash_idx
  on public.miniapp_partner_grants(token_hash) where active;

alter table public.miniapp_partner_grants enable row level security;

drop policy if exists "miniapp_partner_grants_owner" on public.miniapp_partner_grants;
create policy "miniapp_partner_grants_owner" on public.miniapp_partner_grants
  for select using (owner_id = auth.uid());

revoke all on public.miniapp_partner_grants from anon, authenticated;
grant select on public.miniapp_partner_grants to authenticated;

-- Issue or rotate a capability for one buyer mini-app.  p_scopes is a JSON
-- array of short scope names, e.g. ["catalog","quote"]; the plaintext token
-- is returned once and is never stored.
create or replace function public.miniapp_partner_issue_grant(
  p_partner_app_id text,
  p_label text default '',
  p_scopes jsonb default '["catalog"]'::jsonb
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_token text;
  v_hash text;
  v_app text := left(trim(coalesce(p_partner_app_id, '')), 160);
  v_scopes jsonb := coalesce(p_scopes, '["catalog"]'::jsonb);
begin
  if v_uid is null then raise exception 'authentication required'; end if;
  if length(v_app) < 4 then raise exception 'partner_app_id is too short'; end if;
  if jsonb_typeof(v_scopes) <> 'array' then raise exception 'scopes must be a JSON array'; end if;
  if exists (
    select 1 from jsonb_array_elements(v_scopes) e
    where jsonb_typeof(e) <> 'string' or (e #>> '{}') !~ '^[a-z][a-z0-9_.-]{0,48}$'
  ) then raise exception 'scopes must be lowercase names (letters, digits, _ . -)'; end if;

  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  v_hash := encode(sha256(convert_to(v_token, 'UTF8')), 'hex');
  insert into public.miniapp_partner_grants(owner_id, partner_app_id, label, token_hash, scopes, active, revoked_at)
  values (v_uid, v_app, left(coalesce(p_label, ''), 200), v_hash, v_scopes, true, null)
  on conflict (owner_id, partner_app_id) do update
    set label = excluded.label,
        token_hash = excluded.token_hash,
        scopes = excluded.scopes,
        active = true,
        revoked_at = null,
        last_used_at = null;
  return v_token;
end $$;

revoke all on function public.miniapp_partner_issue_grant(text, text, jsonb) from public;
grant execute on function public.miniapp_partner_issue_grant(text, text, jsonb) to authenticated;

create or replace function public.miniapp_partner_revoke(p_partner_app_id text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'authentication required'; end if;
  update public.miniapp_partner_grants
     set active = false, revoked_at = now()
   where owner_id = v_uid and partner_app_id = trim(p_partner_app_id);
end $$;

revoke all on function public.miniapp_partner_revoke(text) from public;
grant execute on function public.miniapp_partner_revoke(text) to authenticated;

-- Validate a capability (and optional scope) inside the provider's own RPC.
-- Returns at most one row: owner_id, partner_app_id, scopes.  The caller RPC
-- must be SECURITY DEFINER and should use the returned owner_id as the data
-- owner.  Never expose tables or execute caller-supplied SQL.
create or replace function public.miniapp_partner_check(p_token text, p_scope text default '')
returns table(owner_id uuid, partner_app_id text, scopes jsonb)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope text := trim(coalesce(p_scope, ''));
begin
  if p_token is null or length(p_token) < 32 or length(p_token) > 256 then
    return;
  end if;
  return query
    update public.miniapp_partner_grants g
       set last_used_at = now()
     where g.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex')
       and g.active
       and (v_scope = '' or (g.scopes ? v_scope))
    returning g.owner_id, g.partner_app_id, g.scopes;
end $$;

revoke all on function public.miniapp_partner_check(text, text) from public;
grant execute on function public.miniapp_partner_check(text, text) to anon, authenticated;

insert into public.table_docs (entry_key, kind, title, body) values (
  'miniapp_partner', 'table', 'miniapp_partner_grants - scoped capability tokens for provider mini-app RPCs',
  $doc$Provider mini-app (owner's personal database) can share a narrow API with buyer mini-apps without giving database credentials.

miniapp_partner_grants: owner_id, partner_app_id (the buyer app id/label), label, token_hash (sha256), scopes (jsonb array such as ["catalog","quote"]), active, created_at, revoked_at, last_used_at. RLS: owner sees own rows only; anon has no table grants.

RPCs: miniapp_partner_issue_grant(p_partner_app_id, p_label default '', p_scopes default ["catalog"]) authenticated -> plaintext token (returned once, store only in the buyer's secure store / link code); miniapp_partner_revoke(p_partner_app_id) authenticated -> immediately disables the token; miniapp_partner_check(p_token, p_scope default '') anon/authenticated -> row(owner_id, partner_app_id, scopes) when active and scope allowed, else no rows. A provider RPC generated by the web AI must be SECURITY DEFINER, call miniapp_partner_check(p_token, 'catalog') (or another declared scope), and only then return already-sanitized catalog/preview data or create an order. Never build dynamic SQL from p_token or from caller arguments, never expose SELECT on ma_* tables, and never return original 3D source files or printer credentials. Revoke when the partner access ends.

Link code for the buyer is produced by the provider app/service: prefix nexus-partner: + base64url(JSON {v,u,ak,app,title,token,scopes}); the buyer parses it locally and calls the provider RPC by URL with p_token in the body. The token is write/read only within the declared RPC scopes; it is not a Supabase auth key.

Buyer-side miniapp JS: permissions.partners must list the imported connection id(s); HTML calls Nexus.partner(connectionId, method, params). The host adds p_token from the local vault, never from HTML; calls without the permission are denied. Provider RPC names must look like ma_*. For a product catalog use scope "catalog" and return only preview/sanitized fields; ordering uses a separate "order" RPC and never trusts client-side prices. To import a link code the buyer uses MiniAppPartnerVault.importCode; the HTML cannot import or read tokens.
$doc$
)
on conflict (entry_key) do update set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Verification: should return true.
select exists (select 1 from information_schema.tables
               where table_schema = 'public' and table_name = 'miniapp_partner_grants') as present;
