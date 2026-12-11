# Ревью Синего: отзывы 13 (график стабильности и записи)

Дата: 11.12.2026. Вопрос — исходники `score_graph_painter.dart`,
`exercise_history_detail_screen.dart`, `health_inbox.dart`,
`health_inbox_repository.dart`, `inbox_parser.dart`. Ответ по существу:

## 1. График стабильности

Оценка — не стабильность: 10.5 с разных сторон даёт «ровную» линию при реальном
разлёте. Расстояние до центра тоже плохо — включает постоянный снос СТП.

Предложение: радиальное отклонение от **локального СТП** (скользящее среднее по
окну 5 выстрелов), нормированное на калибр:

- `d_i = |p_i − μ_i|`, `u_i = d_i / (2·caliberRadiusMm)` — в «калибрах»;
- пороги: 0.8 — ровно, 1.2 — разлёт (рисовать пунктиром);
- пристрелку и лишние выстрелы исключать (`countingShots`), окно не должно
  пересекать границу серии.

Дан код: функция `stabilityCalibers(shots, face, {w = 5})` и
`StabilityGraphPainter` с осями, порогами и точками по выстрелам, по образцу
`ScoreGraphPainter`.

## 2. Модель «записей»

Таблица `records`: `parent_id` (треды), `kind` (note/task/log/thought/file),
`space` (shooting/health/nutrition/load/illness/plans/notes), `status`
(draft/queued/running/needs_review/done/failed/archived), `body_text`
(неизменяемый исходник), `transcript` + `transcript_lang` + `transcript_status`,
`audio_path`/`audio_ms`/`waveform` (JSON, не base64 в строке), `attachments`
(JSON со ссылками), `pinned`, `confidence`, `suggestion`, `created_at`,
`updated_at`, `server_updated_at`, `rev`, `deleted_at`, `dirty`.

Индексы: по `(space, status)`, `dirty`, `updated_at`, `parent_id` + FTS5 по
тексту и транскрипции.

Очередь разбора — отдельная таблица `parse_jobs` со статусами, `attempts`,
`next_at`, `parser_version` и `UNIQUE(record_id, parser_version)` — чтобы повтор
не плодил дубли.

Правило: ИИ отдаёт `{space, kind, payload, confidence, alt_space?}`; при
confidence < 0.6 или близкой альтернативе — `needs_review` с вопросом, без
автоприменения.

Синхронизация: LWW по `server_updated_at` (серверное время), tombstone 90 дней,
`rev` для оптимистичной проверки.

Три ошибки: LWW по локальным часам с жёстким удалением («воскрешение» строк);
аудио и waveform в base64 внутри строки (раздувает базу и трафик); разбор,
который мутирует запись напрямую (дубли при ретрае).
