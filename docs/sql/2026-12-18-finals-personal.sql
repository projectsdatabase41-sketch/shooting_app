-- ============================================================================
-- Nexus: финалы в ЛИЧНОЙ базе каждого участника (решения владельца 18.12.2026).
-- Результат финала остаётся у участника навсегда: заголовок протокола
-- (finals_my_results) + КАЖДЫЙ ВЫСТРЕЛ отдельной строкой (finals_shots) —
-- чтобы потом смотреть каждый выстрел на мишени, считать статистику/графики.
-- Помощники/судьи, которые не стреляли, строк результата не получают (их нет
-- в standings с user=true). Данные подключения (токены/ссылки) сюда не пишутся.
-- Применять в SQL Editor ЛИЧНОЙ базы владельца. Скрипт идемпотентный.
-- ============================================================================

create extension if not exists pgcrypto;

create table if not exists public.finals_my_results (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null default auth.uid(),
  session_id  text not null,
  host_id     uuid,
  host_url    text not null default '',
  format_id   text not null default '',
  finished_at timestamptz not null default now(),
  my_place    int,
  my_total    numeric,
  record      jsonb not null default '{}'::jsonb,
  published   boolean not null default false,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (owner_id, session_id)
);
alter table public.finals_my_results enable row level security;
drop policy if exists finals_my_results_owner on public.finals_my_results;
create policy finals_my_results_owner on public.finals_my_results
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());
revoke all on public.finals_my_results from anon;
grant select, insert, update, delete on public.finals_my_results to authenticated;

create table if not exists public.finals_shots (
  id           bigserial primary key,
  owner_id     uuid not null default auth.uid(),
  session_id   text not null,
  athlete_id   text not null,
  athlete_name text not null default '',
  shot_index   int not null,
  shoot_off    boolean not null default false,
  x_mm         double precision,
  y_mm         double precision,
  score        double precision,
  at_second    int,
  created_at   timestamptz not null default now(),
  unique (owner_id, session_id, athlete_id, shot_index, shoot_off)
);
create index if not exists finals_shots_session_idx on public.finals_shots (owner_id, session_id, athlete_id, shot_index);
alter table public.finals_shots enable row level security;
drop policy if exists finals_shots_owner on public.finals_shots;
create policy finals_shots_owner on public.finals_shots
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());
revoke all on public.finals_shots from anon;
grant select, insert, update, delete on public.finals_shots to authenticated;

-- Сохранить протокол финала и все выстрелы одной операцией (идемпотентно:
-- повторный вызов обновляет ту же запись finals_my_results и пересобирает
-- выстрелы этого финала). Возвращает id записи результата.
create or replace function public.finals_save_result(
  p_session_id text,
  p_record jsonb,
  p_shots jsonb default '[]'::jsonb,
  p_host_id uuid default null,
  p_host_url text default ''
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_place int;
  v_total numeric;
  v_shot jsonb;
  v_name text;
begin
  if auth.uid() is null then
    raise exception 'not authenticated';
  end if;
  if p_session_id is null or trim(p_session_id) = '' then
    raise exception 'session_id is required';
  end if;

  select (st->>'place')::int, (st->>'total')::numeric
    into v_place, v_total
    from jsonb_array_elements(coalesce(p_record->'standings', '[]'::jsonb)) st
   where lower(coalesce(st->>'user', 'false')) = 'true'
   limit 1;

  insert into public.finals_my_results
    (owner_id, session_id, host_id, host_url, format_id, finished_at,
     my_place, my_total, record, updated_at)
  values
    (auth.uid(), p_session_id, p_host_id, coalesce(p_host_url, ''),
     coalesce(p_record->>'format', ''),
     coalesce((p_record->>'finishedAt')::timestamptz, now()),
     v_place, v_total, coalesce(p_record, '{}'::jsonb), now())
  on conflict (owner_id, session_id) do update
    set host_id = coalesce(excluded.host_id, public.finals_my_results.host_id),
        host_url = case when excluded.host_url = '' then public.finals_my_results.host_url else excluded.host_url end,
        format_id = excluded.format_id,
        finished_at = excluded.finished_at,
        my_place = excluded.my_place,
        my_total = excluded.my_total,
        record = excluded.record,
        updated_at = now()
  returning id into v_id;

  delete from public.finals_shots
   where owner_id = auth.uid() and session_id = p_session_id;

  for v_shot in select value from jsonb_array_elements(coalesce(p_shots, '[]'::jsonb)) loop
    continue when jsonb_typeof(v_shot) is distinct from 'object';
    v_name := '';
    select coalesce(st->>'name', '') into v_name
      from jsonb_array_elements(coalesce(p_record->'standings', '[]'::jsonb)) st
     where st->>'id' = v_shot->>'who'
     limit 1;
    insert into public.finals_shots
      (owner_id, session_id, athlete_id, athlete_name, shot_index, shoot_off,
       x_mm, y_mm, score, at_second)
    values
      (auth.uid(), p_session_id, coalesce(v_shot->>'who', ''), coalesce(v_name, ''),
       coalesce((v_shot->>'i')::int, 0),
       coalesce((v_shot->>'so')::boolean, false),
       (v_shot->>'x')::double precision,
       (v_shot->>'y')::double precision,
       (v_shot->>'s')::double precision,
       (v_shot->>'t')::int);
  end loop;

  return v_id;
end $$;

revoke all on function public.finals_save_result(text, jsonb, jsonb, uuid, text) from public, anon;
grant execute on function public.finals_save_result(text, jsonb, jsonb, uuid, text) to authenticated;

-- Инструкция для ИИ: результаты финалов лежат здесь; каждый выстрел — строка.
insert into public.table_docs (entry_key, kind, title, body) values
(
  'finals_my_results', 'table', 'finals_my_results — протоколы финалов участника (результат остаётся навсегда)',
  $doc$finals_my_results — итоги финалов, в которых владелец этой базы участвовал и стрелял (участник/инициатор). Одна строка = один финал у этого владельца: session_id (id финала), format_id, finished_at, my_place, my_total, record (полный протокол jsonb: standings, shots, log), host_id/host_url (база инициатора, если известна), published (опубликован ли в публичной базе). Повторное сохранение того же финала обновляет строку (unique owner_id, session_id). Помощники и судьи, которые не стреляли, строк результата не получают. Каждый выстрел — в таблице finals_shots (session_id, athlete_id, athlete_name, shot_index, shoot_off, x_mm, y_mm, score, at_second). Данные подключения (токены, приглашения, ссылки на канал) здесь не хранятся — они стираются после финала.$doc$
),
(
  'finals_shots', 'table', 'finals_shots — каждый выстрел финала отдельной строкой (мишень, статистика, графики)',
  $doc$finals_shots: owner_id, session_id, athlete_id, athlete_name, shot_index (номер зачётного выстрела с 0 или номер перестрелочного при shoot_off=true), shoot_off boolean, x_mm/y_mm (координаты от центра мишени, мм), score (очки с десятыми), at_second (секунда от начала зачётной части). Для просмотра каждого выстрела на мишени, статистики и графиков по финалу.$doc$
)
on conflict (entry_key) do update
  set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Проверка: таблицы и функция созданы
select name, exists (
  select 1 from information_schema.tables where table_schema = 'public' and table_name = name
) as present
from unnest(array['finals_my_results', 'finals_shots']) as name
order by name;
