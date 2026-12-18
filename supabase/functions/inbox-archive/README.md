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
    body := '{}'::jsonb
  );
$$);
```

Вариант 2 — внешний планировщик (cron-job.org, GitHub Actions и т. п.): POST на `https://<project-ref>.supabase.co/functions/v1/inbox-archive` с заголовком `x-cron-secret: <CRON_SECRET>` каждые 3 минуты.

## Ручной вызов

```powershell
curl -X POST "https://fiwpmxfonmyadatggtuj.supabase.co/functions/v1/inbox-archive" `
  -H "x-cron-secret: <CRON_SECRET>" -H "Content-Type: application/json" -d "{}"
```

Ответ: `{"ok":true,"processed":N,"checked":M}`.

Примечание: без `CRON_SECRET` функция отвечает на любой вызов (не рекомендуется для продакшена); с `CRON_SECRET` — только с верным заголовком (или с service-role Bearer-токеном).
