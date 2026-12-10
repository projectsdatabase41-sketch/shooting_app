-- Публичные финалы: изготовка и калибр в табло.
--
-- Выполнить в ПУБЛИЧНОЙ базе мессенджера (проект yirvomezybprdlntxyas),
-- там же, где таблица finals_board. Читает любой, пишет ведущий.

alter table public.finals_board
  add column if not exists stance text not null default '';

alter table public.finals_board
  add column if not exists caliber text not null default '';

-- Публичное чтение остаётся прежним; новых политик не требуется, потому что
-- select-политика уже открыта на таблицу целиком.
select pg_notify('pgrst', 'reload schema');
