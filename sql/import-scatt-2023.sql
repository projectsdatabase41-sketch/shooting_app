-- Импорт тренировок из отчётов SCATT Expert 24.12.2.
--
-- Координаты НЕ восстановлены из результата и направления — они взяты
-- из самого PDF: пробоины нарисованы там векторными окружностями на
-- холсте мишени, и центры этих окружностей читаются напрямую. Масштаб
-- выверен по известной геометрии колец; восстановленный калибр совпал
-- с заявленным в отчёте (4.5 и 5.6 мм), размеры групп — с цифрами
-- самого SCATT с точностью до 0.03 мм.
--
-- Результат каждого выстрела взят из таблицы отчёта КАК ЕСТЬ и по
-- координатам не пересчитывается: на границе десятой доли пересчёт
-- дал бы 10.5 там, где прибор написал 10.4.
--
-- Скрипт идемпотентный: идентификатор выстрела считается как
-- md5(идентификатор_упражнения || ':' || номер_выстрела), повторный
-- запуск ничего не задваивает. Выполнять в SQL editor Supabase.
--
-- Файл приведён в соответствие с тем, что 2026-09-08 реально записано
-- в базу: те же идентификаторы, package_status = 'completed',
-- источник 'pdf' (значения coordinate_source/source ограничены CHECK,
-- слова 'scatt' там нет — имя прибора живёт в extra), а shot_time_ms —
-- СМЕЩЕНИЕ от начала упражнения в миллисекундах, а не epoch: колонка
-- имеет тип integer, epoch в неё не влезает.


-- ============================================================
-- Тренировка 1: Пневматическая винтовка 10 м, 2023-06-26, выстрелов 20, сумма 201.9
-- ============================================================
do $$
declare
  v_face uuid;
  v_tpl  uuid;
  v_pkg  uuid := '266259a0-723a-dde0-5564-980a47a91d3e'::uuid;
