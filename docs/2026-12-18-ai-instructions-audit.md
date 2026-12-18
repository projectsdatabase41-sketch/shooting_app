# Аудит инструкций для ИИ в личной базе (18.12.2026)

## Что уже есть в базе

- `public.table_docs` — 67 записей. Из них по нашим темам: `health_inbox`, `inbox_files`, `inbox_items`, `inbox_targets`, `drive_folders` (описания таблиц и процесса инбокса), `result_metrics` (SQL-математика). Остальные — описания таблиц и `guide:*` (справочник по интерфейсу приложения).
- `public.ai_instructions` — 1 запись: `nutrition.calories` («Подсчёт калорий и КБЖУ по описанию еды», 860 симв.).
- `public.knowledge_documents` — пользовательские справочные документы (guide:*).
- SQL-математика: VIEW `v_finals_session_aggregates`, `v_finals_athlete_aggregates`, `v_finals_progress`, `v_training_exercise_aggregates`, `v_training_series_aggregates`, `v_training_progress`; RPC `rpc_finals_aggregate`, `rpc_training_aggregate`; `metric_definitions`. Инструкция — `table_docs.result_metrics`.

## Чего не хватало (причина ошибки Кимы)

Кими сделал разметку, но записал тренировки/питание в `records`/`record_types` (их приложение не читает), поставил 19 `inbox_items.status='applied'` без работы триггера (applied_table пустой), стоматологические записи — с русскими `discipline`/`kind` вместо ключей enum. Единой «стартовой» инструкции, которую видит внешний ИИ, не было.

## Что добавлено

`docs/sql/2026-12-18-ai-guide.sql` → применено в базе: **`table_docs.nexus_ai_guide`** (kind `rule`, 5185 символов) с правилами:
- не писать в `records`/`record_types` (приложение читает `nutrition_meals`, `nutrition_dishes`, `fitness_workouts`, `self_reports`, `health_plans`, `test_results`, `health_records`, `shot_note_templates`);
- правильный конвейер инбокса: заполнить `inbox_items` ai-поля → `status='classified'` → триггер `inbox_apply()` сам вставит в целевую таблицу (`inbox_targets` whitelist), выставит `applied_*`; ручной `applied` запрещён; при ошибке — `needs_review`/`error`;
- даты из заметки (не `now()`), обязательные поля;
- enum-ключи `discipline`/`kind`/`activity` (английские; русские значения не годятся); `vital` требует sys/dia/pulse;
- SQL-математика: вызывать готовые VIEW/RPC, `metric_definitions` — только метаданные, не исполнять SQL из jsonb.

Проверено: `select entry_key, kind, length(body) from table_docs where entry_key='nexus_ai_guide'` → `rule`, 5185.

## Не сделано

- Синему структуру таблиц не передавали; полный schema-дамп не выгружали. При необходимости: SQL `select ... from information_schema.columns` → файл → Siniy.
