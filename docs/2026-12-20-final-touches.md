# 20.12.2026. Финальные доделки

## metric_definitions — заполнено 12 метрик (REST, service key)

`finals.avg_score, finals.max_score, finals.total_score, finals.shots_count, finals.progress, finals.session_aggregates, training.avg_score, training.max_score, training.total_score, training.count, training.progress, training.exercise_aggregates`.

Формат: `{"type":"rpc","rpc_name":"rpc_finals_aggregate","params":{"p_metric":"avg"}}` (или `rpc_training_aggregate`) для скалярных; `{"type":"view","view":"v_finals_progress","field":"running_total","order":"shot_index"}` для view-метрик. Владелец — 55c458c6-…, `on_conflict=owner_id,metric_key`, повторный запуск идемпотентен.

## v_ai_violations — 0

16 легаси-applied строк Кимы (`applied_table='records'`, applied_row_id пуст) переклассифицированы по тексту:
- `fitness_workouts` — 6 (отжимания/растяжка/вис/зарядка/жим/бицепс);
- `nutrition_meals` — 10 (еда, коктейли, 3 фото IMG_…).
Проверено: `GET v_ai_violations` → 0 строк (records за последний час и т.п. тоже нет).

## Скрипты

- `tools/sync_ai_guide.ps1` — синхронизирует `docs/ai/nexus_ai_guide.md` → `table_docs.nexus_ai_guide` (PATCH через личную базу). Запущен: body=5153 симв. = длине файла.
- `tools/parity_check.ps1` — повторяемая parity-проверка: первый exercise со shots → raw sum/avg/max/min/count vs `rpc_training_aggregate` vs `v_training_exercise_aggregates`. Вывод: `PARITY OK` (60 выстрелов, 638.1/10.635/10.9/10.3/60).

## Ещё осталось

- SQL-метрики в основных экранах: **встроено** — карточка `SqlMetricsCard` добавлена на экран «Статистика» (перед графиками; запрос только по нажатию, без входа показывает сообщение и не трогает локальную статистику). Плюс плитка в «Диагностике».
- Опционально: отдельная урезанная роль для ИИ (сейчас — guard-триггеры + комментарии + инструкция).
- Проверка на телефоне; 12 метрик ккал/БЖУ — оценки.
