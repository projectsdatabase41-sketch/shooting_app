-- 18.12.2026: перенос 7 старых заметок о здоровье из public.notes в public.health_records
-- (модуль «Здоровье»). id = notes.id::text, owner_id — из существующих health_records,
-- occurred_at = created_at заметки. Применено; total=10 (3 стоматологии Кимы + 7 заметок).
insert into public.health_records (id, owner_id, occurred_at, discipline, kind, title, note, source, created_at)
select n.id::text,
       (select owner_id from public.health_records limit 1),
       n.created_at,
       case
         when n.summary ilike '%МРТ%' or n.summary ilike '%Реабилитация%' then 'orthopedics'
         when n.summary ilike '%Копрограмм%' or n.summary ilike '%Паразит%' then 'gastroenterology'
         else 'other'
       end,
       case
         when n.summary ilike '%Реабилитация%' or n.summary ilike '%Паразит%' then 'medication'
         when n.summary ilike '%МРТ%' or n.summary ilike '%крови%' or n.summary ilike '%мочи%' or n.summary ilike '%Копрограмм%' then 'diagnosis'
         else 'complaint'
       end,
       left(coalesce(nullif(n.summary,''), nullif(n.topic,''), 'Заметка о здоровье'), 200),
       left(coalesce(n.content,''), 5000),
       'notes',
       now()
from public.notes n
where lower(coalesce(n.topic,'')||' '||coalesce(n.category,'')||' '||coalesce(n.tags::text,'')||' '||coalesce(n.summary,'')) like '%здоров%'
  and not exists (select 1 from public.health_records h where h.id = n.id::text)
on conflict (id) do nothing;

-- Кими писал дисциплину/вид по-русски; приложение ждёт ключи enum.
update public.health_records set discipline = 'dentistry' where discipline = 'стоматология';
update public.health_records set kind = 'diagnosis' where kind in ('запись', 'снимок');

select count(*) as total, count(*) filter (where source = 'notes') as from_notes from public.health_records;
