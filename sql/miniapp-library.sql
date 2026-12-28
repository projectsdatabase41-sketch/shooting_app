-- Nexus miniapp library (shared/public project).
--
-- Run this in the SHARED project, not in a user's personal database.  The
-- library stores immutable published versions.  Authors submit through the
-- RPC below; only a trusted executor (service role / project owner / Edge
-- Function with a server key) may move a version to published.  Never grant
-- direct insert/update on these tables to anon or authenticated.
--
-- Rollout: apply this file once in the shared project.  Publish by running
-- the SQL in the "Review -> publish" note at the end.  The mobile app reads
-- the public view `miniapp_library_public`.
--
-- Version 1, 2026-12-28.

create table if not exists public.miniapp_library_listings (
  id             uuid primary key default gen_random_uuid(),
  owner_id       uuid not null default auth.uid(),
  title          text not null check (char_length(title) between 1 and 120),
  description    text not null default '' check (char_length(description) <= 4000),
  icon           text not null default '',
  category       text not null default 'other',
  publisher_name text not null default '',
  status         text not null default 'draft',
  latest_version integer not null default 0,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

create table if not exists public.miniapp_library_versions (
  id              uuid primary key default gen_random_uuid(),
  listing_id      uuid not null references public.miniapp_library_listings(id) on delete cascade,
  owner_id        uuid not null default auth.uid(),
  version         integer not null,
  code            text not null check (char_length(code) between 1 and 2000000),
  code_hash       text generated always as (md5(code)) stored,
  permissions     jsonb not null default '{}'::jsonb,
  manifest        jsonb not null default '{}'::jsonb,
  data_disclosure jsonb not null default '{}'::jsonb,
  preview_html    text not null default '',
  status          text not null default 'pending_review',
  review          jsonb not null default '{}'::jsonb,
  submitted_at    timestamptz not null default now(),
  reviewed_at     timestamptz,
  unique (listing_id, version)
);

create table if not exists public.miniapp_library_reviews (
  id            uuid primary key default gen_random_uuid(),
  version_id    uuid not null references public.miniapp_library_versions(id) on delete cascade,
  listing_id    uuid not null references public.miniapp_library_listings(id) on delete cascade,
  reviewer      text not null default 'ai',
  reviewer_kind text not null default 'ai',
  verdict       text not null default 'needs_review',
  findings      jsonb not null default '[]'::jsonb,
  created_at    timestamptz not null default now()
);

create index if not exists miniapp_library_versions_listing_idx
  on public.miniapp_library_versions(listing_id, version desc);
create index if not exists miniapp_library_versions_status_idx
  on public.miniapp_library_versions(status);

alter table public.miniapp_library_listings enable row level security;
alter table public.miniapp_library_versions enable row level security;
alter table public.miniapp_library_reviews enable row level security;

-- Public sees only published listings/versions.  An authenticated author sees
-- own submissions.  Writes are RPC-only below.
drop policy if exists "miniapp_library_listings_read" on public.miniapp_library_listings;
create policy "miniapp_library_listings_read" on public.miniapp_library_listings
  for select using (status = 'published' or owner_id = auth.uid());

drop policy if exists "miniapp_library_versions_read" on public.miniapp_library_versions;
create policy "miniapp_library_versions_read" on public.miniapp_library_versions
  for select using (
    owner_id = auth.uid()
    or exists (
      select 1 from public.miniapp_library_listings l
      where l.id = listing_id and l.status = 'published' and l.owner_id = auth.uid()
    )
    or (status = 'published' and exists (
      select 1 from public.miniapp_library_listings l
      where l.id = listing_id and l.status = 'published'
    ))
  );

drop policy if exists "miniapp_library_reviews_read" on public.miniapp_library_reviews;
create policy "miniapp_library_reviews_read" on public.miniapp_library_reviews
  for select using (
    exists (
      select 1 from public.miniapp_library_versions v
      where v.id = version_id and v.status = 'published'
    )
    or exists (
      select 1 from public.miniapp_library_listings l
      where l.id = listing_id and l.owner_id = auth.uid()
    )
  );

revoke all on public.miniapp_library_listings from anon, authenticated;
revoke all on public.miniapp_library_versions from anon, authenticated;
revoke all on public.miniapp_library_reviews from anon, authenticated;

grant select on public.miniapp_library_listings to anon, authenticated;
grant select on public.miniapp_library_versions to anon, authenticated;
grant select on public.miniapp_library_reviews to anon, authenticated;

-- Submit a new version for review.  The author cannot set status directly.
-- Only code/manifest/disclosure reach the database; private keys and service
-- role strings are rejected before the row is written.  The AI author must
-- still pass the plain-language data disclosure card.
create or replace function public.miniapp_library_submit(
  p_title text,
  p_description text,
  p_code text,
  p_manifest jsonb,
  p_permissions jsonb,
  p_data_disclosure jsonb,
  p_icon text default '',
  p_category text default 'other',
  p_publisher_name text default '',
  p_preview_html text default '',
  p_listing_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_listing_id uuid := p_listing_id;
  v_version integer;
  v_version_id uuid;
  v_keys text[] := array['sees', 'stores', 'sends', 'others_see', 'deletion'];
  v_key text;
  v_owned jsonb;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if p_title is null or char_length(trim(p_title)) = 0 then
    raise exception 'title required';
  end if;
  if p_code is null or char_length(p_code) < 20 or char_length(p_code) > 2000000 then
    raise exception 'code is empty or too large';
  end if;
  if p_code ~* '(service_role|-----BEGIN [A-Z ]*PRIVATE KEY-----|sk-[A-Za-z0-9_-]{20,}|ghp_[A-Za-z0-9]{20,})' then
    raise exception 'code contains secret-like material; remove keys and service-role references before publishing';
  end if;
  if p_manifest is null or jsonb_typeof(p_manifest) <> 'object' then
    raise exception 'manifest object required';
  end if;
  if p_data_disclosure is null or jsonb_typeof(p_data_disclosure) <> 'object' then
    raise exception 'data_disclosure object required';
  end if;
  foreach v_key in array v_keys loop
    if coalesce(trim(p_data_disclosure->>v_key), '') = '' then
      raise exception 'data_disclosure.% is required and must be plain-language text', v_key;
    end if;
  end loop;

  -- Owned object names must use the ma_ namespace.  The cleanup executor in a
  -- personal database accepts only these names.
  for v_owned in
    select value from jsonb_array_elements(
      case when jsonb_typeof(p_manifest->'owned_tables') = 'array'
           then p_manifest->'owned_tables' else '[]'::jsonb end)
  loop
    if jsonb_typeof(v_owned) <> 'string'
       or (v_owned #>> '{}') !~ '^ma_[a-z0-9_]+$'
       or char_length(v_owned #>> '{}') > 63 then
      raise exception 'manifest.owned_tables may contain only ma_[a-z0-9_]+ names';
    end if;
  end loop;
  for v_owned in
    select value from jsonb_array_elements(
      case when jsonb_typeof(p_manifest->'owned_functions') = 'array'
           then p_manifest->'owned_functions' else '[]'::jsonb end)
  loop
    if jsonb_typeof(v_owned) <> 'string'
       or (v_owned #>> '{}') !~ '^ma_[a-z0-9_]+$'
       or char_length(v_owned #>> '{}') > 63 then
      raise exception 'manifest.owned_functions may contain only ma_[a-z0-9_]+ names';
    end if;
  end loop;

  if v_listing_id is null then
    insert into public.miniapp_library_listings(owner_id, title, description, icon, category, publisher_name, status)
    values (v_uid, left(trim(p_title), 120), left(coalesce(p_description, ''), 4000),
            coalesce(p_icon, ''), left(coalesce(p_category, 'other'), 40),
            left(coalesce(p_publisher_name, ''), 120), 'pending_review')
    returning id into v_listing_id;
  else
    update public.miniapp_library_listings
       set title = left(trim(p_title), 120),
           description = left(coalesce(p_description, ''), 4000),
           icon = coalesce(p_icon, ''),
           category = left(coalesce(p_category, 'other'), 40),
           publisher_name = left(coalesce(p_publisher_name, ''), 120),
           status = 'pending_review',
           updated_at = now()
     where id = v_listing_id and owner_id = v_uid;
    if not found then
      raise exception 'listing not found or not owned by current user';
    end if;
  end if;

  select coalesce(max(version), 0) + 1 into v_version
    from public.miniapp_library_versions where listing_id = v_listing_id;

  insert into public.miniapp_library_versions(
    listing_id, owner_id, version, code, permissions, manifest, data_disclosure, preview_html, status
  ) values (
    v_listing_id, v_uid, v_version, p_code, coalesce(p_permissions, '{}'::jsonb),
    p_manifest, p_data_disclosure, coalesce(p_preview_html, ''), 'pending_review'
  ) returning id into v_version_id;

  update public.miniapp_library_listings
     set latest_version = greatest(latest_version, v_version), updated_at = now()
   where id = v_listing_id;

  return jsonb_build_object('listing_id', v_listing_id, 'version', v_version, 'version_id', v_version_id, 'status', 'pending_review');
end $$;

revoke all on function public.miniapp_library_submit(text, text, text, jsonb, jsonb, jsonb, text, text, text, text, uuid) from public;
grant execute on function public.miniapp_library_submit(text, text, text, jsonb, jsonb, jsonb, text, text, text, text, uuid) to authenticated;

-- Author withdraws a listing and all its published versions.  Revocation is
-- immediate; existing installs keep the code they already downloaded but can
-- no longer fetch a new version.
create or replace function public.miniapp_library_withdraw(p_listing_id uuid)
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
  update public.miniapp_library_versions
     set status = 'withdrawn', reviewed_at = now()
   where listing_id = p_listing_id and owner_id = v_uid and status in ('published', 'pending_review');
  update public.miniapp_library_listings
     set status = 'withdrawn', updated_at = now()
   where id = p_listing_id and owner_id = v_uid;
  if not found then
    raise exception 'listing not found or not owned by current user';
  end if;
end $$;

revoke all on function public.miniapp_library_withdraw(uuid) from public;
grant execute on function public.miniapp_library_withdraw(uuid) to authenticated;

-- One row per published version for clients and the catalog UI.  The view is
-- security_invoker so RLS on the underlying tables stays in force.
drop view if exists public.miniapp_library_public;
create view public.miniapp_library_public
with (security_invoker = true) as
select
  l.id as listing_id,
  l.title,
  l.description,
  l.icon,
  l.category,
  l.publisher_name,
  l.owner_id as publisher_id,
  l.latest_version,
  v.id as version_id,
  v.version,
  v.code,
  v.code_hash,
  v.permissions,
  v.manifest,
  v.data_disclosure,
  v.preview_html,
  v.submitted_at,
  v.reviewed_at as published_at
from public.miniapp_library_listings l
join public.miniapp_library_versions v on v.listing_id = l.id
where l.status = 'published' and v.status = 'published';

grant select on public.miniapp_library_public to anon, authenticated;

-- Review -> publish (trusted executor only; do not expose as anon RPC):
--
-- update public.miniapp_library_versions
--    set status = 'published', reviewed_at = now(),
--        review = jsonb_build_object('verdict', 'approved', 'notes', '...')
--  where id = '<version_id>';
-- update public.miniapp_library_listings
--    set status = 'published', updated_at = now()
--  where id = '<listing_id>';
--
-- To reject: set versions.status = 'rejected', store review, leave listing in
-- pending_review.  To take down: status = 'withdrawn'.  The mobile app should
-- never call review/publish RPCs with an anon key.
