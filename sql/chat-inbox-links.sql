-- Nexus messenger: inbox links in the SHARED chat project.
--
-- This table is only a broker for write-only personal-inbox capabilities.
-- After a friendship is accepted, each side's app calls chat_inbox_publish
-- with the other side's chat user id and a token issued by its own personal
-- database (chat_inbox_issue_grant from sql/chat-personal-inbox.sql).  The
-- sender's app reads the link via chat_inbox_for_me and delivers messages
-- directly to the recipient's personal database with chat_inbox_send.
--
-- The public transport therefore carries only endpoints/capabilities while
-- the shared project is alive; after it is switched off, already exchanged
-- links stored on devices continue to work for existing friends.
-- Run in the shared chat database AFTER chat-friends-blocks.sql.

create table if not exists public.chat_inbox_links (
  owner_id       uuid not null references auth.users(id) on delete cascade,
  sender_id      uuid not null references auth.users(id) on delete cascade,
  inbox_url      text not null,
  inbox_anon_key text not null,
  inbox_token    text not null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  primary key (owner_id, sender_id)
);

alter table public.chat_inbox_links enable row level security;
revoke all on public.chat_inbox_links from anon, authenticated;
-- No direct table policies: only the security-definer RPCs below touch it.

create or replace function public.chat_inbox_publish(
  p_sender uuid,
  p_url text,
  p_anon text,
  p_token text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_url text := rtrim(trim(coalesce(p_url, '')), '/');
  v_anon text := trim(coalesce(p_anon, ''));
  v_token text := trim(coalesce(p_token, ''));
begin
  if v_uid is null then raise exception 'authentication required'; end if;
  if p_sender is null or p_sender = v_uid then raise exception 'bad sender'; end if;
  if not exists (
    select 1 from public.chat_friends f
    where f.status = 'accepted'
      and ((f.requester_id = v_uid and f.addressee_id = p_sender)
        or (f.requester_id = p_sender and f.addressee_id = v_uid))
  ) then raise exception 'friendship not accepted'; end if;
  if exists (
    select 1 from public.chat_blocks b
    where (b.blocker_id = v_uid and b.blocked_id = p_sender)
       or (b.blocker_id = p_sender and b.blocked_id = v_uid)
  ) then raise exception 'blocked'; end if;
  if v_url !~ '^https://[A-Za-z0-9.-]+(:[0-9]+)?$' or length(v_url) > 300 then
    raise exception 'inbox url must be https://<host>[:port]';
  end if;
  if length(v_anon) < 20 or length(v_anon) > 500 then raise exception 'invalid anon key'; end if;
  if length(v_token) < 16 or length(v_token) > 256 then raise exception 'invalid inbox token'; end if;

  insert into public.chat_inbox_links(owner_id, sender_id, inbox_url, inbox_anon_key, inbox_token)
  values (v_uid, p_sender, v_url, v_anon, v_token)
  on conflict (owner_id, sender_id) do update
    set inbox_url = excluded.inbox_url,
        inbox_anon_key = excluded.inbox_anon_key,
        inbox_token = excluded.inbox_token,
        updated_at = now();
end $$;

revoke all on function public.chat_inbox_publish(uuid, text, text, text) from public;
grant execute on function public.chat_inbox_publish(uuid, text, text, text) to authenticated;

-- Only currently accepted, non-blocked friends are returned.  The sender's
-- device caches these links in secure storage; the token is write-only.
create or replace function public.chat_inbox_for_me()
returns table(
  recipient_id   uuid,
  nickname       text,
  inbox_url      text,
  inbox_anon_key text,
  inbox_token    text,
  updated_at     timestamptz
)
language sql
stable
security definer
set search_path = public
as $$
  select l.owner_id, coalesce(p.nickname, '—'), l.inbox_url, l.inbox_anon_key,
         l.inbox_token, l.updated_at
  from public.chat_inbox_links l
  left join public.chat_profiles p on p.user_id = l.owner_id
  where l.sender_id = auth.uid()
    and exists (
      select 1 from public.chat_friends f
      where f.status = 'accepted'
        and ((f.requester_id = auth.uid() and f.addressee_id = l.owner_id)
          or (f.requester_id = l.owner_id and f.addressee_id = auth.uid()))
    )
    and not exists (
      select 1 from public.chat_blocks b
      where (b.blocker_id = auth.uid() and b.blocked_id = l.owner_id)
         or (b.blocker_id = l.owner_id and b.blocked_id = auth.uid())
    )
  order by l.updated_at desc;
$$;

revoke all on function public.chat_inbox_for_me() from public;
grant execute on function public.chat_inbox_for_me() to authenticated;

-- Recipient revokes a link (also call chat_inbox_revoke_grant in the personal
-- database so the token stops working even if the sender cached it).
create or replace function public.chat_inbox_revoke_link(p_sender uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'authentication required'; end if;
  delete from public.chat_inbox_links
   where owner_id = auth.uid() and sender_id = p_sender;
end $$;

revoke all on function public.chat_inbox_revoke_link(uuid) from public;
grant execute on function public.chat_inbox_revoke_link(uuid) to authenticated;

-- Removing a friend or blocking removes both directions of the link.
create or replace function public.chat_inbox_links_cleanup()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.chat_inbox_links
   where (owner_id = old.requester_id and sender_id = old.addressee_id)
      or (owner_id = old.addressee_id and sender_id = old.requester_id);
  return old;
end $$;

drop trigger if exists chat_friends_inbox_cleanup on public.chat_friends;
create trigger chat_friends_inbox_cleanup
  after delete on public.chat_friends
  for each row execute function public.chat_inbox_links_cleanup();

-- Verification: should return true.
select exists (select 1 from information_schema.tables
               where table_schema = 'public' and table_name = 'chat_inbox_links') as present;
