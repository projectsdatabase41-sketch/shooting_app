-- Доступ к таблицам ассистента (notes, qwen_ops_memory, search_log)
-- после переезда из проекта ejlfvmxasnjdilbkrsmi в fiwpmxfonmyadatggtuj.
--
-- ЗАЧЕМ. В старом проекте эти таблицы были намеренно открыты: ИИ и
-- автоматика писали в них обычным (anon) ключом. При переезде данные
-- приехали, а вот открытость — нет: RLS на всех трёх включён, а
-- политик ноль. Права на таблицы (GRANT) при этом на месте — упирается
-- всё именно в RLS.
--
-- Чем это плохо на практике: обновлятель эмбеддингов не падает с
-- ошибкой, а получает пустой ответ, говорит «Таблица пустая — скип» и
-- уходит. Workflow зелёный, эмбеддингов нет. Видно это только по самой
-- базе: в qwen_ops_memory 40 строк и ни одного эмбеддинга.
--
-- ЭТОТ ФАЙЛ НУЖЕН НЕ ВСЕГДА. Если в секрет SUPABASE_KEY_MY положить
-- service_role ключ нового проекта, он обходит RLS, и ничего открывать
-- не надо — это надёжнее, потому что теперь в той же базе лежат ваши
-- тренировки. Файл — для второго пути: вернуть таблицам ассистента
-- прежнюю открытость и работать обычным ключом.
--
-- Идемпотентно: повторный прогон просто пересоздаёт политики.


-- ------------------------------------------------------------
-- 1. Чтение и запись обычным ключом
-- ------------------------------------------------------------
-- Отдельные политики на select/insert/update, а не одна на all —
-- ради того, чего здесь НЕТ: политики на delete. Удаление в этой
-- памяти двухступенчатое, через status, а физическое запрещено.

alter table notes            enable row level security;
alter table qwen_ops_memory  enable row level security;
alter table search_log       enable row level security;

do $$
declare
  t text;
begin
  foreach t in array array['notes','qwen_ops_memory'] loop
    execute format('drop policy if exists %I on %I', t || '_read',   t);
    execute format('drop policy if exists %I on %I', t || '_insert', t);
    execute format('drop policy if exists %I on %I', t || '_update', t);

    execute format(
      'create policy %I on %I for select to anon, authenticated using (true)',
      t || '_read', t);
    execute format(
      'create policy %I on %I for insert to anon, authenticated with check (true)',
      t || '_insert', t);
    execute format(
      'create policy %I on %I for update to anon, authenticated using (true) with check (true)',
      t || '_update', t);
  end loop;
end $$;

-- search_log — журнал: пишется всегда, читается редко. Правки ему не нужны.
drop policy if exists search_log_read on search_log;
drop policy if exists search_log_insert on search_log;
create policy search_log_read   on search_log for select to anon, authenticated using (true);
create policy search_log_insert on search_log for insert to anon, authenticated with check (true);


-- ------------------------------------------------------------
-- 2. Запрет физического удаления
-- ------------------------------------------------------------
-- В старой базе удаление было закрыто на уровне прав. Здесь GRANT
-- приехал полным — то есть запрет потерялся. Возвращаем: без политики
-- на delete строку и так не удалить, но снятый GRANT — вторая стена,
-- и она переживёт случайно добавленную политику «for all».
--
-- service_role это не ограничивает: он обходит и права, и RLS.
revoke delete, truncate on notes           from anon, authenticated;
revoke delete, truncate on qwen_ops_memory from anon, authenticated;
revoke delete, truncate on search_log      from anon, authenticated;


-- ------------------------------------------------------------
-- 3. Проверка
-- ------------------------------------------------------------
-- Должно быть: notes 3, qwen_ops_memory 3, search_log 2.
select tablename, count(*) as политик
from pg_policies
where schemaname = 'public'
  and tablename in ('notes','qwen_ops_memory','search_log')
group by tablename order by tablename;

notify pgrst, 'reload schema';