begin
  select id into v_face from target_faces where code = 'rifle_10m';
  if v_face is null then
    raise exception 'В target_faces нет строки с кодом %', 'rifle_10m';
  end if;

  -- Шаблон упражнения переиспользуется между файлами: ищем по названию
  -- и мишени, заводим только если такого ещё нет.
  select id into v_tpl from exercise_templates
   where name = 'Пневматическая винтовка 10 м' and target_face_id = v_face
   limit 1;
  if v_tpl is null then
    insert into exercise_templates
      (code, name, weapon_type, ammo_type, distance_m, shots_count,
       series_count, shots_per_series, target_face_id, is_custom, is_active)
    values
      ('scatt_rifle_10m', 'Пневматическая винтовка 10 м', 'rifle', 'air', 10, 60, 6, 10, v_face, true, true)
    returning id into v_tpl;
  end if;

  insert into training_packages
    (id, started_at, ended_at, time_is_approximate, package_status,
     editor_mode, is_locked_by_athlete, local_version, extra)
  values
    (v_pkg, '2023-06-26T12:37:00'::timestamptz, '2023-06-26T12:49:23'::timestamptz, true, 'completed',
     'athlete', true, 1, '{"scatt": {"прибор": "SCATT Expert 24.12.2", "стрелок": "Сергей", "средняя_скорость_мм_с": 21.0, "стабильность_темпа_%": 68, "общее_время": "0:12:23", "калибр_мм": 4.5}}'::jsonb)
  on conflict (id) do nothing;

  insert into exercises
    (id, package_id, exercise_name, discipline, distance_meters, target_face_id,
     decimal_scoring, expected_shots, started_at, time_is_approximate, extra)
  values
    (v_pkg, v_pkg, 'Пневматическая винтовка 10 м', 'rifle_10m', 10, v_face,
     true, 20, '2023-06-26T12:37:00'::timestamptz, true,
     jsonb_build_object('template_id', v_tpl))
  on conflict (id) do nothing;

  insert into shots
    (id, exercise_id, shot_no, series_no, x_mm, y_mm, coordinate_source,
     final_score, source, is_manually_corrected, confirmed, shot_time_ms, counts, extra)
  values
    (md5(v_pkg::text || ':' || 1)::uuid, v_pkg, 1, 1, -0.72, -0.23, 'pdf', 10.6, 'pdf', false, true, 18400, true, '{"scatt": {"aim_time_s": 18.4, "hold_10_5_pct": 35, "hold_10_5_relative_pct": 45, "speed_1s_mm_s": 23.2, "speed_0_25s_mm_s": 26.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 2)::uuid, v_pkg, 2, 1, -3.53, -2.17, 'pdf', 9.3, 'pdf', false, true, 34100, true, '{"scatt": {"aim_time_s": 15.7, "hold_10_5_pct": 25, "hold_10_5_relative_pct": 26, "speed_1s_mm_s": 26.0, "speed_0_25s_mm_s": 22.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 3)::uuid, v_pkg, 3, 1, -4.59, 0.72, 'pdf', 9.1, 'pdf', false, true, 46800, true, '{"scatt": {"aim_time_s": 12.7, "hold_10_5_pct": 0, "hold_10_5_relative_pct": 53, "speed_1s_mm_s": 20.7, "speed_0_25s_mm_s": 18.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 4)::uuid, v_pkg, 4, 1, -0.1, -0.69, 'pdf', 10.7, 'pdf', false, true, 61800, true, '{"scatt": {"aim_time_s": 15.0, "hold_10_5_pct": 16, "hold_10_5_relative_pct": 61, "speed_1s_mm_s": 19.8, "speed_0_25s_mm_s": 25.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 5)::uuid, v_pkg, 5, 1, -0.24, -0.28, 'pdf', 10.8, 'pdf', false, true, 74500, true, '{"scatt": {"aim_time_s": 12.7, "hold_10_5_pct": 14, "hold_10_5_relative_pct": 50, "speed_1s_mm_s": 21.1, "speed_0_25s_mm_s": 15.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 6)::uuid, v_pkg, 6, 1, -2.23, -1.04, 'pdf', 10.0, 'pdf', false, true, 87600, true, '{"scatt": {"aim_time_s": 13.1, "hold_10_5_pct": 26, "hold_10_5_relative_pct": 51, "speed_1s_mm_s": 19.5, "speed_0_25s_mm_s": 21.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 7)::uuid, v_pkg, 7, 1, -3.02, -3.1, 'pdf', 9.2, 'pdf', false, true, 102800, true, '{"scatt": {"aim_time_s": 15.2, "hold_10_5_pct": 0, "hold_10_5_relative_pct": 33, "speed_1s_mm_s": 17.9, "speed_0_25s_mm_s": 13.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 8)::uuid, v_pkg, 8, 1, -0.57, -2.37, 'pdf', 10.0, 'pdf', false, true, 118200, true, '{"scatt": {"aim_time_s": 15.4, "hold_10_5_pct": 46, "hold_10_5_relative_pct": 58, "speed_1s_mm_s": 20.3, "speed_0_25s_mm_s": 30.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 9)::uuid, v_pkg, 9, 1, 0.17, 0.87, 'pdf', 10.6, 'pdf', false, true, 132300, true, '{"scatt": {"aim_time_s": 14.1, "hold_10_5_pct": 60, "hold_10_5_relative_pct": 68, "speed_1s_mm_s": 17.0, "speed_0_25s_mm_s": 10.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 10)::uuid, v_pkg, 10, 1, -1.46, -0.5, 'pdf', 10.3, 'pdf', false, true, 146400, true, '{"scatt": {"aim_time_s": 14.1, "hold_10_5_pct": 62, "hold_10_5_relative_pct": 61, "speed_1s_mm_s": 18.6, "speed_0_25s_mm_s": 11.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 11)::uuid, v_pkg, 11, 2, 0.17, -0.43, 'pdf', 10.8, 'pdf', false, true, 159800, true, '{"scatt": {"aim_time_s": 13.4, "hold_10_5_pct": 20, "hold_10_5_relative_pct": 47, "speed_1s_mm_s": 21.4, "speed_0_25s_mm_s": 22.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 12)::uuid, v_pkg, 12, 2, 0.66, 0.57, 'pdf', 10.6, 'pdf', false, true, 174000, true, '{"scatt": {"aim_time_s": 14.2, "hold_10_5_pct": 11, "hold_10_5_relative_pct": 16, "speed_1s_mm_s": 20.8, "speed_0_25s_mm_s": 22.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 13)::uuid, v_pkg, 13, 2, 0.64, 1.06, 'pdf', 10.4, 'pdf', false, true, 189400, true, '{"scatt": {"aim_time_s": 15.4, "hold_10_5_pct": 36, "hold_10_5_relative_pct": 47, "speed_1s_mm_s": 23.1, "speed_0_25s_mm_s": 23.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 14)::uuid, v_pkg, 14, 2, -1.42, 2.33, 'pdf', 9.8, 'pdf', false, true, 205600, true, '{"scatt": {"aim_time_s": 16.2, "hold_10_5_pct": 28, "hold_10_5_relative_pct": 37, "speed_1s_mm_s": 22.3, "speed_0_25s_mm_s": 14.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 15)::uuid, v_pkg, 15, 2, -2.34, -2.34, 'pdf', 9.6, 'pdf', false, true, 219400, true, '{"scatt": {"aim_time_s": 13.8, "hold_10_5_pct": 13, "hold_10_5_relative_pct": 30, "speed_1s_mm_s": 24.6, "speed_0_25s_mm_s": 20.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 16)::uuid, v_pkg, 16, 2, -2.76, 0.05, 'pdf', 9.8, 'pdf', false, true, 235200, true, '{"scatt": {"aim_time_s": 15.8, "hold_10_5_pct": 40, "hold_10_5_relative_pct": 55, "speed_1s_mm_s": 16.2, "speed_0_25s_mm_s": 14.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 17)::uuid, v_pkg, 17, 2, 1.07, 2.36, 'pdf', 9.9, 'pdf', false, true, 252600, true, '{"scatt": {"aim_time_s": 17.4, "hold_10_5_pct": 42, "hold_10_5_relative_pct": 69, "speed_1s_mm_s": 19.4, "speed_0_25s_mm_s": 12.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 18)::uuid, v_pkg, 18, 2, 0.76, 0.17, 'pdf', 10.6, 'pdf', false, true, 265800, true, '{"scatt": {"aim_time_s": 13.2, "hold_10_5_pct": 56, "hold_10_5_relative_pct": 56, "speed_1s_mm_s": 19.1, "speed_0_25s_mm_s": 20.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 19)::uuid, v_pkg, 19, 2, -1.16, 2.28, 'pdf', 9.9, 'pdf', false, true, 277000, true, '{"scatt": {"aim_time_s": 11.2, "hold_10_5_pct": 28, "hold_10_5_relative_pct": 28, "speed_1s_mm_s": 25.9, "speed_0_25s_mm_s": 20.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 20)::uuid, v_pkg, 20, 2, 2.27, 1.08, 'pdf', 9.9, 'pdf', false, true, 293300, true, '{"scatt": {"aim_time_s": 16.3, "hold_10_5_pct": 29, "hold_10_5_relative_pct": 50, "speed_1s_mm_s": 22.8, "speed_0_25s_mm_s": 26.9}}'::jsonb)
  on conflict (id) do nothing;
end
$$;


-- ============================================================
-- Тренировка 2: Пневматическая винтовка 10 м, 2023-06-26, выстрелов 60, сумма 610.1
-- ============================================================
do $$
declare
  v_face uuid;
  v_tpl  uuid;
  v_pkg  uuid := '0fc60925-a294-9637-853d-b305b764fa75'::uuid;
begin
  select id into v_face from target_faces where code = 'rifle_10m';
  if v_face is null then
    raise exception 'В target_faces нет строки с кодом %', 'rifle_10m';
  end if;

  -- Шаблон упражнения переиспользуется между файлами: ищем по названию
  -- и мишени, заводим только если такого ещё нет.
  select id into v_tpl from exercise_templates
   where name = 'Пневматическая винтовка 10 м' and target_face_id = v_face
   limit 1;
  if v_tpl is null then
    insert into exercise_templates
      (code, name, weapon_type, ammo_type, distance_m, shots_count,
       series_count, shots_per_series, target_face_id, is_custom, is_active)
    values
      ('scatt_rifle_10m', 'Пневматическая винтовка 10 м', 'rifle', 'air', 10, 60, 6, 10, v_face, true, true)
    returning id into v_tpl;
  end if;

  insert into training_packages
    (id, started_at, ended_at, time_is_approximate, package_status,
     editor_mode, is_locked_by_athlete, local_version, extra)
  values
    (v_pkg, '2023-06-26T10:52:00'::timestamptz, '2023-06-26T12:10:07'::timestamptz, true, 'completed',
     'athlete', true, 1, '{"scatt": {"прибор": "SCATT Expert 24.12.2", "стрелок": "Сергей", "средняя_скорость_мм_с": 16.5, "стабильность_темпа_%": 35, "общее_время": "1:18:07", "калибр_мм": 4.5}}'::jsonb)
  on conflict (id) do nothing;

  insert into exercises
    (id, package_id, exercise_name, discipline, distance_meters, target_face_id,
     decimal_scoring, expected_shots, started_at, time_is_approximate, extra)
  values
    (v_pkg, v_pkg, 'Пневматическая винтовка 10 м', 'rifle_10m', 10, v_face,
     true, 60, '2023-06-26T10:52:00'::timestamptz, true,
     jsonb_build_object('template_id', v_tpl))
  on conflict (id) do nothing;

  insert into shots
    (id, exercise_id, shot_no, series_no, x_mm, y_mm, coordinate_source,
     final_score, source, is_manually_corrected, confirmed, shot_time_ms, counts, extra)
  values
    (md5(v_pkg::text || ':' || 1)::uuid, v_pkg, 1, 1, 0.45, -1.09, 'pdf', 10.5, 'pdf', false, true, 21500, true, '{"scatt": {"aim_time_s": 21.5, "hold_10_5_pct": 30, "hold_10_5_relative_pct": 55, "speed_1s_mm_s": 18.9, "speed_0_25s_mm_s": 22.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 2)::uuid, v_pkg, 2, 1, 0.16, -0.44, 'pdf', 10.8, 'pdf', false, true, 36400, true, '{"scatt": {"aim_time_s": 14.9, "hold_10_5_pct": 23, "hold_10_5_relative_pct": 53, "speed_1s_mm_s": 17.0, "speed_0_25s_mm_s": 14.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 3)::uuid, v_pkg, 3, 1, 2.67, 0.4, 'pdf', 9.9, 'pdf', false, true, 61400, true, '{"scatt": {"aim_time_s": 25.0, "hold_10_5_pct": 18, "hold_10_5_relative_pct": 38, "speed_1s_mm_s": 17.8, "speed_0_25s_mm_s": 22.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 4)::uuid, v_pkg, 4, 1, -2.22, 1.39, 'pdf', 9.9, 'pdf', false, true, 77800, true, '{"scatt": {"aim_time_s": 16.4, "hold_10_5_pct": 52, "hold_10_5_relative_pct": 57, "speed_1s_mm_s": 15.3, "speed_0_25s_mm_s": 14.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 5)::uuid, v_pkg, 5, 1, 1.67, 0.98, 'pdf', 10.2, 'pdf', false, true, 97000, true, '{"scatt": {"aim_time_s": 19.2, "hold_10_5_pct": 22, "hold_10_5_relative_pct": 42, "speed_1s_mm_s": 19.0, "speed_0_25s_mm_s": 17.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 6)::uuid, v_pkg, 6, 1, 1.95, 1.21, 'pdf', 10.0, 'pdf', false, true, 116700, true, '{"scatt": {"aim_time_s": 19.7, "hold_10_5_pct": 62, "hold_10_5_relative_pct": 55, "speed_1s_mm_s": 17.6, "speed_0_25s_mm_s": 17.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 7)::uuid, v_pkg, 7, 1, 0.54, 3.0, 'pdf', 9.7, 'pdf', false, true, 136800, true, '{"scatt": {"aim_time_s": 20.1, "hold_10_5_pct": 4, "hold_10_5_relative_pct": 81, "speed_1s_mm_s": 14.8, "speed_0_25s_mm_s": 18.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 8)::uuid, v_pkg, 8, 1, -0.29, 2.42, 'pdf', 10.0, 'pdf', false, true, 154200, true, '{"scatt": {"aim_time_s": 17.4, "hold_10_5_pct": 1, "hold_10_5_relative_pct": 59, "speed_1s_mm_s": 14.2, "speed_0_25s_mm_s": 14.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 9)::uuid, v_pkg, 9, 1, 2.43, 2.46, 'pdf', 9.6, 'pdf', false, true, 171300, true, '{"scatt": {"aim_time_s": 17.1, "hold_10_5_pct": 19, "hold_10_5_relative_pct": 70, "speed_1s_mm_s": 17.0, "speed_0_25s_mm_s": 18.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 10)::uuid, v_pkg, 10, 1, 0.8, 3.18, 'pdf', 9.6, 'pdf', false, true, 189300, true, '{"scatt": {"aim_time_s": 18.0, "hold_10_5_pct": 15, "hold_10_5_relative_pct": 73, "speed_1s_mm_s": 12.6, "speed_0_25s_mm_s": 12.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 11)::uuid, v_pkg, 11, 2, -0.65, -0.95, 'pdf', 10.5, 'pdf', false, true, 209400, true, '{"scatt": {"aim_time_s": 20.1, "hold_10_5_pct": 24, "hold_10_5_relative_pct": 76, "speed_1s_mm_s": 13.9, "speed_0_25s_mm_s": 14.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 12)::uuid, v_pkg, 12, 2, 1.83, -0.3, 'pdf', 10.2, 'pdf', false, true, 230500, true, '{"scatt": {"aim_time_s": 21.1, "hold_10_5_pct": 36, "hold_10_5_relative_pct": 36, "speed_1s_mm_s": 19.6, "speed_0_25s_mm_s": 18.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 13)::uuid, v_pkg, 13, 2, 0.84, 0.62, 'pdf', 10.5, 'pdf', false, true, 244500, true, '{"scatt": {"aim_time_s": 14.0, "hold_10_5_pct": 45, "hold_10_5_relative_pct": 40, "speed_1s_mm_s": 16.3, "speed_0_25s_mm_s": 11.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 14)::uuid, v_pkg, 14, 2, 0.85, -3.29, 'pdf', 9.6, 'pdf', false, true, 260200, true, '{"scatt": {"aim_time_s": 15.7, "hold_10_5_pct": 0, "hold_10_5_relative_pct": 55, "speed_1s_mm_s": 16.7, "speed_0_25s_mm_s": 17.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 15)::uuid, v_pkg, 15, 2, -0.86, 1.21, 'pdf', 10.3, 'pdf', false, true, 276600, true, '{"scatt": {"aim_time_s": 16.4, "hold_10_5_pct": 28, "hold_10_5_relative_pct": 86, "speed_1s_mm_s": 14.0, "speed_0_25s_mm_s": 13.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 16)::uuid, v_pkg, 16, 2, 0.28, 0.64, 'pdf', 10.7, 'pdf', false, true, 297700, true, '{"scatt": {"aim_time_s": 21.1, "hold_10_5_pct": 34, "hold_10_5_relative_pct": 36, "speed_1s_mm_s": 16.0, "speed_0_25s_mm_s": 13.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 17)::uuid, v_pkg, 17, 2, -0.01, 0.02, 'pdf', 10.9, 'pdf', false, true, 316400, true, '{"scatt": {"aim_time_s": 18.7, "hold_10_5_pct": 20, "hold_10_5_relative_pct": 29, "speed_1s_mm_s": 18.1, "speed_0_25s_mm_s": 17.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 18)::uuid, v_pkg, 18, 2, 0.72, 0.3, 'pdf', 10.6, 'pdf', false, true, 334500, true, '{"scatt": {"aim_time_s": 18.1, "hold_10_5_pct": 41, "hold_10_5_relative_pct": 64, "speed_1s_mm_s": 14.9, "speed_0_25s_mm_s": 17.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 19)::uuid, v_pkg, 19, 2, 0.07, -0.42, 'pdf', 10.8, 'pdf', false, true, 356900, true, '{"scatt": {"aim_time_s": 22.4, "hold_10_5_pct": 46, "hold_10_5_relative_pct": 73, "speed_1s_mm_s": 14.9, "speed_0_25s_mm_s": 16.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 20)::uuid, v_pkg, 20, 2, -4.18, -1.99, 'pdf', 9.1, 'pdf', false, true, 377500, true, '{"scatt": {"aim_time_s": 20.6, "hold_10_5_pct": 0, "hold_10_5_relative_pct": 71, "speed_1s_mm_s": 16.1, "speed_0_25s_mm_s": 17.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 21)::uuid, v_pkg, 21, 3, -1.39, -2.51, 'pdf', 9.8, 'pdf', false, true, 403900, true, '{"scatt": {"aim_time_s": 26.4, "hold_10_5_pct": 0, "hold_10_5_relative_pct": 63, "speed_1s_mm_s": 13.4, "speed_0_25s_mm_s": 10.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 22)::uuid, v_pkg, 22, 3, 0.89, 1.12, 'pdf', 10.4, 'pdf', false, true, 421600, true, '{"scatt": {"aim_time_s": 17.7, "hold_10_5_pct": 31, "hold_10_5_relative_pct": 32, "speed_1s_mm_s": 18.0, "speed_0_25s_mm_s": 13.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 23)::uuid, v_pkg, 23, 3, -0.3, -0.9, 'pdf', 10.6, 'pdf', false, true, 437500, true, '{"scatt": {"aim_time_s": 15.9, "hold_10_5_pct": 40, "hold_10_5_relative_pct": 67, "speed_1s_mm_s": 13.2, "speed_0_25s_mm_s": 12.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 24)::uuid, v_pkg, 24, 3, 0.94, -3.06, 'pdf', 9.7, 'pdf', false, true, 456000, true, '{"scatt": {"aim_time_s": 18.5, "hold_10_5_pct": 5, "hold_10_5_relative_pct": 30, "speed_1s_mm_s": 16.7, "speed_0_25s_mm_s": 14.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 25)::uuid, v_pkg, 25, 3, -0.63, -1.85, 'pdf', 10.2, 'pdf', false, true, 474900, true, '{"scatt": {"aim_time_s": 18.9, "hold_10_5_pct": 15, "hold_10_5_relative_pct": 49, "speed_1s_mm_s": 19.9, "speed_0_25s_mm_s": 14.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 26)::uuid, v_pkg, 26, 3, -1.92, -1.08, 'pdf', 10.1, 'pdf', false, true, 492900, true, '{"scatt": {"aim_time_s": 18.0, "hold_10_5_pct": 40, "hold_10_5_relative_pct": 36, "speed_1s_mm_s": 15.3, "speed_0_25s_mm_s": 15.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 27)::uuid, v_pkg, 27, 3, -0.91, -2.92, 'pdf', 9.7, 'pdf', false, true, 511900, true, '{"scatt": {"aim_time_s": 19.0, "hold_10_5_pct": 0, "hold_10_5_relative_pct": 68, "speed_1s_mm_s": 14.3, "speed_0_25s_mm_s": 22.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 28)::uuid, v_pkg, 28, 3, 0.46, 0.39, 'pdf', 10.7, 'pdf', false, true, 531400, true, '{"scatt": {"aim_time_s": 19.5, "hold_10_5_pct": 32, "hold_10_5_relative_pct": 32, "speed_1s_mm_s": 18.2, "speed_0_25s_mm_s": 14.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 29)::uuid, v_pkg, 29, 3, -0.03, -3.03, 'pdf', 9.7, 'pdf', false, true, 553200, true, '{"scatt": {"aim_time_s": 21.8, "hold_10_5_pct": 0, "hold_10_5_relative_pct": 72, "speed_1s_mm_s": 14.9, "speed_0_25s_mm_s": 14.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 30)::uuid, v_pkg, 30, 3, 0.54, -1.63, 'pdf', 10.3, 'pdf', false, true, 572800, true, '{"scatt": {"aim_time_s": 19.6, "hold_10_5_pct": 76, "hold_10_5_relative_pct": 78, "speed_1s_mm_s": 13.0, "speed_0_25s_mm_s": 12.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 31)::uuid, v_pkg, 31, 4, -1.7, 0.2, 'pdf', 10.3, 'pdf', false, true, 591200, true, '{"scatt": {"aim_time_s": 18.4, "hold_10_5_pct": 53, "hold_10_5_relative_pct": 43, "speed_1s_mm_s": 16.7, "speed_0_25s_mm_s": 15.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 32)::uuid, v_pkg, 32, 4, -1.14, -0.25, 'pdf', 10.5, 'pdf', false, true, 610000, true, '{"scatt": {"aim_time_s": 18.8, "hold_10_5_pct": 25, "hold_10_5_relative_pct": 47, "speed_1s_mm_s": 13.8, "speed_0_25s_mm_s": 11.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 33)::uuid, v_pkg, 33, 4, -2.84, -0.78, 'pdf', 9.8, 'pdf', false, true, 629800, true, '{"scatt": {"aim_time_s": 19.8, "hold_10_5_pct": 41, "hold_10_5_relative_pct": 50, "speed_1s_mm_s": 18.3, "speed_0_25s_mm_s": 17.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 34)::uuid, v_pkg, 34, 4, -1.15, -0.75, 'pdf', 10.4, 'pdf', false, true, 648700, true, '{"scatt": {"aim_time_s": 18.9, "hold_10_5_pct": 35, "hold_10_5_relative_pct": 40, "speed_1s_mm_s": 15.2, "speed_0_25s_mm_s": 13.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 35)::uuid, v_pkg, 35, 4, 0.14, 0.02, 'pdf', 10.9, 'pdf', false, true, 667900, true, '{"scatt": {"aim_time_s": 19.2, "hold_10_5_pct": 20, "hold_10_5_relative_pct": 91, "speed_1s_mm_s": 11.1, "speed_0_25s_mm_s": 12.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 36)::uuid, v_pkg, 36, 4, -2.48, -0.51, 'pdf', 9.9, 'pdf', false, true, 687800, true, '{"scatt": {"aim_time_s": 19.9, "hold_10_5_pct": 25, "hold_10_5_relative_pct": 74, "speed_1s_mm_s": 14.2, "speed_0_25s_mm_s": 15.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 37)::uuid, v_pkg, 37, 4, -0.66, -1.68, 'pdf', 10.2, 'pdf', false, true, 707300, true, '{"scatt": {"aim_time_s": 19.5, "hold_10_5_pct": 57, "hold_10_5_relative_pct": 78, "speed_1s_mm_s": 16.4, "speed_0_25s_mm_s": 21.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 38)::uuid, v_pkg, 38, 4, 0.65, -0.62, 'pdf', 10.6, 'pdf', false, true, 726600, true, '{"scatt": {"aim_time_s": 19.3, "hold_10_5_pct": 19, "hold_10_5_relative_pct": 26, "speed_1s_mm_s": 20.4, "speed_0_25s_mm_s": 17.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 39)::uuid, v_pkg, 39, 4, -1.65, 0.24, 'pdf', 10.3, 'pdf', false, true, 743100, true, '{"scatt": {"aim_time_s": 16.5, "hold_10_5_pct": 4, "hold_10_5_relative_pct": 68, "speed_1s_mm_s": 14.1, "speed_0_25s_mm_s": 6.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 40)::uuid, v_pkg, 40, 4, 2.16, 2.23, 'pdf', 9.7, 'pdf', false, true, 764400, true, '{"scatt": {"aim_time_s": 21.3, "hold_10_5_pct": 29, "hold_10_5_relative_pct": 31, "speed_1s_mm_s": 22.6, "speed_0_25s_mm_s": 25.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 41)::uuid, v_pkg, 41, 5, -0.5, -1.19, 'pdf', 10.4, 'pdf', false, true, 779100, true, '{"scatt": {"aim_time_s": 14.7, "hold_10_5_pct": 15, "hold_10_5_relative_pct": 80, "speed_1s_mm_s": 12.4, "speed_0_25s_mm_s": 14.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 42)::uuid, v_pkg, 42, 5, 1.27, -1.37, 'pdf', 10.2, 'pdf', false, true, 796300, true, '{"scatt": {"aim_time_s": 17.2, "hold_10_5_pct": 2, "hold_10_5_relative_pct": 55, "speed_1s_mm_s": 16.2, "speed_0_25s_mm_s": 16.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 43)::uuid, v_pkg, 43, 5, 0.78, 0.33, 'pdf', 10.6, 'pdf', false, true, 814300, true, '{"scatt": {"aim_time_s": 18.0, "hold_10_5_pct": 40, "hold_10_5_relative_pct": 46, "speed_1s_mm_s": 16.8, "speed_0_25s_mm_s": 14.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 44)::uuid, v_pkg, 44, 5, -2.14, -1.48, 'pdf', 9.9, 'pdf', false, true, 830000, true, '{"scatt": {"aim_time_s": 15.7, "hold_10_5_pct": 14, "hold_10_5_relative_pct": 56, "speed_1s_mm_s": 18.4, "speed_0_25s_mm_s": 18.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 45)::uuid, v_pkg, 45, 5, 0.86, 1.45, 'pdf', 10.3, 'pdf', false, true, 850400, true, '{"scatt": {"aim_time_s": 20.4, "hold_10_5_pct": 28, "hold_10_5_relative_pct": 25, "speed_1s_mm_s": 21.7, "speed_0_25s_mm_s": 20.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 46)::uuid, v_pkg, 46, 5, -1.46, -1.75, 'pdf', 10.0, 'pdf', false, true, 870000, true, '{"scatt": {"aim_time_s": 19.6, "hold_10_5_pct": 0, "hold_10_5_relative_pct": 38, "speed_1s_mm_s": 15.4, "speed_0_25s_mm_s": 9.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 47)::uuid, v_pkg, 47, 5, -2.35, -1.44, 'pdf', 9.9, 'pdf', false, true, 888400, true, '{"scatt": {"aim_time_s": 18.4, "hold_10_5_pct": 5, "hold_10_5_relative_pct": 76, "speed_1s_mm_s": 13.8, "speed_0_25s_mm_s": 13.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 48)::uuid, v_pkg, 48, 5, 1.5, -0.64, 'pdf', 10.3, 'pdf', false, true, 906600, true, '{"scatt": {"aim_time_s": 18.2, "hold_10_5_pct": 38, "hold_10_5_relative_pct": 55, "speed_1s_mm_s": 16.1, "speed_0_25s_mm_s": 15.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 49)::uuid, v_pkg, 49, 5, -1.41, 0.01, 'pdf', 10.4, 'pdf', false, true, 935500, true, '{"scatt": {"aim_time_s": 28.9, "hold_10_5_pct": 28, "hold_10_5_relative_pct": 72, "speed_1s_mm_s": 17.2, "speed_0_25s_mm_s": 15.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 50)::uuid, v_pkg, 50, 5, -0.27, 2.45, 'pdf', 10.0, 'pdf', false, true, 955200, true, '{"scatt": {"aim_time_s": 19.7, "hold_10_5_pct": 35, "hold_10_5_relative_pct": 66, "speed_1s_mm_s": 16.3, "speed_0_25s_mm_s": 13.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 51)::uuid, v_pkg, 51, 6, -3.78, -0.91, 'pdf', 9.4, 'pdf', false, true, 976300, true, '{"scatt": {"aim_time_s": 21.1, "hold_10_5_pct": 25, "hold_10_5_relative_pct": 45, "speed_1s_mm_s": 16.2, "speed_0_25s_mm_s": 18.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 52)::uuid, v_pkg, 52, 6, -0.11, 0.69, 'pdf', 10.7, 'pdf', false, true, 993700, true, '{"scatt": {"aim_time_s": 17.4, "hold_10_5_pct": 43, "hold_10_5_relative_pct": 52, "speed_1s_mm_s": 16.6, "speed_0_25s_mm_s": 14.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 53)::uuid, v_pkg, 53, 6, 3.78, 0.81, 'pdf', 9.4, 'pdf', false, true, 1007900, true, '{"scatt": {"aim_time_s": 14.2, "hold_10_5_pct": 34, "hold_10_5_relative_pct": 33, "speed_1s_mm_s": 18.3, "speed_0_25s_mm_s": 23.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 54)::uuid, v_pkg, 54, 6, 0.32, 2.99, 'pdf', 9.7, 'pdf', false, true, 1025700, true, '{"scatt": {"aim_time_s": 17.8, "hold_10_5_pct": 43, "hold_10_5_relative_pct": 58, "speed_1s_mm_s": 15.9, "speed_0_25s_mm_s": 16.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 55)::uuid, v_pkg, 55, 6, 0.98, 0.82, 'pdf', 10.4, 'pdf', false, true, 1041900, true, '{"scatt": {"aim_time_s": 16.2, "hold_10_5_pct": 55, "hold_10_5_relative_pct": 72, "speed_1s_mm_s": 13.5, "speed_0_25s_mm_s": 13.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 56)::uuid, v_pkg, 56, 6, -1.82, 0.49, 'pdf', 10.2, 'pdf', false, true, 1057000, true, '{"scatt": {"aim_time_s": 15.1, "hold_10_5_pct": 26, "hold_10_5_relative_pct": 73, "speed_1s_mm_s": 14.6, "speed_0_25s_mm_s": 15.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 57)::uuid, v_pkg, 57, 6, -1.48, -1.88, 'pdf', 10.0, 'pdf', false, true, 1073500, true, '{"scatt": {"aim_time_s": 16.5, "hold_10_5_pct": 23, "hold_10_5_relative_pct": 57, "speed_1s_mm_s": 16.4, "speed_0_25s_mm_s": 19.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 58)::uuid, v_pkg, 58, 6, 0.07, -0.81, 'pdf', 10.6, 'pdf', false, true, 1089800, true, '{"scatt": {"aim_time_s": 16.3, "hold_10_5_pct": 35, "hold_10_5_relative_pct": 40, "speed_1s_mm_s": 23.5, "speed_0_25s_mm_s": 22.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 59)::uuid, v_pkg, 59, 6, -0.41, 0.31, 'pdf', 10.7, 'pdf', false, true, 1108700, true, '{"scatt": {"aim_time_s": 18.9, "hold_10_5_pct": 21, "hold_10_5_relative_pct": 28, "speed_1s_mm_s": 21.0, "speed_0_25s_mm_s": 22.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 60)::uuid, v_pkg, 60, 6, -2.55, 1.43, 'pdf', 9.8, 'pdf', false, true, 1129200, true, '{"scatt": {"aim_time_s": 20.5, "hold_10_5_pct": 12, "hold_10_5_relative_pct": 21, "speed_1s_mm_s": 27.4, "speed_0_25s_mm_s": 29.1}}'::jsonb)
  on conflict (id) do nothing;
end
$$;


-- ============================================================
-- Тренировка 3: Пневматическая винтовка 10 м, 2023-06-23, выстрелов 30, сумма 306.9
-- ============================================================
do $$
declare
  v_face uuid;
  v_tpl  uuid;
  v_pkg  uuid := '178de3f3-7e6b-fac3-3b1c-5a7598623c32'::uuid;
begin
  select id into v_face from target_faces where code = 'rifle_10m';
  if v_face is null then
    raise exception 'В target_faces нет строки с кодом %', 'rifle_10m';
  end if;

  -- Шаблон упражнения переиспользуется между файлами: ищем по названию
  -- и мишени, заводим только если такого ещё нет.
  select id into v_tpl from exercise_templates
   where name = 'Пневматическая винтовка 10 м' and target_face_id = v_face
   limit 1;
  if v_tpl is null then
    insert into exercise_templates
      (code, name, weapon_type, ammo_type, distance_m, shots_count,
       series_count, shots_per_series, target_face_id, is_custom, is_active)
    values
      ('scatt_rifle_10m', 'Пневматическая винтовка 10 м', 'rifle', 'air', 10, 60, 6, 10, v_face, true, true)
    returning id into v_tpl;
  end if;

  insert into training_packages
    (id, started_at, ended_at, time_is_approximate, package_status,
     editor_mode, is_locked_by_athlete, local_version, extra)
  values
    (v_pkg, '2023-06-23T10:15:00'::timestamptz, '2023-06-23T10:46:19'::timestamptz, true, 'completed',
     'athlete', true, 1, '{"scatt": {"прибор": "SCATT Expert 24.12.2", "стрелок": "Сергей", "средняя_скорость_мм_с": 16.1, "стабильность_темпа_%": 58, "общее_время": "0:31:19", "калибр_мм": 4.5}}'::jsonb)
  on conflict (id) do nothing;

  insert into exercises
    (id, package_id, exercise_name, discipline, distance_meters, target_face_id,
     decimal_scoring, expected_shots, started_at, time_is_approximate, extra)
  values
    (v_pkg, v_pkg, 'Пневматическая винтовка 10 м', 'rifle_10m', 10, v_face,
     true, 30, '2023-06-23T10:15:00'::timestamptz, true,
     jsonb_build_object('template_id', v_tpl))
  on conflict (id) do nothing;

  insert into shots
    (id, exercise_id, shot_no, series_no, x_mm, y_mm, coordinate_source,
     final_score, source, is_manually_corrected, confirmed, shot_time_ms, counts, extra)
  values
    (md5(v_pkg::text || ':' || 1)::uuid, v_pkg, 1, 1, 2.1, -0.06, 'pdf', 10.1, 'pdf', false, true, 18600, true, '{"scatt": {"aim_time_s": 18.6, "hold_10_5_pct": 11, "hold_10_5_relative_pct": 52, "speed_1s_mm_s": 17.9, "speed_0_25s_mm_s": 16.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 2)::uuid, v_pkg, 2, 1, 2.77, 1.3, 'pdf', 9.7, 'pdf', false, true, 34500, true, '{"scatt": {"aim_time_s": 15.9, "hold_10_5_pct": 0, "hold_10_5_relative_pct": 79, "speed_1s_mm_s": 15.0, "speed_0_25s_mm_s": 9.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 3)::uuid, v_pkg, 3, 1, -0.62, 0.83, 'pdf', 10.5, 'pdf', false, true, 54100, true, '{"scatt": {"aim_time_s": 19.6, "hold_10_5_pct": 60, "hold_10_5_relative_pct": 65, "speed_1s_mm_s": 16.5, "speed_0_25s_mm_s": 17.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 4)::uuid, v_pkg, 4, 1, 0.61, 1.87, 'pdf', 10.2, 'pdf', false, true, 81300, true, '{"scatt": {"aim_time_s": 27.2, "hold_10_5_pct": 21, "hold_10_5_relative_pct": 59, "speed_1s_mm_s": 16.3, "speed_0_25s_mm_s": 13.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 5)::uuid, v_pkg, 5, 1, 0.15, 0.63, 'pdf', 10.7, 'pdf', false, true, 101900, true, '{"scatt": {"aim_time_s": 20.6, "hold_10_5_pct": 41, "hold_10_5_relative_pct": 68, "speed_1s_mm_s": 14.0, "speed_0_25s_mm_s": 10.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 6)::uuid, v_pkg, 6, 1, 2.18, 1.4, 'pdf', 9.9, 'pdf', false, true, 126500, true, '{"scatt": {"aim_time_s": 24.6, "hold_10_5_pct": 34, "hold_10_5_relative_pct": 72, "speed_1s_mm_s": 13.6, "speed_0_25s_mm_s": 15.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 7)::uuid, v_pkg, 7, 1, 0.76, 1.38, 'pdf', 10.3, 'pdf', false, true, 152900, true, '{"scatt": {"aim_time_s": 26.4, "hold_10_5_pct": 6, "hold_10_5_relative_pct": 55, "speed_1s_mm_s": 15.2, "speed_0_25s_mm_s": 17.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 8)::uuid, v_pkg, 8, 1, 1.86, 1.31, 'pdf', 10.0, 'pdf', false, true, 172300, true, '{"scatt": {"aim_time_s": 19.4, "hold_10_5_pct": 46, "hold_10_5_relative_pct": 51, "speed_1s_mm_s": 19.1, "speed_0_25s_mm_s": 23.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 9)::uuid, v_pkg, 9, 1, 0.57, -0.01, 'pdf', 10.7, 'pdf', false, true, 195700, true, '{"scatt": {"aim_time_s": 23.4, "hold_10_5_pct": 33, "hold_10_5_relative_pct": 56, "speed_1s_mm_s": 16.5, "speed_0_25s_mm_s": 13.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 10)::uuid, v_pkg, 10, 1, -0.41, 2.01, 'pdf', 10.1, 'pdf', false, true, 217200, true, '{"scatt": {"aim_time_s": 21.5, "hold_10_5_pct": 40, "hold_10_5_relative_pct": 66, "speed_1s_mm_s": 13.3, "speed_0_25s_mm_s": 11.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 11)::uuid, v_pkg, 11, 2, 0.76, 0.18, 'pdf', 10.6, 'pdf', false, true, 234700, true, '{"scatt": {"aim_time_s": 17.5, "hold_10_5_pct": 56, "hold_10_5_relative_pct": 56, "speed_1s_mm_s": 15.5, "speed_0_25s_mm_s": 9.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 12)::uuid, v_pkg, 12, 2, -0.18, 1.85, 'pdf', 10.2, 'pdf', false, true, 258300, true, '{"scatt": {"aim_time_s": 23.6, "hold_10_5_pct": 71, "hold_10_5_relative_pct": 80, "speed_1s_mm_s": 14.6, "speed_0_25s_mm_s": 17.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 13)::uuid, v_pkg, 13, 2, 2.19, 0.28, 'pdf', 10.1, 'pdf', false, true, 275900, true, '{"scatt": {"aim_time_s": 17.6, "hold_10_5_pct": 37, "hold_10_5_relative_pct": 42, "speed_1s_mm_s": 17.1, "speed_0_25s_mm_s": 19.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 14)::uuid, v_pkg, 14, 2, -0.44, 1.31, 'pdf', 10.4, 'pdf', false, true, 301100, true, '{"scatt": {"aim_time_s": 25.2, "hold_10_5_pct": 45, "hold_10_5_relative_pct": 52, "speed_1s_mm_s": 15.2, "speed_0_25s_mm_s": 14.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 15)::uuid, v_pkg, 15, 2, 0.56, 1.7, 'pdf', 10.2, 'pdf', false, true, 319800, true, '{"scatt": {"aim_time_s": 18.7, "hold_10_5_pct": 59, "hold_10_5_relative_pct": 69, "speed_1s_mm_s": 14.6, "speed_0_25s_mm_s": 10.6}}'::jsonb),
    (md5(v_pkg::text || ':' || 16)::uuid, v_pkg, 16, 2, 1.21, 0.07, 'pdf', 10.5, 'pdf', false, true, 339700, true, '{"scatt": {"aim_time_s": 19.9, "hold_10_5_pct": 40, "hold_10_5_relative_pct": 46, "speed_1s_mm_s": 17.7, "speed_0_25s_mm_s": 16.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 17)::uuid, v_pkg, 17, 2, -1.13, 0.89, 'pdf', 10.4, 'pdf', false, true, 358100, true, '{"scatt": {"aim_time_s": 18.4, "hold_10_5_pct": 29, "hold_10_5_relative_pct": 50, "speed_1s_mm_s": 15.3, "speed_0_25s_mm_s": 12.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 18)::uuid, v_pkg, 18, 2, -0.1, 1.72, 'pdf', 10.2, 'pdf', false, true, 379900, true, '{"scatt": {"aim_time_s": 21.8, "hold_10_5_pct": 53, "hold_10_5_relative_pct": 69, "speed_1s_mm_s": 16.8, "speed_0_25s_mm_s": 20.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 19)::uuid, v_pkg, 19, 2, 0.19, 2.3, 'pdf', 10.0, 'pdf', false, true, 397800, true, '{"scatt": {"aim_time_s": 17.9, "hold_10_5_pct": 52, "hold_10_5_relative_pct": 54, "speed_1s_mm_s": 18.4, "speed_0_25s_mm_s": 17.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 20)::uuid, v_pkg, 20, 2, -0.25, 0.68, 'pdf', 10.6, 'pdf', false, true, 420100, true, '{"scatt": {"aim_time_s": 22.3, "hold_10_5_pct": 20, "hold_10_5_relative_pct": 45, "speed_1s_mm_s": 17.9, "speed_0_25s_mm_s": 16.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 21)::uuid, v_pkg, 21, 3, 1.14, 0.07, 'pdf', 10.5, 'pdf', false, true, 441100, true, '{"scatt": {"aim_time_s": 21.0, "hold_10_5_pct": 47, "hold_10_5_relative_pct": 68, "speed_1s_mm_s": 15.2, "speed_0_25s_mm_s": 18.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 22)::uuid, v_pkg, 22, 3, 3.12, 1.78, 'pdf', 9.5, 'pdf', false, true, 460000, true, '{"scatt": {"aim_time_s": 18.9, "hold_10_5_pct": 53, "hold_10_5_relative_pct": 59, "speed_1s_mm_s": 18.0, "speed_0_25s_mm_s": 26.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 23)::uuid, v_pkg, 23, 3, 1.05, -0.39, 'pdf', 10.5, 'pdf', false, true, 478400, true, '{"scatt": {"aim_time_s": 18.4, "hold_10_5_pct": 56, "hold_10_5_relative_pct": 58, "speed_1s_mm_s": 17.7, "speed_0_25s_mm_s": 16.3}}'::jsonb),
    (md5(v_pkg::text || ':' || 24)::uuid, v_pkg, 24, 3, -1.78, 1.33, 'pdf', 10.1, 'pdf', false, true, 495400, true, '{"scatt": {"aim_time_s": 17.0, "hold_10_5_pct": 22, "hold_10_5_relative_pct": 50, "speed_1s_mm_s": 14.7, "speed_0_25s_mm_s": 13.9}}'::jsonb),
    (md5(v_pkg::text || ':' || 25)::uuid, v_pkg, 25, 3, 2.11, 2.28, 'pdf', 9.7, 'pdf', false, true, 512800, true, '{"scatt": {"aim_time_s": 17.4, "hold_10_5_pct": 17, "hold_10_5_relative_pct": 37, "speed_1s_mm_s": 22.2, "speed_0_25s_mm_s": 23.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 26)::uuid, v_pkg, 26, 3, -1.22, 1.89, 'pdf', 10.0, 'pdf', false, true, 535100, true, '{"scatt": {"aim_time_s": 22.3, "hold_10_5_pct": 8, "hold_10_5_relative_pct": 70, "speed_1s_mm_s": 16.2, "speed_0_25s_mm_s": 20.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 27)::uuid, v_pkg, 27, 3, 0.18, -0.23, 'pdf', 10.8, 'pdf', false, true, 553500, true, '{"scatt": {"aim_time_s": 18.4, "hold_10_5_pct": 27, "hold_10_5_relative_pct": 33, "speed_1s_mm_s": 15.3, "speed_0_25s_mm_s": 15.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 28)::uuid, v_pkg, 28, 3, 1.55, 1.36, 'pdf', 10.1, 'pdf', false, true, 573500, true, '{"scatt": {"aim_time_s": 20.0, "hold_10_5_pct": 12, "hold_10_5_relative_pct": 59, "speed_1s_mm_s": 16.9, "speed_0_25s_mm_s": 12.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 29)::uuid, v_pkg, 29, 3, -1.61, 0.73, 'pdf', 10.2, 'pdf', false, true, 595400, true, '{"scatt": {"aim_time_s": 21.9, "hold_10_5_pct": 61, "hold_10_5_relative_pct": 79, "speed_1s_mm_s": 13.5, "speed_0_25s_mm_s": 12.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 30)::uuid, v_pkg, 30, 3, 1.71, 1.19, 'pdf', 10.1, 'pdf', false, true, 614800, true, '{"scatt": {"aim_time_s": 19.4, "hold_10_5_pct": 25, "hold_10_5_relative_pct": 56, "speed_1s_mm_s": 14.5, "speed_0_25s_mm_s": 14.8}}'::jsonb)
  on conflict (id) do nothing;
end
$$;


-- ============================================================
-- Тренировка 4: Малокалиберная винтовка 50 м, 2023-06-20, выстрелов 20, сумма 193.7
-- ============================================================
do $$
declare
  v_face uuid;
  v_tpl  uuid;
  v_pkg  uuid := '3f02928c-c500-008c-e711-9225649b9adb'::uuid;
begin
  select id into v_face from target_faces where code = 'rifle_50m';
  if v_face is null then
    raise exception 'В target_faces нет строки с кодом %', 'rifle_50m';
  end if;

  -- Шаблон упражнения переиспользуется между файлами: ищем по названию
  -- и мишени, заводим только если такого ещё нет.
  select id into v_tpl from exercise_templates
   where name = 'Малокалиберная винтовка 50 м' and target_face_id = v_face
   limit 1;
  if v_tpl is null then
    insert into exercise_templates
      (code, name, weapon_type, ammo_type, distance_m, shots_count,
       series_count, shots_per_series, target_face_id, is_custom, is_active)
    values
      ('scatt_rifle_50m', 'Малокалиберная винтовка 50 м', 'rifle', 'smallbore', 50, 60, 6, 10, v_face, true, true)
    returning id into v_tpl;
  end if;

  insert into training_packages
    (id, started_at, ended_at, time_is_approximate, package_status,
     editor_mode, is_locked_by_athlete, local_version, extra)
  values
    (v_pkg, '2023-06-20T12:20:00'::timestamptz, '2023-06-20T12:48:24'::timestamptz, true, 'completed',
     'athlete', true, 1, '{"scatt": {"прибор": "SCATT Expert 24.12.2", "стрелок": "Сергей", "средняя_скорость_мм_с": 62.4, "стабильность_темпа_%": 14, "общее_время": "0:28:24", "калибр_мм": 5.6}}'::jsonb)
  on conflict (id) do nothing;

  insert into exercises
    (id, package_id, exercise_name, discipline, distance_meters, target_face_id,
     decimal_scoring, expected_shots, started_at, time_is_approximate, extra)
  values
    (v_pkg, v_pkg, 'Малокалиберная винтовка 50 м', 'rifle_50m', 50, v_face,
     true, 20, '2023-06-20T12:20:00'::timestamptz, true,
     jsonb_build_object('template_id', v_tpl))
  on conflict (id) do nothing;

  insert into shots
    (id, exercise_id, shot_no, series_no, x_mm, y_mm, coordinate_source,
     final_score, source, is_manually_corrected, confirmed, shot_time_ms, counts, extra)
  values
    (md5(v_pkg::text || ':' || 1)::uuid, v_pkg, 1, 1, -7.7, -10.26, 'pdf', 9.4, 'pdf', false, true, 19600, true, '{"scatt": {"aim_time_s": 19.6, "hold_10_5_pct": 22, "hold_10_5_relative_pct": 35, "speed_1s_mm_s": 69.7, "speed_0_25s_mm_s": 60.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 2)::uuid, v_pkg, 2, 1, 18.91, 1.0, 'pdf', 8.6, 'pdf', false, true, 40200, true, '{"scatt": {"aim_time_s": 20.6, "hold_10_5_pct": 25, "hold_10_5_relative_pct": 25, "speed_1s_mm_s": 85.3, "speed_0_25s_mm_s": 73.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 3)::uuid, v_pkg, 3, 1, 2.4, 6.45, 'pdf', 10.1, 'pdf', false, true, 57100, true, '{"scatt": {"aim_time_s": 16.9, "hold_10_5_pct": 25, "hold_10_5_relative_pct": 29, "speed_1s_mm_s": 57.8, "speed_0_25s_mm_s": 52.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 4)::uuid, v_pkg, 4, 1, 12.77, 6.4, 'pdf', 9.2, 'pdf', false, true, 64000, true, '{"scatt": {"aim_time_s": 6.9, "hold_10_5_pct": 8, "hold_10_5_relative_pct": 26, "speed_1s_mm_s": 90.0, "speed_0_25s_mm_s": 63.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 5)::uuid, v_pkg, 5, 1, 3.14, 6.2, 'pdf', 10.1, 'pdf', false, true, 83400, true, '{"scatt": {"aim_time_s": 19.4, "hold_10_5_pct": 19, "hold_10_5_relative_pct": 29, "speed_1s_mm_s": 72.2, "speed_0_25s_mm_s": 84.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 6)::uuid, v_pkg, 6, 1, -2.4, 2.07, 'pdf', 10.5, 'pdf', false, true, 95600, true, '{"scatt": {"aim_time_s": 12.2, "hold_10_5_pct": 37, "hold_10_5_relative_pct": 33, "speed_1s_mm_s": 52.0, "speed_0_25s_mm_s": 46.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 7)::uuid, v_pkg, 7, 1, -6.69, 1.32, 'pdf', 10.1, 'pdf', false, true, 101900, true, '{"scatt": {"aim_time_s": 6.3, "hold_10_5_pct": 22, "hold_10_5_relative_pct": 53, "speed_1s_mm_s": 56.6, "speed_0_25s_mm_s": 69.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 8)::uuid, v_pkg, 8, 1, 5.25, 13.04, 'pdf', 9.2, 'pdf', false, true, 108400, true, '{"scatt": {"aim_time_s": 6.5, "hold_10_5_pct": 2, "hold_10_5_relative_pct": 34, "speed_1s_mm_s": 57.5, "speed_0_25s_mm_s": 62.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 9)::uuid, v_pkg, 9, 1, 1.29, 10.46, 'pdf', 9.6, 'pdf', false, true, 116900, true, '{"scatt": {"aim_time_s": 8.5, "hold_10_5_pct": 23, "hold_10_5_relative_pct": 29, "speed_1s_mm_s": 63.1, "speed_0_25s_mm_s": 49.0}}'::jsonb),
    (md5(v_pkg::text || ':' || 10)::uuid, v_pkg, 10, 1, 0.29, 11.52, 'pdf', 9.5, 'pdf', false, true, 131500, true, '{"scatt": {"aim_time_s": 14.6, "hold_10_5_pct": 34, "hold_10_5_relative_pct": 50, "speed_1s_mm_s": 54.6, "speed_0_25s_mm_s": 61.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 11)::uuid, v_pkg, 11, 2, 9.56, -4.3, 'pdf', 9.6, 'pdf', false, true, 146000, true, '{"scatt": {"aim_time_s": 14.5, "hold_10_5_pct": 36, "hold_10_5_relative_pct": 42, "speed_1s_mm_s": 60.1, "speed_0_25s_mm_s": 53.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 12)::uuid, v_pkg, 12, 2, 10.03, 5.36, 'pdf', 9.5, 'pdf', false, true, 153400, true, '{"scatt": {"aim_time_s": 7.4, "hold_10_5_pct": 34, "hold_10_5_relative_pct": 38, "speed_1s_mm_s": 66.3, "speed_0_25s_mm_s": 82.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 13)::uuid, v_pkg, 13, 2, 2.41, 4.47, 'pdf', 10.3, 'pdf', false, true, 165500, true, '{"scatt": {"aim_time_s": 12.1, "hold_10_5_pct": 7, "hold_10_5_relative_pct": 60, "speed_1s_mm_s": 52.3, "speed_0_25s_mm_s": 45.5}}'::jsonb),
    (md5(v_pkg::text || ':' || 14)::uuid, v_pkg, 14, 2, -3.9, 11.92, 'pdf', 9.4, 'pdf', false, true, 171600, true, '{"scatt": {"aim_time_s": 6.1, "hold_10_5_pct": 6, "hold_10_5_relative_pct": 29, "speed_1s_mm_s": 65.8, "speed_0_25s_mm_s": 72.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 15)::uuid, v_pkg, 15, 2, 1.98, 7.3, 'pdf', 10.0, 'pdf', false, true, 194300, true, '{"scatt": {"aim_time_s": 22.7, "hold_10_5_pct": 8, "hold_10_5_relative_pct": 21, "speed_1s_mm_s": 62.6, "speed_0_25s_mm_s": 44.1}}'::jsonb),
    (md5(v_pkg::text || ':' || 16)::uuid, v_pkg, 16, 2, 3.73, 9.83, 'pdf', 9.6, 'pdf', false, true, 199800, true, '{"scatt": {"aim_time_s": 5.5, "hold_10_5_pct": 2, "hold_10_5_relative_pct": 58, "speed_1s_mm_s": 51.0, "speed_0_25s_mm_s": 62.4}}'::jsonb),
    (md5(v_pkg::text || ':' || 17)::uuid, v_pkg, 17, 2, 2.32, 4.88, 'pdf', 10.3, 'pdf', false, true, 206700, true, '{"scatt": {"aim_time_s": 6.9, "hold_10_5_pct": 32, "hold_10_5_relative_pct": 56, "speed_1s_mm_s": 60.8, "speed_0_25s_mm_s": 77.2}}'::jsonb),
    (md5(v_pkg::text || ':' || 18)::uuid, v_pkg, 18, 2, 1.22, 6.92, 'pdf', 10.1, 'pdf', false, true, 212400, true, '{"scatt": {"aim_time_s": 5.7, "hold_10_5_pct": 4, "hold_10_5_relative_pct": 59, "speed_1s_mm_s": 51.2, "speed_0_25s_mm_s": 52.7}}'::jsonb),
    (md5(v_pkg::text || ':' || 19)::uuid, v_pkg, 19, 2, 8.35, 11.13, 'pdf', 9.2, 'pdf', false, true, 218100, true, '{"scatt": {"aim_time_s": 5.7, "hold_10_5_pct": 17, "hold_10_5_relative_pct": 42, "speed_1s_mm_s": 69.8, "speed_0_25s_mm_s": 79.8}}'::jsonb),
    (md5(v_pkg::text || ':' || 20)::uuid, v_pkg, 20, 2, 8.61, 8.49, 'pdf', 9.4, 'pdf', false, true, 222900, true, '{"scatt": {"aim_time_s": 4.8, "hold_10_5_pct": 37, "hold_10_5_relative_pct": 50, "speed_1s_mm_s": 49.9, "speed_0_25s_mm_s": 55.2}}'::jsonb)
  on conflict (id) do nothing;
end
$$;


notify pgrst, 'reload schema';
