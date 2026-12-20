# Отзывы 28 (20.12.2026, 7 записей) — сделано

План: `docs/feedback-28-plan.md`.

## №1 «Поделиться новостью могу, но не в Нексусе, а во всех любых чатах»
`lib/screens/news_screen.dart`: кнопка «Поделиться» теперь открывает выбор:
- **«Поделиться в Nexus»** — шторка со списком чатов/групп мессенджера
  (`ChatMessagesRepository.listContacts()`), отправка сообщения «заголовок + ссылка»
  через `ChatSyncService.send(contactId, text)` (тот же путь, что обычная отправка
  в чате), снекбар «Новость отправлена в чат Nexus»;
- «Другие приложения…» — прежнее системное меню `SharePlus`.
Текст сообщения — `buildNewsShareText(title, link)` (тест).

## №2 `_SeriesShotsScreen`: мишень с пробоинами серии + статистика
Причина: `CustomPaint` без `child` имеет размер `Size.zero`, а `Column(crossAxisAlignment.start)`
даёт рыхлую ширину — мишень схлопывалась в ноль и не рисовалась.
- Общий виджет `SeriesTargetSummary` (`lib/widgets/series_shot_tiles.dart`):
  мишень 220 px (`SizedBox.expand` + `TargetPainter` с нумерованными пробоинами
  этой серии, зум под крайние пробоины) и статистика под ней: сумма, средний,
  лучший/худший, **СТП и смещение, кучность (средний радиус), поперечник, десятки**.
- Используется и в истории спортсмена (`exercise_history_detail_screen.dart`), и в
  тренерском просмотре серии (`coach_exercise_detail_screen.dart`, там раньше
  мишени не было вовсе).
- Старый `_SeriesShotsPainter` удалён.

## №3 Режим максимальной фокусировки — номер выстрела на чёрной области
`TargetViewModel.nextShotLabel` (`P{n}` в пристрелке, иначе номер среди зачётных) и
крупная надпись слева сверху в `FocusTrainingScreen` (ключ `focus-next-shot-label`),
видна когда выстрел можно ставить; после постановки/отмены номер пересчитывается.

## №4 `deepseek-flash: 401 User not found` (сборка 43d8348)
Причина: выбран режим «Свой ключ», но сохранённого ключа нет (стёрт прошлой
сборкой) — `apiKey` откатывался к встроенному ключу OpenRouter, а адрес API и
цепочка моделей оставались от DeepSeek (`api.deepseek.com`, `deepseek-flash`).
`AiSettings.useOwnKeyMode` теперь true только если режим `ownKey` И ключ сохранён;
без ключа эффективно работает бесплатный профиль (OpenRouter, встроенный ключ,
`defaultModels`). Тест в `ai_access_mode_test.dart`.

## №5 Полупрозрачность пробоин отменена; в лупе выстрелы скрыты
- `TargetPainter._drawShotCircle` — снова непрозрачная заливка и обычный номер
  (убраны `shotFillAlpha`, обводка цифры); пиксельный тест обновлён на непрозрачность.
- Лупа тренировки (`target_canvas.dart::_buildLoupe`): `TargetPainter` без выстрелов,
  без выбранного и без черновика — видны только кольца мишени и перекрестие.
- Лупа финала (`final_run_screen.dart::ShotPad._buildLoupe`): `ShotMarkerPainter(const [], …,
  lens: true)` — прежние отметки не рисуются, остаётся кольцо-кандидат.
- Вне лупы выстрелы отображаются как обычно (непрозрачные); после постановки
  выстрел сразу виден на мишени.

## №6 `PGRST205 Could not find the table public.miniapps` в настройках мини-приложений
`MiniAppsCloud.fetchCatalog` ловит отсутствие таблицы (`PGRST205` / «Could not find
the table» / «schema cache`) → пустой каталог и флаг `tableMissing` (без исключения,
без отчёта об ошибке). `MiniAppsCenterScreen` показывает карточку «Таблица
мини-приложений ещё не создана» с подсказкой выполнить `sql/miniapps.sql`; карточка
«в базе пока нет мини-приложений» при этом не дублируется. Тест
`miniapps_missing_table_test.dart`.

## №7 `_SingleShotScreen`: стрелка направления как в серии + часы
`SingleShotInfo` (`series_shot_tiles.dart`): вместо emoji-стрелки и градусов —
`Transform.rotate(Icons.north)` цвета `primary` (та же, что в `SeriesShotRow`) и
направление по часам `clockDirection` → «N ч»; и в плашке на мишени, и в строке
«Направление». Тест в `feedback28_screens_test.dart`.

## Проверка
`flutter analyze` по затронутым файлам — без error/warning.
Тесты: `feedback28_screens_test` (3), `miniapps_missing_table_test` (1),
`focus_training_test` (обновлён), `ai_access_mode_test` (+1), `ai_models_filter_test`
(обновлён), `target_painter_test` (обновлён), `target_loupe_test`,
`shot_pad_loupe_test`, `shot_pad_zoom_test`, `shot_pad_edit_marks_test`,
`miniapps_test` — проходят.
