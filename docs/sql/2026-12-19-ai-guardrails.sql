-- 19.12.2026: по плану Синего — сделать правила видимыми в схеме (COMMENT ON TABLE)
-- и добавить мониторинг нарушений (view v_ai_violations).
-- Применено в личной базе через SQL Editor.

comment on table public.records is
  'НЕ ИСПОЛЬЗУЕТСЯ приложением Nexus. НЕ ПИСАТЬ сюда. Данные читаются из nutrition_meals/fitness_workouts/health_records и др. Сначала прочитай table_docs.nexus_ai_guide.';
comment on table public.record_types is
  'НЕ ИСПОЛЬЗУЕТСЯ приложением Nexus (легаси). НЕ ПИСАТЬ. Сначала прочитай table_docs.nexus_ai_guide.';
comment on table public.inbox_items is
  'STOP: сначала прочитай table_docs.nexus_ai_guide. ИИ заполняет только ai-поля и ставит status=classified — дальше триггер inbox_apply() сам вставит в таблицу из inbox_targets. Ручной applied и прямая запись в целевые таблицы запрещены.';
comment on table public.inbox_targets is
  'Белый список целевых таблиц для inbox_items.target_table (select table_name from inbox_targets where active).';
comment on table public.metric_definitions is
  'Метаданные метрик: definition — только ссылка на разрешённый RPC/VIEW (jsonb), не исполняемый SQL. См. table_docs.result_metrics.';
comment on table public.inbox_files is
  'Файлы инбокса: ИИ заполняет только ai_title/ai_folder. Перенос файла — очередь drive_archive_queue и воркер, не ИИ.';
comment on table public.health_records is
  'Медкарта. discipline и kind — английские ключи enum (dentistry, diagnosis...), не русские слова. См. table_docs.nexus_ai_guide.';

create or replace view public.v_ai_violations
with (security_invoker = true) as
select 'inbox_applied_without_applied_table'::text as violation,
       i.id::text as ref_id, i.owner_id, i.updated_at as at
from public.inbox_items i
where i.status = 'applied' and i.applied_table is null
union all
select 'inbox_applied_unknown_table', i.id::text, i.owner_id, i.updated_at
from public.inbox_items i
where i.status = 'applied' and i.applied_table is not null
  and not exists (select 1 from public.inbox_targets t where t.table_name = i.applied_table)
union all
select 'inbox_classified_without_target', i.id::text, i.owner_id, i.updated_at
from public.inbox_items i
where i.status = 'classified' and coalesce(i.target_table, '') = ''
union all
select 'records_written_last_hour', r.id::text, r.owner_id, r.updated_at
from public.records r
where r.updated_at > now() - interval '1 hour';

grant select on public.v_ai_violations to authenticated, service_role;

-- Проверка: 0 строк — нарушений нет.
select violation, count(*) as n from public.v_ai_violations group by 1 order by 2 desc;
