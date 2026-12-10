# Синхронизация личных данных: структура (на ревью Синему)

Дата: 10.12.2026. Автор: рабочий агент. Владелец попросил синхронизацию для
медицинских данных, тренировок, питания и физических упражнений.

## Что уже сделано в приложении

- **Тренировки (стрельба)**: `SupabaseSyncService` пишет `training_sessions` и
  `shots` в личную базу пользователя (upsert по `id`, удаление каскадом,
  постраничная выгрузка). Этот контур работает и не меняется.
- **Медкарта**: `health_records` в личной базе (BYOS), см.
  `docs/sql/2026-12-09-health-records.sql`. Отправка/загрузка — только по
  действию пользователя, прямой REST с устройства, RLS «только владелец».
- **Питание и физупражнения**: пока только локальная SQLite
  (`nutrition_meals`, `nutrition_dishes`, `fitness_workouts`, `self_reports`),
  облака нет.
- **Принцип BYOS** (принят 09.12, см. дизайн здоровья §17): никакого нашего
  бэкенда; данные идут с устройства пользователя в его проект; ключи локальные;
  аналитика не видит медицинских значений.

## Предлагаемая структура таблиц (личный проект пользователя)

Общие правила для всех таблиц: `id text primary key` (клиентский uuid),
`owner_id uuid not null references auth.users(id) on delete cascade`,
`created_at`, `updated_at timestamptz not null default now()`,
`deleted_at timestamptz` (мягкое удаление), RLS owner-only
(`auth.uid() = owner_id`), `revoke all from anon`, `grant ... to authenticated`.

### 1. Медкарта — `health_records` (уже есть)
`id, owner_id, occurred_at, discipline, kind, title, note, source, icd10, sys,
dia, pulse, dose, frequency, days, created_at`
Добавить к общей схеме: `updated_at`, `deleted_at` (сейчас нет — синхронизация
по времени опирается на `occurred_at`, это неверно при правках).

### 2. Физупражнения — `fitness_workouts`
`id, owner_id, occurred_at timestamptz, activity text` (силовая/кардио/растяжка),
`duration_min int, exercise text, sets int, reps int, weight_kg numeric,
rpe numeric, note text, created_at, updated_at, deleted_at`

### 3. Питание — `nutrition_meals`
`id, owner_id, eaten_at timestamptz, meal_label text, kcal int,
protein numeric, fat numeric, carbs numeric, confidence numeric,
source text (ai/owner/dish), dish_id text, portion_g numeric, note text,
created_at, updated_at, deleted_at`

### 4. Справочник блюд — `nutrition_dishes`
`id, owner_id, name text, kcal_per100 int, protein_per100 numeric,
fat_per100 numeric, carbs_per100 numeric, default_portion_g numeric,
created_at, updated_at, deleted_at`

### 5. Самочувствие — `self_reports`
`id, owner_id, day date, mood smallint, energy smallint, sleep smallint,
stress smallint, pain smallint, appetite smallint, focus smallint,
note text, created_at, updated_at, deleted_at`
`unique (owner_id, day)` — одна запись в день, повторная перезаписывает.

### 6. Планы и тесты (по желанию)
`health_plans`: `id, owner_id, kind, started_on, target_on, target_text,
done int, note, created_at, updated_at, deleted_at`.
`test_results`: `id, owner_id, kind, value numeric, unit text, on_date date,
note, created_at, updated_at, deleted_at`.

Индексы: `(owner_id, <время> desc)` на каждую таблицу.

## Алгоритм синхронизации (предложение)

1. Локально у каждой строки: `cloud_id` (id в облаке), `dirty` (есть
   несинхронизированные правки), `updated_at`, `deleted_at`.
2. Push: выбираем `dirty = 1`, upsert в облако (`Prefer:
   resolution=merge-duplicates`), после успеха `dirty = 0`.
3. Pull: `updated_at > last_sync` (курсор на устройство), сравнение «последняя
   правка побеждает» по `updated_at`; при равенстве — облако не перезаписывает
   локальные `dirty` строки.
4. Удаление: `deleted_at = now()` в облаке; локально строка скрывается, но
   остаётся до подтверждения, как в заметках и тренировках.
5. Часы: разные устройства могут врать. Предлагаю хранить `updated_at` в UTC и
   при равенстве считать «облако главнее, кроме dirty». Альтернатива — серверный
   `updated_at default now()` и не клиентский: тогда правки с телефона с
   отстающими часами не «уезжают в прошлое».
6. Нет таблицы в проекте (404/PGRST205) — не падать, а показать «выполните SQL
   для этой таблицы» (как уже сделано для `health_records`).

## Что прошу проверить у Синего

1. Одна общая схема против пяти отдельных таблиц: не завести ли единый
   `records(owner_id, kind, data jsonb, updated_at)`, как в Tessera? Плюс:
   новые модули без DDL. Минус: нет индексов по полям и валидации.
2. Схема синхронизации: `dirty`-флаги и LWW по клиентскому `updated_at` — или
   серверный `rev` (триггер `updated_at = now()` на UPDATE)?
3. Слияние по `day` для `self_reports` (unique owner+day): что делать при
   конфликте двух устройств за один день?
4. Мягкое удаление: хранить `deleted_at` и чистить через сутки (как в
   чемпионах) — или сразу `delete` при подтверждённом удалении облачной копии?
5. Порядок внедрения: питание → физупражнения → планы/тесты, или иначе?
6. Риски 152-ФЗ по медицинским строкам в чужом (пользовательском) Supabase:
   достаточно ли текущей формулировки BYOS (нет прокси, всё на клиенте) или
   нужны ещё меры (шифрование на клиенте перед записью)?
