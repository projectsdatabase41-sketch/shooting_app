-- ============================================================================
-- Nexus: SQL-вычисления в таблицах результатов (план Синего, 18.12.2026).
-- Цель: агрегаты по числовым результатам (сумма, среднее, максимум, минимум,
-- линии прогресса, фильтры по дате/серии/спортсмену) считать в SQL, а не
-- силами ИИ.
--
-- Что добавлено:
--   * generated-колонки distance_mm у finals_shots и shots (построчно);
--   * view-агрегаты: v_finals_session_aggregates (по финалу),
--     v_finals_athlete_aggregates (по спортсмену в финале),
--     v_training_exercise_aggregates / v_training_series_aggregates (тренировки);
--   * view-линии прогресса: v_finals_progress, v_training_progress
--     (накопительные сумма/среднее/номер по выстрелам, оконные функции);
--   * RPC: rpc_finals_aggregate, rpc_training_aggregate — белый список метрик
--     (sum | avg | max | min | count) + фильтры (сессия, спортсмен/упражнение,
--     даты); security invoker, stable;
--   * таблица metric_definitions (jsonb-описание метрики со ссылкой на
--     разрешённый RPC/VIEW — произвольный SQL из jsonb НЕ исполняется);
--   * индексы под фильтры/агрегаты; RLS-безопасность (security_invoker).
-- Применять в SQL Editor ЛИЧНОЙ базы владельца. Скрипт идемпотентный.
-- ============================================================================

-- 1. Построчные вычисления (generated stored) --------------------------------
alter table public.finals_shots
  add column if not exists distance_mm double precision
  generated always as (
    sqrt(coalesce(x_mm, 0) * coalesce(x_mm, 0) + coalesce(y_mm, 0) * coalesce(y_mm, 0))
  ) stored;

alter table public.shots
  add column if not exists distance_mm double precision
  generated always as (
    sqrt(coalesce(x_mm, 0)::double precision * coalesce(x_mm, 0)::double precision
       + coalesce(y_mm, 0)::double precision * coalesce(y_mm, 0)::double precision)
  ) stored;

-- 2. Агрегаты по финалам ----------------------------------------------------
create or replace view public.v_finals_session_aggregates
with (security_invoker = true) as
select
  owner_id,
  session_id,
  count(*) filter (where not coalesce(shoot_off, false))            as shots_count,
  count(*) filter (where coalesce(shoot_off, false))                as shootoff_count,
  sum(score) filter (where not coalesce(shoot_off, false))          as total_score,
  avg(score) filter (where not coalesce(shoot_off, false))          as avg_score,
  max(score) filter (where not coalesce(shoot_off, false))          as max_score,
  min(score) filter (where not coalesce(shoot_off, false))          as min_score,
  avg(distance_mm) filter (where not coalesce(shoot_off, false))    as avg_distance_mm,
  min(shot_index) filter (where not coalesce(shoot_off, false))     as first_shot_index,
  max(shot_index) filter (where not coalesce(shoot_off, false))     as last_shot_index
from public.finals_shots
group by owner_id, session_id;

create or replace view public.v_finals_athlete_aggregates
with (security_invoker = true) as
select
  owner_id,
  session_id,
  athlete_id,
  max(athlete_name)                                                as athlete_name,
  count(*) filter (where not coalesce(shoot_off, false))            as shots_count,
  sum(score) filter (where not coalesce(shoot_off, false))          as total_score,
  avg(score) filter (where not coalesce(shoot_off, false))          as avg_score,
  max(score) filter (where not coalesce(shoot_off, false))          as max_score,
  min(score) filter (where not coalesce(shoot_off, false))          as min_score,
  avg(distance_mm) filter (where not coalesce(shoot_off, false))    as avg_distance_mm,
  min(shot_index) filter (where not coalesce(shoot_off, false))     as first_shot_index,
  max(shot_index) filter (where not coalesce(shoot_off, false))     as last_shot_index
from public.finals_shots
group by owner_id, session_id, athlete_id;

-- 3. Линии прогресса финала: накопительные сумма/среднее по выстрелам --------
create or replace view public.v_finals_progress
with (security_invoker = true) as
select
  owner_id, session_id, athlete_id, athlete_name, shot_index, score, at_second,
  sum(score) over w                                                    as running_total,
  avg(score) over w                                                    as running_avg,
  max(score) over w                                                    as running_max,
  row_number() over w                                                  as ordinal
