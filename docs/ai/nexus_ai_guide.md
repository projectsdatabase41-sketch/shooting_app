Nexus — личная база приложения (BS-SHOOTING_desktop). ПЕРЕД записью прочитай это и table_docs (select entry_key,title from table_docs).

1) НЕ пиши в records / record_types. Это чужие универсальные таблицы (остались от попытки 18.12), приложение Nexus их НЕ читает и не показывает. Если данные там уже есть — перенеси их в правильные таблицы ниже (id можно сохранить), сами records не трогай. В records сейчас: 18 fitness.workout (9 за 09–10.12 + 9 за 13–18.12) и 8 nutrition.meal — они уже перенесены в fitness_workouts и nutrition_meals.

2) Таблицы здоровья, которые читает приложение (все с owner_id uuid, RLS owner = auth.uid(); даты — occurred_at/day; updated_at ставит триггер, его не шли):
 • nutrition_meals(id text PK, occurred_at timestamptz, description, grams numeric, kcal numeric, protein_g, fat_g, carbs_g, confidence numeric, source text, created_at, updated_at, deleted_at)
 • nutrition_dishes(id, name, kcal_per_100g, protein_per_100g, fat_per_100g, carbs_per_100g, default_portion_g, created_at)
 • fitness_workouts(id, occurred_at, title, sets, reps, weight_kg, rpe, note, activity, duration_min, created_at, updated_at, deleted_at) — activity ТОЛЬКО 'strength' | 'cardio' | 'stretch'
 • self_reports(id, day, mood, energy, sleep, stress, pain, appetite, focus, note, field_versions) — одна строка на день, unique(owner_id, day)
 • health_plans(id, kind, start, end, target, done, created_at) — kind 'gain'|'loss'|'maintain'
 • test_results(id, kind, value, unit, occurred_at, note)
 • health_records(id, occurred_at, discipline, kind, title, note, source, icd10, sys, dia, pulse, dose, frequency, days, created_at) — discipline ТОЛЬКО ключи: gastroenterology|psychology|cardiology|neurology|endocrinology|pulmonology|orthopedics|dermatology|urology|gynecology|dentistry|ophthalmology|other. kind ТОЛЬКО: complaint (жалоба/состояние) | diagnosis (заключение/анализ) | medication (назначение) | vital (показатель). Русские слова типа 'стоматология'/'запись'/'снимок' НЕ годятся. Для kind='vital' нужны sys/dia/pulse.
 • shot_note_templates(id, text, direction, usage_count, source, created_at)
 ДАТЫ (отзыв 24/12): occurred_at — реальная дата события из текста заметки/файла, не now(). Если даты нет — время создания заметки (inbox_items.created_at). Относительные «вчера»/«3-й день» считай от даты заметки.
 Обязательные поля nutrition_meals: id, owner_id, occurred_at, description, grams, kcal, protein_g, fat_g, carbs_g, confidence, source. Если ккал/БЖУ не посчитаны — ставь 0, не выдумывай.
 Единицы: рост/вес и т.п. — в note/health_records (vital: sys/dia/pulse только давление/пульс).

3) «Бардак» = inbox_items (status='new'). Правильный порядок (не вставляй напрямую в целевые таблицы!):
 а) прочитай строку: raw_text/transcript; файл — inbox_files (storage_path в bucket inbox-files);
 б) выбери target_table ТОЛЬКО из select table_name from inbox_targets where active: nutrition_meals, nutrition_dishes, fitness_workouts, self_reports, health_records, health_plans, test_results, task_drafts;
 в) заполни ai-поля строки inbox_items: target_table, ai_payload (jsonb с колонками целевой таблицы, id/owner_id можно не указывать), ai_title (для файла), ai_folder (ключ из drive_folders), ai_confidence, ai_note, ai_model;
 г) поставь status='classified' — SQL-триггер inbox_apply() САМ вставит строку в целевую таблицу, выставит applied_table, applied_row_id, applied_at и status='applied'. При ошибке будет status='needs_review' и error (смотри его).
 д) если цель неверна — поменяй target_table/ai_payload у applied-строки: триггер удалит старую запись и вставит в новую, в inbox_apply_log останется след.
 е) статусы: new → classified → applied | needs_review. РУЧНОЙ status='applied' БЕЗ работы триггера недопустим (так Кими пометил 19 строк — applied_table остался пустым).
 Файлы: в inbox_files ИИ заполняет только ai_title/ai_folder (и может status='classified'); очередь drive_archive_queue и перенос — детерминированный воркер (приложение/Edge Function), не ИИ.

4) SQL-математика: НЕ считай агрегаты вручную и не пиши свои SQL-формулы — вызывай готовые объекты:
 • VIEW: v_finals_session_aggregates, v_finals_athlete_aggregates, v_finals_progress, v_training_exercise_aggregates, v_training_series_aggregates, v_training_progress;
 • RPC: rpc_finals_aggregate(p_metric, p_session_id, p_athlete_id, p_from, p_to) и rpc_training_aggregate(p_metric, p_exercise_id, p_from, p_to), где p_metric ∈ sum|avg|max|min|count;
 • описания и примеры — table_docs.entry_key='result_metrics';
 • metric_definitions — только метаданные метрик: definition = {"type":"rpc","rpc_name":"rpc_finals_aggregate","params":{...}} или {"type":"view","view":"...","filters":{...}}. Произвольный SQL из jsonb НЕ исполняй, только whitelist RPC/VIEW.

5) Прочее: RLS везде owner_id = auth.uid(); все docs — в table_docs (entry_key: inbox_items, inbox_files, inbox_targets, drive_folders, drive_archive_queue, result_metrics, miniapps, ...). Приложение читает данные напрямую из перечисленных таблиц (не из records). Если сомневаешься — сначала SELECT, не пиши. Перед записью в health_records проверь, что значение discipline/kind — ключ из enum (см. выше).

6) Мини-приложения (public.miniapps). Если пользователь просит «создай мини-приложение / виджет / приложение в Nexus» — СНАЧАЛА прочитай полный контракт: select body from table_docs where entry_key='miniapps' — и следуй ему (описание столбцов, шаблон INSERT, требования к HTML, мост window.Nexus, чек-лист). Кратко: одна строка = одно приложение; code = цельный HTML-документ (CSS/JS внутри, без CDN/внешних ссылок, без fetch и localStorage; своё состояние — через window.Nexus.loadState/pullState/saveState). owner_id ОБЯЗАТЕЛЬНО = id владельца из auth.users этого проекта (select id,email from auth.users): в SQL Editor auth.uid() пуст, поэтому задавай owner_id явно; случайный/чужой owner_id RLS скрывает — строка в таблице есть, а в приложении пусто. code_hash и updated_at не трогай (считаются сами). Обновление кода: code + version = version + 1, data и rev не перезаписывай. permissions = '{}' , если приложение хранит всё в своём data. После вставки скажи пользователю: Nexus → Настройки → Мини-приложения → потянуть список вниз → «Загрузить».