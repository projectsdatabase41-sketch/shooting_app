-- 18.12.2026: Кими (плагин Supabase) разобрал «бардак» из inbox_items, но записал
-- тренировки/питание в универсальную таблицу records (type_key fitness.workout /
-- nutrition.meal), которую приложение Nexus НЕ читает. Модуль «Здоровье» работает с
-- nutrition_meals / fitness_workouts / health_records (PersonalHealthSync).
-- Переносим записи в настоящие таблицы. id = records.id (идемпотентно).
-- Применено в личной базе 18.12.2026: meals 8, workouts 20 (2 старых + 18 из records).

insert into public.nutrition_meals (id, owner_id, occurred_at, description, grams, kcal, protein_g, fat_g, carbs_g, confidence, source, created_at, updated_at, deleted_at)
select r.id::text, r.owner_id,
       (r.data->>'occurred_at')::timestamptz,
       coalesce(nullif(r.data->>'description',''), 'Приём пищи'),
       coalesce((r.data->>'grams')::numeric, 0),
       0, 0, 0, 0, 0,
       coalesce(nullif(r.data->>'source',''), 'manual'),
       now(), now(), null
from public.records r
where r.type_key = 'nutrition.meal'
on conflict (id) do nothing;

insert into public.fitness_workouts (id, owner_id, occurred_at, title, sets, reps, weight_kg, rpe, note, activity, duration_min, created_at, updated_at, deleted_at)
select r.id::text, r.owner_id,
       (r.data->>'occurred_at')::timestamptz,
       coalesce(nullif(r.data->>'exercise',''), 'Тренировка'),
       coalesce((r.data->>'sets')::int, 0),
       coalesce((r.data->>'reps')::int, 0),
       coalesce((r.data->>'weight_kg')::numeric, 0),
       null,
       coalesce(r.data->>'note',''),
       case when r.data->>'exercise' ilike '%растяж%' or r.data->>'exercise' ilike '%наклон%'
                 or r.data->>'exercise' ilike '%вис%' or r.data->>'exercise' ilike '%мельниц%'
            then 'stretch' else 'strength' end,
       null, now(), now(), null
from public.records r
where r.type_key = 'fitness.workout'
on conflict (id) do nothing;

-- Проверка: meals 8, workouts 20, records 26.
select (select count(*) from public.nutrition_meals) as meals,
       (select count(*) from public.fitness_workouts) as workouts,
       (select count(*) from public.records) as records;