from public.finals_shots
where not coalesce(shoot_off, false)
window w as (partition by owner_id, session_id, athlete_id order by shot_index
             rows between unbounded preceding and current row);

-- 4. Агрегаты по тренировкам (shots, exercise_id = тренировка) ----------------
create or replace view public.v_training_exercise_aggregates
with (security_invoker = true) as
select
  exercise_id,
  count(*) filter (where coalesce(counts, true))                    as counted_shots,
  count(*)                                                          as all_shots,
  sum(final_score) filter (where coalesce(counts, true))            as total_score,
  avg(final_score) filter (where coalesce(counts, true))            as avg_score,
  max(final_score) filter (where coalesce(counts, true))            as max_score,
  min(final_score) filter (where coalesce(counts, true))            as min_score,
  avg(distance_mm) filter (where coalesce(counts, true))            as avg_distance_mm,
  min(shot_no) filter (where coalesce(counts, true))                as first_shot_no,
  max(shot_no) filter (where coalesce(counts, true))                as last_shot_no,
  min(created_at)                                                   as first_shot_at,
  max(created_at)                                                   as last_shot_at
from public.shots
group by exercise_id;

create or replace view public.v_training_series_aggregates
with (security_invoker = true) as
select
  exercise_id,
  series_no,
  count(*) filter (where coalesce(counts, true))                    as counted_shots,
  sum(final_score) filter (where coalesce(counts, true))            as total_score,
  avg(final_score) filter (where coalesce(counts, true))            as avg_score,
  max(final_score) filter (where coalesce(counts, true))            as max_score,
  min(final_score) filter (where coalesce(counts, true))            as min_score,
  avg(distance_mm) filter (where coalesce(counts, true))            as avg_distance_mm
from public.shots
group by exercise_id, series_no;

create or replace view public.v_training_progress
with (security_invoker = true) as
select
  exercise_id, shot_no, series_no, final_score as score, created_at,
  sum(final_score) over w                                           as running_total,
  avg(final_score) over w                                           as running_avg,
  row_number() over w                                               as ordinal
from public.shots
where coalesce(counts, true)
window w as (partition by exercise_id order by shot_no, created_at
             rows between unbounded preceding and current row);

-- 5. RPC-агрегаты с белым списком метрик и фильтрами --------------------------
create or replace function public.rpc_finals_aggregate(
  p_metric text,
  p_session_id text default null,
  p_athlete_id text default null,
  p_from date default null,
  p_to date default null
) returns numeric
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v numeric;
begin
  if p_metric is null or p_metric not in ('sum', 'avg', 'max', 'min', 'count') then
    raise exception 'Unsupported metric: %', coalesce(p_metric, '(null)');
  end if;
  execute format(
    'select %s(score) from public.finals_shots'
    ' where not coalesce(shoot_off, false)'
    ' and ($1 is null or session_id = $1)'
    ' and ($2 is null or athlete_id = $2)'
    ' and ($3 is null or created_at::date >= $3)'
    ' and ($4 is null or created_at::date <= $4)', p_metric)
  into v
  using p_session_id, p_athlete_id, p_from, p_to;
  return coalesce(v, 0);
end $$;

create or replace function public.rpc_training_aggregate(
  p_metric text,
  p_exercise_id uuid default null,
  p_from date default null,
  p_to date default null
) returns numeric
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v numeric;
begin
  if p_metric is null or p_metric not in ('sum', 'avg', 'max', 'min', 'count') then
    raise exception 'Unsupported metric: %', coalesce(p_metric, '(null)');
  end if;
  execute format(
    'select %s(final_score) from public.shots'
    ' where coalesce(counts, true)'
    ' and ($1 is null or exercise_id = $1)'
    ' and ($2 is null or created_at::date >= $2)'
    ' and ($3 is null or created_at::date <= $3)', p_metric)
  into v
  using p_exercise_id, p_from, p_to;
  return coalesce(v, 0);
end $$;

revoke all on function public.rpc_finals_aggregate(text, text, text, date, date) from public, anon;
revoke all on function public.rpc_training_aggregate(text, uuid, date, date) from public, anon;
grant execute on function public.rpc_finals_aggregate(text, text, text, date, date) to authenticated;
grant execute on function public.rpc_training_aggregate(text, uuid, date, date) to authenticated;

grant select on public.v_finals_session_aggregates, public.v_finals_athlete_aggregates,
  public.v_finals_progress, public.v_training_exercise_aggregates,
  public.v_training_series_aggregates, public.v_training_progress to authenticated;

