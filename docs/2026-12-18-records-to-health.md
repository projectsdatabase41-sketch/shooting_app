# 18.12.2026. Разбор «бардака» Кимы: records → таблицы здоровья

## Что было

Кими (плагин Supabase) разобрал `inbox_items` (20 записей: 20 текстов + 7 файлов) и записал результат в **универсальную** таблицу `public.records` (type_key = `fitness.workout` / `nutrition.meal`), плюс `record_types` (2 типа). Часть записей легла в `health_records` (3 стоматологические).

Приложение Nexus эти `records` не читает. Модуль «Здоровье» синхронизируется через `PersonalHealthSync` с таблицами:

- `nutrition_meals` — было **0** записей (8 записей Кими — только в records);
- `fitness_workouts` — было **2** (за 11.12: «отжимания медленно», «наклоны»), 18 записей в records не видны;
- `health_records` — 3 записи Кими (ок, видны);
- `self_reports` — 0.

`inbox_items` после Кими: 19 `applied` (16 с `target_table='records'`, 3 с `target_table='health_records'`), 1 `new`; `applied_table` у всех NULL, `applied_row_id` пуст — Кими просто поставил статус, не связав строки.

## Что сделано

`docs/sql/2026-12-18-records-to-health.sql` — перенос в таблицы приложения, `id = records.id` (идемпотентно, on conflict do nothing). Применено в личной базе:

- `nutrition_meals` **8** (occurred_at, description, grams; kcal/БЖУ пока 0 — ChatGPT их не считал; source = manual; confidence 0);
- `fitness_workouts` **20** = 2 старых + **18** из records (9 старых записей 9–10.12 + 9 Кими 13–18.12);
  - `exercise` → `title`; sets/reps/weight_kg из data (пустые → 0), note из data;
  - `activity`: «растяжка/наклоны/вис/мельница» → `stretch`, остальные → `strength`; `duration_min` NULL;
- `records` не тронуты (26 строк); `health_records` — 3 (без изменений).

Проверка: `meals=8, workouts=20, records=26`; новые тренировки 13–18.12 читаются из `fitness_workouts` (13.12 — 4 записи: жим полусидя, бицепс, наклоны сидя, наклоны стоя; 15.12 — 2; 16/17/18.12 — по 1), даты, sets/reps/weight и activity на месте.

## Что осталось

- В приложении нажать синхронизацию (Здоровье → Питание / Нагрузка), чтобы `PersonalHealthSync.pull` забрал строки в локальную БД.
- Старые 7 заметок о здоровье (МРТ, анализы и т. п., тег «здоровье») **перенесены** в `health_records` (18.12 вечер, `docs/sql/2026-12-18-notes-to-health.sql`): 3 строки Кими + 7 = 10; даты из `notes.created_at`, source='notes'. Строки Кими нормализованы: discipline='dentistry', kind 'запись'/'снимок' → 'diagnosis'.
- Ккал/БЖУ у 8 приёмов пищи = 0; ChatGPT предлагал посчитать ориентировочно.
- `inbox_items.applied_table` пуст у 19 applied — статус стоит, привязка к строкам не заполнена (не мешает статусу «разобрано»).
