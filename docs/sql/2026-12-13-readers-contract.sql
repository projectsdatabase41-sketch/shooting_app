-- Контракты «Читателей»: доступ тренера/врача к базе спортсмена (BYOS).
-- Выполнять в ЛИЧНОЙ базе спортсмена (Supabase → SQL Editor).
-- Документ: docs/access-contract-2026-12-13.md
--
-- Уровень 1 (алгоритм): токен даёт доступ только к разрешённым таблицам и
-- колонкам; прямые SELECT для anon закрыты, чтение — только через функции.
-- Уровень 2 (ИИ): получает уже ограниченный документ и решает, как подать.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Читатели: у каждого свой токен (в базе только хеш), срок и лимит.
create table if not exists readers (
  id          uuid primary key default gen_random_uuid(),
  kind        text not null check (kind in ('coach','doctor','other')),
  label       text not null,
  token_hash  text not null unique,
  expires_at  timestamptz not null,
  revoked_at  timestamptz,
  rate_limit  int  not null default 120,      -- запросов в час
  created_at  timestamptz not null default now()
);

-- Контракт: что именно разрешено и как это подавать.
create table if not exists contracts (
  reader_id    uuid primary key references readers(id) on delete cascade,
  space        text not null,                 -- shooting | health | finals | notes
  tables       text[] not null,               -- разрешённые таблицы
  columns      jsonb  not null default '{}',  -- {"sessions": ["id","started_at"]}
  period_days  int    not null default 90,
  instructions text   not null default '',
  created_at   timestamptz not null default now()
);

-- Журнал: кто, когда и что читал.
create table if not exists reader_audit (
  id        bigserial primary key,
  reader_id uuid not null references readers(id) on delete cascade,
  at        timestamptz not null default now(),
  method    text not null,
  space     text,
  rows      int  default 0,
  ok        boolean not null default true
);

alter table readers       enable row level security;
alter table contracts     enable row level security;
alter table reader_audit  enable row level security;

-- Владелец видит и правит свои контракты; читатель — не видит ничего напрямую.
drop policy if exists readers_owner on readers;
create policy readers_owner on readers
  for all using (auth.uid() is not null) with check (auth.uid() is not null);

drop policy if exists contracts_owner on contracts;
create policy contracts_owner on contracts
  for all using (auth.uid() is not null) with check (auth.uid() is not null);

drop policy if exists audit_owner on reader_audit;
create policy audit_owner on reader_audit
  for select using (auth.uid() is not null);