-- 6. Определения метрик (jsonb — только метаданные, НЕ исполняемый SQL) ------
create table if not exists public.metric_definitions (
  id          bigserial primary key,
  owner_id    uuid not null default auth.uid(),
  metric_key  text not null,
  label       text,
  definition  jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (owner_id, metric_key)
);
alter table public.metric_definitions enable row level security;
drop policy if exists metric_definitions_owner on public.metric_definitions;
create policy metric_definitions_owner on public.metric_definitions
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, update, delete on public.metric_definitions to authenticated;
grant usage, select on sequence public.metric_definitions_id_seq to authenticated;

-- 7. Индексы под фильтры/агрегаты -------------------------------------------
create index if not exists finals_shots_owner_session_score_idx on public.finals_shots (owner_id, session_id, score);
create index if not exists finals_shots_owner_session_athlete_idx on public.finals_shots (owner_id, session_id, athlete_id);
create index if not exists finals_shots_owner_created_idx on public.finals_shots (owner_id, created_at);
create index if not exists shots_exercise_score_idx on public.shots (exercise_id, final_score);
create index if not exists shots_exercise_series_idx on public.shots (exercise_id, series_no);
create index if not exists shots_created_idx on public.shots (created_at);

-- 8. Инструкции для ИИ --------------------------------------------------------
insert into public.table_docs (entry_key, kind, title, body) values
(
  'result_metrics', 'table', 'SQL-вычисления по результатам: готовые VIEW и RPC (не считай агрегаты вручную)',
  $doc$SQL-вычисления по результатам (решения 18.12.2026, план Синего). ВМЕСТО ручного пересчёта сумм/средних/максимумов вызывай готовые объекты:
 • VIEW public.v_finals_session_aggregates — по финалу (session_id): shots_count, total_score, avg_score, max_score, min_score, avg_distance_mm, first/last_shot_index.
 • VIEW public.v_finals_athlete_aggregates — то же по спортсмену (session_id, athlete_id) + athlete_name.
 • VIEW public.v_finals_progress — линия прогресса по выстрелам: row_number, running_total (накопительная сумма), running_avg, running_max (оконные функции).
 • VIEW public.v_training_exercise_aggregates / v_training_series_aggregates — по тренировкам (exercise_id) и сериям (series_no): counted_shots, total_score, avg_score, max_score, min_score, avg_distance_mm.
 • VIEW public.v_training_progress — накопительные сумма/среднее по выстрелам тренировки.
 • RPC public.rpc_finals_aggregate(p_metric text, p_session_id text default null, p_athlete_id text default null, p_from date default null, p_to date default null) returns numeric — p_metric из белого списка: sum | avg | max | min | count (по score, только зачётные выстрелы); фильтры: финал, спортсмен, даты.
 • RPC public.rpc_training_aggregate(p_metric text, p_exercise_id uuid default null, p_from date default null, p_to date default null) returns numeric — то же по shots.final_score (только counts=true).
 • Таблица public.metric_definitions (owner_id, metric_key, label, definition jsonb) — описания метрик: definition = {"type":"rpc","rpc_name":"rpc_finals_aggregate","params":{"p_metric":"avg","p_session_id":"..."}} или {"type":"view","view":"v_finals_session_aggregates","filters":{"session_id":"..."}}. ВАЖНО: definition — только метаданные, НЕ исполняемый SQL; приложение/ИИ вызывает только разрешённые VIEW/RPC по имени и параметрам.
 • Построчные вычисления: в finals_shots и shots добавлена generated-колонка distance_mm (расстояние от центра мишени, мм, stored) — её можно использовать в SELECT и индексах.
 Примеры: select * from v_finals_session_aggregates where session_id = '...'; select rpc_finals_aggregate('avg', '...'); select * from v_training_progress where exercise_id = '...' order by shot_no; select sql-агрегат сам не придумывай — вызывай эти объекты.$doc$
)
on conflict (entry_key) do update
  set kind = excluded.kind, title = excluded.title, body = excluded.body, updated_at = now();

-- Проверка: объекты созданы
select 'views' as kind, count(*) as n from information_schema.views where table_schema = 'public' and table_name in
  ('v_finals_session_aggregates','v_finals_athlete_aggregates','v_finals_progress','v_training_exercise_aggregates','v_training_series_aggregates','v_training_progress')
union all
select 'rpc', count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname in ('rpc_finals_aggregate','rpc_training_aggregate')
union all
select 'metric_definitions', count(*) from information_schema.tables where table_schema = 'public' and table_name = 'metric_definitions';
