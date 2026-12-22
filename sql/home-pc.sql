-- Nexus Home PC: pair the phone with the Nexus PC app via the owner's personal
-- Supabase project. The phone (signed in as the owner, RLS) creates hosts and
-- chats and inserts tasks; the PC app claims a host with a one-time pair code,
-- gets a device token and polls pc_poll / posts pc_reply (SECURITY DEFINER RPCs,
-- device token is stored only as sha256). All history stays in pc_chats /
-- pc_messages, readable by the owner from any device.
-- Part of the personal database: safe to run on an existing project.

create table if not exists public.pc_hosts (
  id              uuid primary key default gen_random_uuid(),
  owner_id        uuid not null default auth.uid(),
  name            text not null default 'My computer',
  pair_code       text,
  pair_expires_at timestamptz,
  token_hash      text,
  paired_at       timestamptz,
  last_seen_at    timestamptz,
  created_at      timestamptz not null default now()
);

create table if not exists public.pc_chats (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null default auth.uid(),
  host_id    uuid not null references public.pc_hosts(id) on delete cascade,
  title      text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists pc_chats_host_idx on public.pc_chats(host_id);
create index if not exists pc_chats_owner_idx on public.pc_chats(owner_id, updated_at desc);

create table if not exists public.pc_messages (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null default auth.uid(),
  chat_id    uuid not null references public.pc_chats(id) on delete cascade,
  role       text not null default 'user' check (role in ('user', 'assistant', 'system')),
  content    text not null default '',
  status     text not null default 'pending' check (status in ('pending', 'running', 'done', 'error')),
  trace      jsonb not null default '[]'::jsonb,
  attachments jsonb not null default '[]'::jsonb,
  error      boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists pc_messages_chat_idx on public.pc_messages(chat_id, created_at);

alter table public.pc_hosts enable row level security;
alter table public.pc_chats enable row level security;
alter table public.pc_messages enable row level security;

drop policy if exists "pc_hosts_owner" on public.pc_hosts;
create policy "pc_hosts_owner" on public.pc_hosts
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

drop policy if exists "pc_chats_owner" on public.pc_chats;
create policy "pc_chats_owner" on public.pc_chats
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

drop policy if exists "pc_messages_owner" on public.pc_messages;
create policy "pc_messages_owner" on public.pc_messages
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

revoke all on public.pc_hosts from anon;
revoke all on public.pc_chats from anon;
revoke all on public.pc_messages from anon;
grant select, insert, update, delete on public.pc_hosts to authenticated;
grant select, insert, update, delete on public.pc_chats to authenticated;
grant select, insert, update, delete on public.pc_messages to authenticated;

-- Every new user message refreshes its chat: updated_at / last activity, and
-- the title is taken from the first user message when it is still empty.
create or replace function public.pc_messages_touch() returns trigger
language plpgsql as $$
begin
  update public.pc_chats c
     set updated_at = now(),
         title = case when c.title = '' and NEW.role = 'user'
                      then left(NEW.content, 60) else c.title end
   where c.id = NEW.chat_id;
  return NEW;
end $$;
drop trigger if exists pc_messages_touch on public.pc_messages;
create trigger pc_messages_touch after insert or update on public.pc_messages
  for each row execute function public.pc_messages_touch();

create or replace function public.pc_token_hash(p_token text) returns text
language sql immutable as $$
  select encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex')
$$;

-- Phone: create a host row and a one-time pair code (valid 15 minutes).
create or replace function public.pc_create_host(p_name text default '') returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_code text;
  v_id uuid;
  v_try int := 0;
  v_taken boolean;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  loop
    v_try := v_try + 1;
    v_code := lpad((floor(random() * 1000000))::int::text, 6, '0');
    select exists(
      select 1 from public.pc_hosts
       where token_hash is null and pair_expires_at > now() and pair_code = v_code
    ) into v_taken;
    exit when not v_taken or v_try >= 20;
  end loop;
  insert into public.pc_hosts(owner_id, name, pair_code, pair_expires_at)
  values (v_uid, coalesce(nullif(trim(coalesce(p_name, '')), ''), 'My computer'),
          v_code, now() + interval '15 minutes')
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'pair_code', v_code);
end $$;

-- PC app (anon key): exchange the pair code for a device token (shown once).
create or replace function public.pc_claim_host(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_host public.pc_hosts%rowtype;
  v_token text;
begin
  select * into v_host from public.pc_hosts
   where pair_code = trim(coalesce(p_code, ''))
     and token_hash is null
     and pair_expires_at > now()
   order by created_at desc
   limit 1
   for update;
  if not found then raise exception 'Pair code is invalid or expired'; end if;
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  update public.pc_hosts
     set token_hash = public.pc_token_hash(v_token),
         pair_code = null,
         pair_expires_at = null,
         paired_at = now(),
         last_seen_at = now()
   where id = v_host.id;
  return jsonb_build_object('host_id', v_host.id, 'token', v_token, 'name', v_host.name);
end $$;

-- PC app: take up to 5 pending user messages for its host and mark them running.
create or replace function public.pc_poll(p_token text)
returns table (message_id uuid, chat_id uuid, chat_title text, content text)
language plpgsql security definer set search_path = public as $$
declare
  v_host public.pc_hosts%rowtype;
begin
  select * into v_host from public.pc_hosts
   where token_hash = public.pc_token_hash(p_token) limit 1;
  if not found then raise exception 'Device token is invalid'; end if;
  update public.pc_hosts set last_seen_at = now() where id = v_host.id;

  -- If the PC app was closed while a task was running, give that task back to
  -- the queue after 10 minutes (the phone then simply waits until the PC polls).
  update public.pc_messages m
     set status = 'pending'
    from public.pc_chats c
   where c.id = m.chat_id
     and c.host_id = v_host.id
     and m.role = 'user'
     and m.status = 'running'
     and m.updated_at < now() - interval '10 minutes';

  return query
  with picked as (
    select m.id
      from public.pc_messages m
      join public.pc_chats c on c.id = m.chat_id
     where c.host_id = v_host.id
       and m.role = 'user'
       and m.status = 'pending'
     order by m.created_at
     limit 5
     for update of m skip locked
  )
  update public.pc_messages m
     set status = 'running', updated_at = now()
    from picked
   where m.id = picked.id
  returning m.id, m.chat_id,
            (select coalesce(nullif(c.title, ''), 'Chat') from public.pc_chats c where c.id = m.chat_id),
            m.content;
end $$;

-- PC app: store the assistant reply and close the user message.
create or replace function public.pc_reply(
  p_token text,
  p_message_id uuid,
  p_content text,
  p_trace jsonb default '[]'::jsonb,
  p_error boolean default false
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_host public.pc_hosts%rowtype;
  v_msg public.pc_messages%rowtype;
  v_chat public.pc_chats%rowtype;
  v_reply uuid;
begin
  select * into v_host from public.pc_hosts
   where token_hash = public.pc_token_hash(p_token) limit 1;
  if not found then raise exception 'Device token is invalid'; end if;
  select m.* into v_msg
    from public.pc_messages m
    join public.pc_chats c on c.id = m.chat_id
   where m.id = p_message_id and c.host_id = v_host.id
   limit 1;
  if not found then raise exception 'Message not found'; end if;
  select * into v_chat from public.pc_chats where id = v_msg.chat_id;

  insert into public.pc_messages(owner_id, chat_id, role, content, status, trace, error)
  values (v_chat.owner_id, v_chat.id, 'assistant', coalesce(p_content, ''), 'done',
          coalesce(p_trace, '[]'::jsonb), coalesce(p_error, false))
  returning id into v_reply;

  update public.pc_messages
     set status = case when coalesce(p_error, false) then 'error' else 'done' end,
         updated_at = now()
   where id = p_message_id;
  update public.pc_chats set updated_at = now() where id = v_chat.id;
  update public.pc_hosts set last_seen_at = now() where id = v_host.id;
  return jsonb_build_object('ok', true, 'reply_id', v_reply);
end $$;

-- RPC grants: phone (authenticated) creates hosts; the PC app uses the anon key
-- with the device token (the token is the secret).
revoke all on function public.pc_create_host(text) from public;
grant execute on function public.pc_create_host(text) to authenticated;
revoke all on function public.pc_claim_host(text) from public;
grant execute on function public.pc_claim_host(text) to anon, authenticated;
revoke all on function public.pc_poll(text) from public;
grant execute on function public.pc_poll(text) to anon, authenticated;
revoke all on function public.pc_reply(text, uuid, text, jsonb, boolean) from public;
grant execute on function public.pc_reply(text, uuid, text, jsonb, boolean) to anon, authenticated;

-- AI-facing description in table_docs.
insert into public.table_docs (entry_key, kind, title, body) values (
  'home_pc', 'table', 'pc_hosts, pc_chats, pc_messages - Nexus Home PC (phone <-> PC chats)',
  $doc$Nexus Home PC links the phone app with the Nexus PC app through this personal project.

pc_hosts: one row per paired PC: name, pair_code + pair_expires_at (one-time pairing code created by pc_create_host), token_hash (sha256 of the PC device token, created by pc_claim_host), paired_at, last_seen_at (updated by every pc_poll/pc_reply, so the phone sees whether the PC is online), owner_id.

pc_chats: one chat per conversation with a PC: host_id -> pc_hosts, title (empty = auto title from the first user message, set by trigger pc_messages_touch), created_at, updated_at.

pc_messages: the history. role = 'user' | 'assistant' | 'system'; content; status: 'pending' (the phone inserted a task, the PC has not taken it yet), 'running' (the PC took it via pc_poll), 'done', 'error'; trace jsonb = the PC tool-call trace [{name, args, result, ms}]; error boolean. The phone inserts user messages with status 'pending'; the PC app calls pc_poll(token) to take pending tasks and pc_reply(token, message_id, content, trace, error) to store the assistant reply. The phone reads pc_chats / pc_messages via RLS (owner_id = auth.uid()).

RPCs: pc_create_host(p_name) authenticated -> {id, pair_code}; pc_claim_host(p_code) anon -> {host_id, token, name}; pc_poll(p_token) anon -> rows(message_id, chat_id, chat_title, content); pc_reply(p_token, p_message_id, p_content, p_trace, p_error) anon -> {ok, reply_id}. Device tokens are stored only as sha256; never put the token into a chat message or a table_docs note. Chats/messages are the persistent history of the phone <-> PC tasks — read them back instead of re-sending a task.$doc$
)
on conflict (entry_key) do update set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Verification (should return 1 row: present = true)
select exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'pc_hosts') as present;