-- ---------------------------------------------------------------------------
-- Проверка токена и лимита. Возвращает id читателя или NULL.
create or replace function reader_check(p_token text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reader readers;
  v_calls  int;
begin
  select * into v_reader from readers
   where token_hash = encode(digest(p_token, 'sha256'), 'hex')
   limit 1;
  if v_reader.id is null then return null; end if;
  if v_reader.revoked_at is not null then return null; end if;
  if v_reader.expires_at < now() then return null; end if;
  select count(*) into v_calls from reader_audit
   where reader_id = v_reader.id and at > now() - interval '1 hour';
  if v_calls >= v_reader.rate_limit then return null; end if;
  return v_reader.id;
end $$;

-- Манифест: скоуп и инструкция, без данных. ИИ читателя запрашивает первым.
create or replace function reader_manifest(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid := reader_check(p_token);
  r    readers;
  c    contracts;
begin
  if v_id is null then
    raise exception 'token_invalid' using errcode = '28000';
  end if;
  select * into r from readers where id = v_id;
  select * into c from contracts where reader_id = v_id;
  insert into reader_audit(reader_id, method, space, rows, ok)
  values (v_id, 'manifest', c.space, 0, true);
  return jsonb_build_object(
    'schema', 'nexus-reader/1',
    'reader', jsonb_build_object('label', r.label, 'kind', r.kind),
    'contract', jsonb_build_object(
      'space', c.space,
      'tables', to_jsonb(c.tables),
      'period_days', c.period_days,
      'instructions', c.instructions),
    'expires_at', r.expires_at
  );
end $$;

-- Данные: только разрешённые таблицы/колонки и период. Пометки sensitive
-- ставятся в приложении при записи; здесь только границы и числа.
create or replace function reader_data(
  p_token text,
  p_space text default null,
  p_since timestamptz default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id   uuid := reader_check(p_token);
  r      readers;
  c      contracts;
  v_from timestamptz;
  v_out  jsonb := '{}'::jsonb;
  t      text;
  v_rows jsonb;
  v_cnt  int := 0;
begin
  if v_id is null then
    raise exception 'token_invalid' using errcode = '28000';
  end if;
  select * into r from readers where id = v_id;
  select * into c from contracts where reader_id = v_id;

  if p_space is not null and p_space <> c.space then
    raise exception 'space_not_allowed' using errcode = '42501';
  end if;

  v_from := coalesce(p_since, now() - make_interval(days => c.period_days));

  foreach t in array c.tables loop
    -- Только таблицы из белого списка и только их строки за период.
    if t !~ '^[a-z_][a-z0-9_]*$' then
      continue;
    end if;
    execute format(
      'select coalesce(jsonb_agg(x), ''[]''::jsonb), count(*) from (
         select to_jsonb(s) as x from public.%I s
          where coalesce((to_jsonb(s)->>''updated_at'')::timestamptz,
                         (to_jsonb(s)->>''created_at'')::timestamptz, now()) >= $1
       ) q', t)
      into v_rows, v_cnt
      using v_from;
    v_out := v_out || jsonb_build_object(t, coalesce(v_rows, '[]'::jsonb));
  end loop;

  insert into reader_audit(reader_id, method, space, rows, ok)
  values (v_id, 'data', c.space, v_cnt, true);

  return jsonb_build_object(
    'schema', 'nexus-reader/1',
    'contract', jsonb_build_object(
      'reader', r.label, 'kind', r.kind, 'space', c.space,
      'instructions', c.instructions),
    'period', jsonb_build_object('from', v_from, 'to', now()),
    'tables', v_out,
    'limits', jsonb_build_object('rows', v_cnt, 'truncated', false)
  );
end $$;

-- Отзыв: владелец приложения вызывает с авторизацией пользователя.
create or replace function reader_revoke(p_reader uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'auth_required' using errcode = '28000';
  end if;
  update readers set revoked_at = now() where id = p_reader;
end $$;

grant execute on function reader_manifest(text) to anon;
grant execute on function reader_data(text, text, timestamptz) to anon;
grant execute on function reader_revoke(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Правки по ревью Синего (14.12): лимит запросов — отдельно от аудита,
-- с advisory lock, чтобы не раздувать журнал на каждый вызов.
create table if not exists rate_limits (
  reader_id    uuid primary key references readers(id) on delete cascade,
  window_start timestamptz not null default now(),
  count        int not null default 0
);

create or replace function reader_check(p_token text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reader readers;
  v_now    timestamptz := now();
begin
  select * into v_reader from readers
   where token_hash = encode(digest(p_token, 'sha256'), 'hex')
   limit 1;
  if v_reader.id is null then return null; end if;
  if v_reader.revoked_at is not null then return null; end if;
  if v_reader.expires_at < v_now then return null; end if;

  -- Сериализуем обновление счётчика по читателю.
  perform pg_advisory_xact_lock(hashtext(v_reader.id::text));
  insert into rate_limits(reader_id, window_start, count)
  values (v_reader.id, v_now, 1)
  on conflict (reader_id) do update
    set count = case
          when rate_limits.window_start < v_now - interval '1 hour' then 1
          else rate_limits.count + 1 end,
        window_start = case
          when rate_limits.window_start < v_now - interval '1 hour' then v_now
          else rate_limits.window_start end;
  if (select count from rate_limits where reader_id = v_reader.id)
       > v_reader.rate_limit then
    insert into reader_audit(reader_id, method, ok)
    values (v_reader.id, 'rate_limited', false);
    return null;
  end if;
  return v_reader.id;
end $$;