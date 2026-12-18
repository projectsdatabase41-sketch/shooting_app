-- ============================================================================
-- Nexus: ПУБЛИЧНЫЕ финалы в общей базе мессенджера (решения владельца 18.12.2026).
-- Опубликованный финал копируется сюда из личной базы инициатора (владельца,
-- который его провёл): протокол + КАЖДЫЙ ВЫСТРЕЛ отдельной строкой + имена
-- помощников и судей (только имя и фамилия, без контактов и id).
-- Защита от двойной публикации одного и того же финала:
--   * session_id — первичный ключ finals_publications (тот же id финала, что
--     в личной базе инициатора); вставка идёт ON CONFLICT (session_id) DO
--     NOTHING, повторный вызов только обновляет ту же строку;
--   * публиковать (и обновлять) может только инициатор — host_id = auth.uid();
--     попытка другого пользователя опубликовать тот же session_id отклоняется;
--   * выстрелы/официальные лица пересобираются для того же session_id —
--     дублей нет.
-- Применять в SQL Editor ОБЩЕЙ (публичной) базы мессенджера. Идемпотентно.
-- ============================================================================

create table if not exists public.finals_publications (
  session_id   text primary key,
  host_id      uuid not null,
  host_name    text not null default '',
  format_id    text not null default '',
  finished_at  timestamptz,
  published_at timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  record       jsonb not null default '{}'::jsonb
);

create table if not exists public.finals_public_shots (
  id           bigserial primary key,
  session_id   text not null references public.finals_publications(session_id) on delete cascade,
  athlete_id   text not null,
  athlete_name text not null default '',
  shot_index   int not null,
  shoot_off    boolean not null default false,
  x_mm         double precision,
  y_mm         double precision,
  score        double precision,
  at_second    int,
  created_at   timestamptz not null default now(),
  unique (session_id, athlete_id, shot_index, shoot_off)
);
create index if not exists finals_public_shots_session_idx on public.finals_public_shots (session_id, athlete_id, shot_index);

create table if not exists public.finals_public_officials (
  id         bigserial primary key,
  session_id text not null references public.finals_publications(session_id) on delete cascade,
  role       text not null check (role in ('judge', 'helper')),
  name       text not null,
  created_at timestamptz not null default now(),
  unique (session_id, role, name)
);

alter table public.finals_publications enable row level security;
alter table public.finals_public_shots enable row level security;
alter table public.finals_public_officials enable row level security;

drop policy if exists finals_publications_read on public.finals_publications;
create policy finals_publications_read on public.finals_publications for select using (true);
drop policy if exists finals_public_shots_read on public.finals_public_shots;
create policy finals_public_shots_read on public.finals_public_shots for select using (true);
drop policy if exists finals_public_officials_read on public.finals_public_officials;
create policy finals_public_officials_read on public.finals_public_officials for select using (true);

-- Прямая запись закрыта: только через RPC (security definer) ниже.
revoke insert, update, delete on public.finals_publications from anon, authenticated;
revoke insert, update, delete on public.finals_public_shots from anon, authenticated;
revoke insert, update, delete on public.finals_public_officials from anon, authenticated;
grant select on public.finals_publications to anon, authenticated;
grant select on public.finals_public_shots to anon, authenticated;
grant select on public.finals_public_officials to anon, authenticated;

-- Идемпотентная публикация. Возвращает {ok, session_id, created}.
create or replace function public.finals_publish_result(
  p_session_id text,
  p_record jsonb,
  p_shots jsonb default '[]'::jsonb,
  p_officials jsonb default '[]'::jsonb,
  p_host_name text default ''
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_host uuid := auth.uid();
  v_owner uuid;
  v_created boolean := false;
  v_rows int := 0;
  v_sid text := trim(coalesce(p_session_id, ''));
  v_shot jsonb;
  v_off jsonb;
  v_name text;
  v_role text;
  v_me_name text;
begin
  if v_host is null then
    raise exception 'not authenticated';
  end if;
  if v_sid = '' then
    raise exception 'session_id is required';
  end if;

  insert into public.finals_publications
    (session_id, host_id, host_name, format_id, finished_at, record)
  values
    (v_sid, v_host, left(trim(coalesce(p_host_name, '')), 120),
     coalesce(p_record->>'format', ''),
     coalesce((p_record->>'finishedAt')::timestamptz, now()),
     coalesce(p_record, '{}'::jsonb))
  on conflict (session_id) do nothing;
  get diagnostics v_rows = row_count;
  v_created := v_rows > 0;

  select host_id into v_owner from public.finals_publications where session_id = v_sid;
  if v_owner is distinct from v_host then
    raise exception 'already published by another host' using errcode = '42501';
  end if;

  if not v_created then
    update public.finals_publications
       set host_name = case when trim(coalesce(p_host_name, '')) = '' then host_name else left(trim(p_host_name), 120) end,
           format_id = coalesce(p_record->>'format', format_id),
           finished_at = coalesce((p_record->>'finishedAt')::timestamptz, finished_at),
           record = coalesce(p_record, record),
           updated_at = now()
     where session_id = v_sid;
  end if;

  delete from public.finals_public_shots where session_id = v_sid;
  for v_shot in select value from jsonb_array_elements(coalesce(p_shots, '[]'::jsonb)) loop
    continue when jsonb_typeof(v_shot) is distinct from 'object';
    v_name := '';
    select coalesce(st->>'name', '') into v_name
      from jsonb_array_elements(coalesce(p_record->'standings', '[]'::jsonb)) st
     where st->>'id' = v_shot->>'who'
     limit 1;
    insert into public.finals_public_shots
      (session_id, athlete_id, athlete_name, shot_index, shoot_off, x_mm, y_mm, score, at_second)
    values
      (v_sid, coalesce(v_shot->>'who', ''), coalesce(v_name, ''),
       coalesce((v_shot->>'i')::int, 0),
       coalesce((v_shot->>'so')::boolean, false),
       (v_shot->>'x')::double precision,
       (v_shot->>'y')::double precision,
       (v_shot->>'s')::double precision,
       (v_shot->>'t')::int);
  end loop;

  -- Помощники и судьи: только имя и фамилия (буквы, пробел, дефис, точка), без
  -- контактов и id. Роли: judge | helper.
  delete from public.finals_public_officials where session_id = v_sid;
  for v_off in select value from jsonb_array_elements(coalesce(p_officials, '[]'::jsonb)) loop
    continue when jsonb_typeof(v_off) is distinct from 'object';
    v_role := coalesce(v_off->>'role', '');
    if v_role not in ('judge', 'helper') then continue; end if;
    v_name := regexp_replace(coalesce(v_off->>'name', ''), '[^[:alpha:] .-]', '', 'g');
    v_name := left(trim(v_name), 120);
    if v_name = '' then continue; end if;
    insert into public.finals_public_officials (session_id, role, name)
    values (v_sid, v_role, v_name)
    on conflict (session_id, role, name) do nothing;
  end loop;

  return jsonb_build_object('ok', true, 'session_id', v_sid, 'created', v_created);
end $$;

revoke all on function public.finals_publish_result(text, jsonb, jsonb, jsonb, text) from public, anon;
grant execute on function public.finals_publish_result(text, jsonb, jsonb, jsonb, text) to authenticated;

-- Проверка: объекты созданы
select name, exists (
  select 1 from information_schema.tables where table_schema = 'public' and table_name = name
) as present
from unnest(array['finals_publications', 'finals_public_shots', 'finals_public_officials']) as name
order by name;
