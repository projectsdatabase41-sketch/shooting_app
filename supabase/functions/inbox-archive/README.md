# inbox-archive — серверный воркер очереди Google Диска

Второй исполнитель очереди `drive_archive_queue` (первый — телефонное приложение, `InboxArchiveWorker`). Работает, когда телефон выключен/не в сети — по зашифрованному резерву ключей Google Диска в базе (`integration_secrets`, см. `docs/sql/2026-12-18-integration-secrets.sql`).

Что делает: берёт `pending/failed` строки с `destination='drive'`, у которых `next_retry_at <= now()`; читает ключи владельца через `get_integration_secret_service` (только service_role); скачивает файл из Supabase Storage `inbox-files`; загружает его на Google Диск через мост Apps Script (`ensurePath` по `folder_path`, `put` с `file_name`); патчит `drive_archive_queue` и `inbox_files` (`archived`, `drive_file_id`, `drive_url`, `archived_at`); удаляет объект Storage. Ошибка → `failed`, `attempts`, `next_retry_at` (backoff до 60 мин), `last_error`. Файлы с `destination='device'` (Диск не подключён) обрабатывает телефон — серверный воркер их не трогает.

## Деплой

```powershell
# из корня репозитория, один раз (нужен access token Supabase CLI / вход)
supabase functions deploy inbox-archive --project-ref fiwpmxfonmyadatggtuj --no-verify-jwt

# свой секрет для вызова по расписанию
supabase secrets set CRON_SECRET=<длинная-случайная-строка> --project-ref fiwpmxfonmyadatggtuj
```

`SUPABASE_URL` и `SUPABASE_SERVICE_ROLE_KEY` Edge Function получает автоматически.
Ключ Google Диска в функции не хранится — она читает зашифрованный резерв владельца из базы.

## Вызов по расписанию

Вариант 1 — `pg_cron` + `pg_net` (в SQL Editor личной базы, подставьте свои значения):

```sql
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule('nexus-inbox-archive', '*/3 * * * *', $$
  select net.http_post(
    url := 'https://<project-ref>.supabase.co/functions/v1/inbox-archive',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-secret', '<CRON_SECRET>'),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000
  );
$$);
```

**Важно:** у `pg_net` таймаут по умолчанию 5000 мс — первый (холодный) запуск Edge Function не укладывается, `net._http_response` показывает `Timeout of 5000 ms reached`, статус `NULL`. Поэтому в задаче указан `timeout_milliseconds := 30000`. Проверка: `select status_code, timed_out, error_msg from net._http_response order by created desc limit 3;` (ждём `status_code = 200`), история задания — `cron.job_run_details` joined to `cron.job` по `jobid` (колонки `jobname` в `job_run_details` нет).

**Фактически сделано (18.12.2026):** функция `inbox-archive` задеплоена через Supabase Dashboard (Edge Functions → Editor) в личный проект `fiwpmxfonmyadatggtuj`; секрет `CRON_SECRET` добавлен в Edge Function Secrets; ручной вызов `POST .../functions/v1/inbox-archive` с заголовками `apikey`, `Authorization: Bearer <publishable key>`, `x-cron-secret` вернул `200 {"ok":true,"processed":0,"checked":0}`; в личной базе создана задача `pg_cron` `nexus-inbox-archive` с расписанием `*/3 * * * *`, `timeout_milliseconds := 30000`, первый запуск — `succeeded`.

**Проверено в 12:36–12:38 (18.12.2026):** планировщик вызвал функцию сам — `net._http_response`: последний `status_code = 200`, `timed_out = false`, `error_msg = NULL`, успешных ответов уже 2; в команде `cron.job` есть `timeout_milliseconds := 30000`. До добавления таймаута (5 с по умолчанию) запросы падали в `Timeout of 5000 ms reached` — холодный старт функции дольше 5 с.

Вариант 2 — внешний планировщик (cron-job.org, GitHub Actions и т. п.): POST на `https://<project-ref>.supabase.co/functions/v1/inbox-archive` с заголовком `x-cron-secret: <CRON_SECRET>` каждые 3 минуты.

## Ручной вызов

```powershell
curl -X POST "https://fiwpmxfonmyadatggtuj.supabase.co/functions/v1/inbox-archive" `
  -H "x-cron-secret: <CRON_SECRET>" -H "Content-Type: application/json" -d "{}"
```

Ответ: `{"ok":true,"processed":N,"checked":M}`.

Примечание: без `CRON_SECRET` функция отвечает на любой вызов (не рекомендуется для продакшена); с `CRON_SECRET` — только с верным заголовком (или с service-role Bearer-токеном).
