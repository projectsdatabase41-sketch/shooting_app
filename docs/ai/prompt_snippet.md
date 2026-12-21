Перед любой записью в базу Nexus (Supabase):
1) прочитай `select body from table_docs where entry_key='nexus_ai_guide'`;
2) НЕ пиши в `records` и `record_types` — приложение их не читает;
3) срочные заметки: заполни ai-поля `inbox_items` и поставь `status='classified'` — дальше триггер `inbox_apply()` сам вставит в таблицу из `inbox_targets`; ручной `status='applied'` запрещён;
4) даты — из заметки (`occurred_at`), не now(); enum-ключи английские;
5) агрегаты — через готовые VIEW/RPC (`table_docs.result_metrics`), не считай вручную; SQL из jsonb `metric_definitions` не исполняй;
6) мини-приложение (просьба «создай мини-приложение …»): прочитай `table_docs.miniapps` и следуй контракту — одна строка в `public.miniapps`, `code` = цельный HTML без прямых внешних ресурсов и `window.fetch`, данные через `window.Nexus`; интернет (`Nexus.fetch`), фото/файлы (`pickImage/pickFile`), датчики (`motion`), микрофон (`startRecording/stopRecording/transcribe`) и временный Storage (`uploadFile`) — только если они перечислены в `permissions` строки; `owner_id` = id владельца из `auth.users` (в SQL Editor `auth.uid()` пуст — задавай явно, чужой `owner_id` RLS скрывает), `code_hash`/`updated_at` не трогай.
