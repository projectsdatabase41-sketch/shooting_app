-- 19.12.2026: по плану Синего (слой 1 — структурные ограничения).
-- records/record_types приложением не читаются — блокируем запись, чтобы
-- внешний ИИ не мог «свалить» данные в неиспользуемую таблицу.
-- Ошибка прямо отсылает к nexus_ai_guide.
create or replace function public.nexus_block_records_writes() returns trigger
language plpgsql as $$
begin
  raise exception using
    errcode = 'P0001',
    message = 'records/record_types не используются приложением Nexus — не пиши сюда. Прочитай table_docs.nexus_ai_guide и используй inbox_items: заполни ai-поля и поставь status=''classified'' — триггер сам вставит в нужную таблицу.';
end $$;

drop trigger if exists nexus_block_records_writes on public.records;
create trigger nexus_block_records_writes
  before insert or update or delete on public.records
  for each row execute function public.nexus_block_records_writes();

drop trigger if exists nexus_block_record_types_writes on public.record_types;
create trigger nexus_block_record_types_writes
  before insert or update or delete on public.record_types
  for each row execute function public.nexus_block_records_writes();

-- Проверка: запись в records должна упасть с сообщением про nexus_ai_guide.
