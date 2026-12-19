# 19.12.2026. План Синего по SQL-математике и инструкциям для ИИ

Синему передана схема БД (`docs/db-schema-current.txt` — из PostgREST OpenAPI, 85 definitions) + аудит инструкций; затем ответы на его вопросы + `2026-12-18-data-distribution.sql` и `2026-12-18-result-metrics.sql`. Его ответ — план ниже.

## Часть 1. SQL-математика в приложение (принцип: паритет, не замена)

Локальная SQLite — источник истины, приложение офлайн-первое. Поэтому VIEW/RPC — эталон/для облачных отчётов, а не единственный источник.

- **Этап 0.** Аудит: где локально считаются sum/avg/max/min/прогресс (`lib/services/supabase_service.dart`, `personal_health_sync.dart`, экраны статистики/финалов).
- **Этап 1 (сразу полезно).** `lib/services/metrics_repository.dart`: чтение VIEW, вызов RPC, локальный расчёт для сверки. `test/metrics_parity_test.dart`: сравнить `v_finals_session_aggregates`, `v_finals_athlete_aggregates`, `v_training_exercise_aggregates`, `v_training_series_aggregates` с локальными формулами. Проверить: `coalesce(v,0)` в RPC (0, не null); `shoot_off` исключается в v_finals; `coalesce(counts,true)` в v_training; таймзона `created_at::date`; **`rpc_training_aggregate(p_exercise_id uuid)` vs `shots.exercise_id` string — проверить тип**; в `v_training_*` нет `owner_id` (RLS спасает для владельца, для readers добавить).
- **Этап 2.** Чтение VIEW (read-only) в отчётах при синхронизированных данных; локальный расчёт — fallback.
- **Этап 3.** RPC для фильтров по дате/спортсмену/упражнению; валидировать p_metric (sum|avg|max|min|count); использовать generated `distance_mm`.
- **Этап 4.** Наполнить `metric_definitions` 5–10 ключевыми метриками (definition: `{"type":"rpc","rpc_name":…,"params":…}` или `{"type":"view","view":…,"filters":…}`); резолвер в приложении — только разрешённые VIEW/RPC.
- **Этап 5.** Убирать локальный пересчёт только при синке + зелёных parity-тестах + fallback.

## Часть 2. Надёжная доставка правил внешним ИИ (слои)

1. **Структурные ограничения**: отдельная роль/токен для ИИ с урезанными грантами (только table_docs, inbox_*, метаданные, VIEW; запись — только ai-поля inbox_items/inbox_files); или guard-триггеры на records/record_types. RLS не спасает — внешние ИИ ходят от владельца.
2. **Правила видны в схеме**: `COMMENT ON TABLE` (PostgREST отдаёт комментарии в OpenAPI — плагин видит их в описании таблиц). Сделано: `2026-12-19-ai-guardrails.sql`.
3. **Короткий обязательный промпт** в ChatGPT/Kimi: 5–7 строк + полная инструкция в БД. `docs/ai/prompt_snippet.md`, полный текст `docs/ai/nexus_ai_guide.md` (версионируемый). Можно добавить скрипт синхронизации файла → table_docs.
4. **Мониторинг нарушений**: `v_ai_violations` (applied без applied_table; applied_table не из inbox_targets; classified без target_table; records, записанные за последний час). После сессии ИИ — 0 нарушений.
5. **Версионирование**: model в начале ответа указывает версию прочитанной инструкции.

## Сделано 19.12

- Применён `2026-12-19-ai-guardrails.sql`: COMMENT ON TABLE для `records`, `record_types`, `inbox_items`, `inbox_targets`, `metric_definitions`, `inbox_files`, `health_records`; создано `v_ai_violations` (security_invoker, grant authenticated/service_role).
- Проверка `v_ai_violations`: **16 строк `inbox_applied_unknown_table`** — это известные 16 applied-строк Кимы с `applied_table='records'` (records не входит в inbox_targets; легаси). Остальных нарушений нет.
- `docs/ai/nexus_ai_guide.md` (5153 симв.), `docs/ai/prompt_snippet.md`.
- `docs/db-schema-current.txt` — полная схема личной базы.

## Ещё не сделано

- `metrics_repository.dart` + parity-тесты (этап 1) — сервис готов (см. ниже), parity-тесты на реальных данных ещё нет.
- Отдельная роль/токен ИИ, guard-триггеры.
- Синхронизация файла инструкции в table_docs.

## Добавлено 19.12 (после плана)

- `lib/services/result_metrics_service.dart` — тонкий слой над VIEW/RPC (read-only):
  `finalsAggregate`, `trainingAggregate`, `finalsSessionAggregates`, `finalsProgress`,
  `trainingAggregates`, `trainingProgress`; использует `SupabaseAuthService.rest`,
  при отсутствии входа возвращает null/пусто.
- `test/result_metrics_service_test.dart` — 4 теста (пути RPC, параметры, разбор числа, VIEW-запросы, без входа) — passed; analyze — no issues.
- `rpc_training_aggregate('count')` проверен через REST на реальной базе: 200, 2600 (тип `exercise_id` подходит).
- GitHub-токен получен (см. `2026-12-18-keys-and-connections.md` — обновлено 19.12: `GITHUB_TOKEN` в credentials, scopes repo/workflow).
- **Guard-триггеры** (`2026-12-19-ai-guard-triggers.sql`): INSERT/UPDATE/DELETE в `records` и `record_types` блокируются исключением P0001 с текстом «records/record_types не используются… прочитай table_docs.nexus_ai_guide, используй inbox_items (status=classified)». Проверено через REST: запись в records → P0001, `records` по-прежнему 26.
- **Parity проверка** (PowerShell + service key, реальные данные): `shots` по exercise bbbf6214… — 60 выстрелов: sum=638.1, avg=10.635, max=10.9, min=10.3; `rpc_training_aggregate` по всем 5 метрикам и `v_training_exercise_aggregates` дают ровно те же значения (counted_shots=60).
