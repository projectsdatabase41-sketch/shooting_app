# Контракты «Читателей»: доступ к базе спортсмена

Дата: 13.12.2026. Решения владельца учтены:
- **Два уровня скрытия.** Алгоритм — границы и достоверность; ИИ — подача.
- **Лучше пусть ИИ скажет как есть, чем упоминать скрытую часть.** Никаких
  «часть данных скрыта»: ИИ просто не пересказывает то, что владелец закрыл, и
  не делает вид, что данных не существует.
- **Ключ = URL + временный токен**, пускающий только к разрешённым данным.
- Врачу — вся медкарта, остальное по контракту. Финалы публичны: результаты
  соревнований не скрываются.

## 1. Термины

| Термин | Значение |
|---|---|
| Владелец | спортсмен, у него личная база (BYOS) |
| Читатель | тренер, врач, второй тренер, помощник |
| Контракт | скоуп доступа + текст инструкции для ИИ читателя |
| Токен | `nxs_r_…`, capability только на чтение; в базе хранится его хеш |

## 2. Граница уровней

**Уровень 1 — алгоритм (обязателен, не обсуждается).**
1. Граница: прямые `select` к таблицам для `anon` закрыты; читатель ходит только
   через функцию с токеном. За пределами скоупа данных не существует.
2. Достоверность: алгоритм не агрегирует, не пересчитывает и не выбрасывает
   строки «по смыслу». Числа приходят как в базе.
3. Пометки: чувствительное не вырезается молча, а помечается
   (`sensitive: ["private"]`, `["profanity"]`), чтобы ИИ знал, что загладить.

**Уровень 2 — ИИ.** Структурирует ответ, выбирает формулировки, заглаживает
помеченное. Если не справился — отвечает тем, что безопасно, без упоминания
скрытого.

## 3. Схема (в базе владельца)

```sql
create table if not exists readers (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('coach','doctor','other')),
  label text not null,
  token_hash text not null unique,       -- sha256 от nxs_r_…
  expires_at timestamptz not null,
  revoked_at timestamptz,
  rate_limit int not null default 120,   -- запросов в час
  created_at timestamptz not null default now()
);

create table if not exists contracts (
  id uuid primary key default gen_random_uuid(),
  reader_id uuid not null references readers(id) on delete cascade,
  space text not null,                   -- shooting | health | notes
  tables text[] not null,                -- разрешённые таблицы
  columns jsonb not null default '{}',   -- {"sessions": ["id","started_at","shots"]}
  period_days int not null default 90,
  redaction jsonb not null default '{}', -- {"profanity": "mask", "fields": ["note"]}
  instructions text not null default '', -- свободный текст для ИИ читателя
  created_at timestamptz not null default now()
);

create table if not exists reader_audit (
  id bigserial primary key,
  reader_id uuid not null references readers(id) on delete cascade,
  at timestamptz not null default now(),
  method text not null,
  space text,
  rows int default 0,
  ok boolean not null default true
);
```

## 4. Токен и URL

```
GET https://<проект>.supabase.co/rest/v1/rpc/reader_data?token=nxs_r_…
    &space=shooting&since=2026-11-01
```

- токен только на чтение, срок и лимит — в `readers`;
- в базе лежит `sha256(token)`, сам токен владелец видит один раз;
- отзыв — `revoked_at = now()`, действует сразу;
- каждый вызов пишет строку в `reader_audit`.

## 5. Ответ функции

```json
{
  "schema": "nexus-reader/1",
  "contract": { "reader": "Тренер Сергей", "kind": "coach", "space": "shooting",
                "instructions": "кучность считай по СТП, тон спокойный" },
  "period": { "from": "2026-11-01", "to": "2026-12-13" },
  "tables": { "sessions": [ ... ], "series": [ ... ], "finals": [ ... ] },
  "sensitive": { "sessions[3].note": ["profanity"] },
  "limits": { "rows": 400, "truncated": false }
}
```

`reader_manifest(token)` — то же без данных: скоуп, срок, инструкция. Его ИИ
читателя запрашивает первым.

## 6. Скоупы по умолчанию

| Читатель | space | Что видит |
|---|---|---|
| Тренер | `shooting` | упражнения, тренировки, серии, статистика |
| Тренер | `finals` | все финалы как соревнования (результаты публичны) |
| Врач | `health` | вся медкарта, самочувствие, питание, нагрузка |
| Второй тренер | `finals` | только финалы своей команды |
| Любой | `notes` | **не отдаётся** без отдельного флага |

## 7. Правила для ИИ читателя (шаблон `instructions`)

```
Ты — ассистент тренера. Данные приходят уже ограниченными по доступу.
1. Не пересказывай поля, помеченные sensitive.
2. Не выдумывай пропущенное и не сообщай, что что-то скрыто.
3. Числа не пересчитывай, ссылайся на них как есть.
4. Если данных не хватает для ответа — скажи, каких именно.
```

## 8. Что остаётся жёстким

Отзыв токена, срок, скоуп, отсутствие записи, журнал чтения, лимит запросов.
Ошибка алгоритма = недоступность (терпимо), ошибка доступа = утечка
(недопустимо).

## 9. Этапы внедрения

1. SQL выше + функции `reader_manifest`, `reader_data`, `reader_revoke`.
2. Экран приложения «Доступ читателям»: создать, срок, скоуп, отозвать, журнал.
3. OpenAPI-конспект на три метода для браузерных ИИ (см.
   `docs/ai-plugin-2026-12-13.md`).
4. Проверка сценария: тренер в своём чате спрашивает «как кучность за месяц».
