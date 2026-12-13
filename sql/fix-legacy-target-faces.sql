-- Починка заводских шаблонов, смотревших на мишени без геометрии.
--
-- В базе две системы имён мишеней. Рабочая — rifle_10m, pistol_10m,
-- rifle_50m, pistol_25m: у этих строк заполнен ring_config, и ровно
-- эти коды знает приложение (lib/models/target_face.dart). Четыре
-- строки от первой версии схемы — air_rifle_10m, air_pistol_10m,
-- sb_rifle_50m, sb_pistol_25m — с пустым ring_config, и приложению
-- такие коды неизвестны.
--
-- Семь заводских шаблонов (ВП-60 м/ж, ПП-60 м/ж, МВ 3х20 м/ж,
-- МВ-60 лёжа) ссылались именно на старые. Выбрав такое упражнение,
-- спортсмен получал мишень без колец — то есть считать было не по чему.
--
-- Скрипт переводит ссылки на рабочие мишени. Старые строки не
-- удаляются: на них больше никто не ссылается, и пусть лежат, пока не
-- будет решено, что с ними делать.
--
-- Идемпотентно: повторный запуск не найдёт ни одной ссылки на пустую
-- мишень и не сделает ничего.

update exercise_templates t
set target_face_id = nf.id
from target_faces of_, target_faces nf
where t.target_face_id = of_.id
  and of_.ring_config = '[]'::jsonb
  and nf.code = case of_.code
        when 'air_rifle_10m'  then 'rifle_10m'
        when 'air_pistol_10m' then 'pistol_10m'
        when 'sb_rifle_50m'   then 'rifle_50m'
        when 'sb_pistol_25m'  then 'pistol_25m'
      end;

update exercises e
set target_face_id = nf.id
from target_faces of_, target_faces nf
where e.target_face_id = of_.id
  and of_.ring_config = '[]'::jsonb
  and nf.code = case of_.code
        when 'air_rifle_10m'  then 'rifle_10m'
        when 'air_pistol_10m' then 'pistol_10m'
        when 'sb_rifle_50m'   then 'rifle_50m'
        when 'sb_pistol_25m'  then 'pistol_25m'
      end;

-- Проверка: обе цифры должны быть 0.
select
  (select count(*) from exercise_templates t
     join target_faces f on f.id = t.target_face_id
    where f.ring_config = '[]'::jsonb) as шаблонов_на_пустой_мишени,
  (select count(*) from exercises e
     join target_faces f on f.id = e.target_face_id
    where f.ring_config = '[]'::jsonb) as упражнений_на_пустой_мишени;
