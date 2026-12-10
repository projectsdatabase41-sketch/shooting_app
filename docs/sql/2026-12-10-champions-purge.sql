-- ============================================================================
-- Серверная чистка удалённых финалов (отзыв 11, пункт 3).
--
-- Пометка `delete_at` уже скрывает запись из публичной выдачи, а владелец
-- видит её в своём списке и может снять пометку. Физически строка до сих пор
-- оставалась в таблице навсегда: база росла, а «удалённое» лежало рядом с
-- настоящими результатами.
--
-- Здесь: функция удаления просроченных строк и расписание pg_cron, если
-- расширение включено. Безопасно запускать повторно. Выполнять в SQL editor
-- ПУБЛИЧНОЙ базы (yirvom...) — той, где лежит finals_champions.
--
-- Срок: строку уносим не в момент истечения пометки, а через сутки после
-- него. Так у владельца остаётся окно «передумал» — комментарий в
-- 2026-11-25-champions-delete.sql обещает именно это.
-- ============================================================================

create or replace function finals_champions_purge() returns integer
language plpgsql
security definer
set search_path = public as $$
declare removed integer;
begin
  delete from finals_champions
   where delete_at is not null
     and delete_at < now() - interval '1 day';
  get diagnostics removed = row_count;
  return removed;
end $$;

-- Чистка не даёт доступа к чужим данным: она только убирает строки, у которых
-- владелец сам выставил срок и срок давно прошёл.
revoke all on function finals_champions_purge() from public;
grant execute on function finals_champions_purge() to authenticated;

-- ---------------------------------------------------------------------------
-- Расписание. Supabase: Database → Extensions → pg_cron, затем выполнить файл
-- ещё раз. Если расширения нет — функция остаётся и её можно звать вручную
-- (или из приложения раз в запуск), а здесь просто печатается подсказка.
-- ---------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('finals-champions-purge')
      where exists (select 1 from cron.job where jobname = 'finals-champions-purge');
    perform cron.schedule(
      'finals-champions-purge',
      '17 * * * *',                                  -- раз в час, минута 17
      $cron$select public.finals_champions_purge();$cron$
    );
    raise notice 'Чистка финалов поставлена в расписание: раз в час.';
  else
    raise notice 'pg_cron не включён: включите расширение pg_cron и выполните файл ещё раз. Пока чистку можно вызывать вручную: select finals_champions_purge();';
  end if;
exception when others then
  raise notice 'Расписание не поставлено (%): вызывайте select finals_champions_purge(); вручную', sqlerrm;
end $$;

-- Проверка: сколько строк ждёт чистки и сколько уже просрочено.
select count(*) filter (where delete_at is not null)                as marked,
       count(*) filter (where delete_at < now() - interval '1 day') as due_now,
       count(*) filter (where delete_at > now())                    as still_public
  from finals_champions;
