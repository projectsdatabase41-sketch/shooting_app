# 18.12.2026. Ключи подключения (без самих ключей)

## Добавлено в `C:\Users\Admin\.dsh\.credentials.yaml` → `refs:`

- `SUPABASE_PERSONAL_URL` = личная база (`fiwpmxfonmyadatggtuj`)
- `SUPABASE_PERSONAL_SERVICE_KEY` = secret key личной базы (вкладка API keys, глаза/копирование)
- `SUPABASE_PUBLIC_URL` = публичная база (`yirvomezybprdlntxyas`)
- `SUPABASE_PUBLIC_ANON_KEY` = publishable key публичной базы
- `SUPABASE_PUBLIC_SERVICE_KEY` = secret key публичной базы

Уже были: `SUPABASE_URL` (личная), `SUPABASE_ANON_KEY` (publishable личной), `SUPABASE_SPACE_TOKEN`, `DEEPSEEK_API_KEY`, `OPENROUTER_API_KEY(_2)`.
Бэкап до правки: `.credentials.yaml.bak-before-supabase-refs`.

## Проверка (PowerShell `Invoke-WebRequest`)

Секретные ключи Supabase отклоняют браузерный User-Agent: `Forbidden use of secret API key in browser`.
С заголовком `User-Agent: NexusAdminCLI/1.0` и `apikey/Authorization: Bearer <secret>`:
- личная: `GET /rest/v1/nutrition_meals?select=id&limit=1` → 200;
- публичная: `GET /rest/v1/finals_publications?...` → 42703 (несуществующая колонка в запросе, т.е. авторизация прошла).
Значит service-ключи рабочие: можно ходить в PostgREST без браузера (SQL Editor — только для DDL/прямых запросов).

## GitHub — получено 19.12.2026

- `git credential fill` (Windows Credential Manager) вернул старый токен → API отвечает 401 Bad credentials.
- 18.12: создание classic PAT упёрлось в Confirm access (код по e-mail). 19.12 после подтверждения пользователем страница New Personal Access Token открылась; через accessibility-tree (cua) нажата «Generate token».
- Создан classic token (scopes `repo`, `workflow`), сохранён в `.credentials.yaml` → `refs.GITHUB_TOKEN`. Проверено: `GET /user` → `projectsdatabase41-sketch`; `GET .../actions/runs` → 200, `X-OAuth-Scopes: repo, workflow`.
- ВАЖНО: token показан GitHub один раз; если он потерян — пересоздать.

## Не сделано

- SQL-математика в приложении; консультация Синего; правка инструкций (кроме `nexus_ai_guide`).
