# SQL-вычисления в таблицах результатов (план Синего)

Решения 18.12.2026: числовые агрегаты по результатам (суммы, средние, максимумы, линии прогресса, фильтры) считает SQL, а не ИИ. База — личная Supabase (`fiwpmxfonmyadatggtuj`). Применено `docs/sql/2026-12-18-result-metrics.sql`.

## Что сделано

- **Generated-колонки** `distance_mm` (расстояние от центра мишени, мм, stored) в `finals_shots` и `shots` — используются в SELECT и индексах.
- **VIEW (агрегаты, security_invoker = true → RLS базовых таблиц применяется):**
  - `v_finals_session_aggregates` — по финалу: `shots_count`, `total_score`, `avg_score`, `max_score`, `min_score`, `avg_distance_mm`, `first_shot_index`, `last_shot_index`;
  - `v_finals_athlete_aggregates` — то же по спортсмену в финале (+ `athlete_name`);
  - `v_finals_progress` — линия прогресса: `shot_index`, `score`, `running_total`, `running_avg`, `running_max`, `ordinal` (оконные функции);
  - `v_training_exercise_aggregates`, `v_training_series_aggregates` — по тренировке (`exercise_id`) и серии (`series_no`): `counted_shots`, `total_score`, `avg_score`, `max_score`, `min_score`, `avg_distance_mm`;
  - `v_training_progress` — накопительные сумма/среднее по выстрелам тренировки.
- **RPC (stable, security invoker, белый список метрик):**
  - `rpc_finals_aggregate(p_metric, p_session_id, p_athlete_id, p_from, p_to) returns numeric` — `p_metric ∈ sum|avg|max|min|count` по `score` (только зачётные выстрелы);
  - `rpc_training_aggregate(p_metric, p_exercise_id, p_from, p_to) returns numeric` — по `final_score` (только `counts=true`).
- **`metric_definitions`** (owner_id, metric_key, label, definition jsonb) — описания метрик со ссылкой на разрешённый RPC/VIEW; произвольный SQL из jsonb не исполняется.
- Индексы под фильтры/агрегаты; инструкция для ИИ в `table_docs` (`result_metrics`) — какие VIEW/RPC вызывать вместо ручного счёта.

## Проверка (smoke-тест в SQL Editor, временные строки потом удалены)

Тестовый финал `metrics-smoke-test` с тремя зачётными выстрелами: scores 10.0 / 9.0 / 8.0, координаты (3,4), (0,0), (6,8).
- `v_finals_session_aggregates`: `shots_count=3`, `total_score=27`, `avg_score=9`, `max_score=10`, `min_score=8`, `avg_distance_mm=5`;
- `rpc_finals_aggregate('avg', …)=9`, `rpc_finals_aggregate('sum', …)=27`;
- `v_finals_progress` → `running_total` = `10,19,27`;
- generated `distance_mm` у первого выстрела = 5.
После теста строки удалены (`left=0`). Проверка применения: 6 VIEW, 2 RPC, `metric_definitions` — на месте.

## Не сделано (на будущее)

- В приложении эти VIEW/RPC пока не используются (графики/статистика приложения по-прежнему считаются локально); слой доступен ИИ и для RPC-вызовов.
- Материализованные представления не вводились: для живых данных (обновление после каждого выстрела) обычные VIEW + индексы предпочтительнее; можно добавить позже для месячных итогов.
