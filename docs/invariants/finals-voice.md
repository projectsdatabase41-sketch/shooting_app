# Инварианты: озвучивание финалов

Код: `lib/features/finals/logic/announcer.dart` (AnnounceRow, standingsSpeech,
standingsRefs, lineupSpeech, AnnounceTracker, PhaseAnnouncer, FinalsAnnouncer),
`voice_texts.dart` (шаблоны по языкам, именные и числовые записи, spokenName),
`voice_packs.dart` (генерация/кэш/проигрывание записей, VoiceConfig),
`finals_phrases.dart` (свои фразы этапов), `voice_pack_store.dart` (проигрыватель),
вызовы — `lib/features/finals/screens/final_run_screen.dart` (`_onChange`,
`_leave/dispose`), `final_room_screens.dart` (хост и гость).
Тесты: `voice_packs_test`, `phase_commands_test`, `final_room_view_test`,
`final_run_test` (в т.ч. авто-объявления).

## Два слоя: что и когда говорится

1. **Команды по смене этапа** — `PhaseAnnouncer.update(phase, secondsLeft,
   announcing)`. Зовётся из `_onChange` каждый тик, говорит только на смене
   фазы (или по особому условию «Заряжай»):
   - первый вход в `sighting` (из test) → «Пристрелка.» (`cmd_sighting`);
   - `loading`, когда комментарий диктора ещё НЕ идёт (`announcing == false`) и
     это не первый loading после пристрелки → «Заряжай.» (`cmd_load`) —
     отдельным флагом `_loadingCalled`, чтобы не сказать дважды;
   - вход в `shooting` → «Старт.» (`cmd_start`);
   - вход в `grace` или `loading` ПОСЛЕ `shooting` → «Стоп.» (`cmd_stop`);
   - вход в `finished` → «Финал окончен.» (`cmd_finished`).
   `custom` (из `FinalsPhrases.load`, ключ `finals_custom_phrases` в color_prefs,
   фазы sighting/loading/shooting/grace/finished) заменяет фразу этапа, если
   задана; грузить в `PhaseAnnouncer.custom` при старте финала.
   `_last`/`_loadingCalled` — состояние; не пересоздавать `PhaseAnnouncer` на
   каждый rebuild и не менять порядок проверок (сброс `_loadingCalled` — до
   проверки «Заряжай»).
2. **Рейтинг после «Стоп»** — `AnnounceTracker.update(rows, announcing, lineup)`.
   Срабатывает на ФРОНТЕ `announcing` (ложь → истина; в приложении это
   `PhaseAnnouncer`-«комментарий диктора»: фаза loading и `secondsLeft > 5`).
   - обычный случай: `standingsSpeech(rows, eliminated: …)` — «Лидирует X,
     total.», «Второй Y, total.», «Третий Z, total.», затем своё место, если оно
     ≥ 4-го («Имя, N-е место, total.»). `eliminated` = кто был active в прошлом
     объявлении и стал неактивен; имена — `VoiceTexts.spokenName` (снимает
     «(Bot)» и т.п.).
   - **`lineup: true`** (отзыв 26 №5) — первая пауза после пристрелки, когда
     зачётных выстрелов ещё нет (`FinalRunController.shots.isEmpty`, у гостя
     `FinalsSnapshot.shotsPlayed == 0`, поле `'ns'`): вместо мест с нулями —
     `lineupSpeech`: «Участники финала: A, B, C, …». НЕ объявлять места/нули
     после пристрелки. `lastRefs = null` (текст произвольный → TTS).
   - `_prevActive` запоминается при каждом объявлении; `lastRefs` — записи для
     склейки. Трекер живёт в State экрана (не в build), один на финал.
   - при повторе с той же `announcing == true` второй раз не говорит.

## Записи и кэш (`VoiceTexts`, `VoicePacks`)

- Языки — `VoiceTexts.languages = ['ru','en','de','zh']`; `langFor(uiCode)` —
  неизвестный → `en`. Шаблоны: `_commands` (cmd_*), `_small`/`_big` (числа),
  `_named` (leads, p2, p3, plN — N 4..8, out). **Идентификаторы шаблонов
  (`cmd_load`, `cmd_start`, `cmd_stop`, `cmd_finished`, `cmd_sighting`, `leads`,
  `p2`, `p3`, `plN`, `out`) и формат ссылок `name:<template>:<name>` — часть
  ключа кэша**: менять имена/тексты = перегенерировать все записи; не делать
  без причины и синхронно с `voice_texts.dart`.
- `numberRefs(value)` собирает число из записей (целая часть + «десятых»);
  `standingsRefs` возвращает `null`, если задан произвольный `lead` (тогда
  только TTS). Именные записи готовятся заранее для каждого имени.
- Имена ботов по умолчанию — `kDefaultBotNames` из `bot.dart` («Соперник 1…7»);
  `VoicePacks.defaultBotNames = kDefaultBotNames`; `knownNames`/`rememberNames`
  (ключ `finals_voice_names`) помнят имена; `VoicePacks.onOpponentRenamed(db,
  oldName, newName)` удаляет старые именные записи и просит новые.
- `VoiceConfig` (ключи `finals_voice_url`, `finals_voice_model`,
  `finals_voice_voice`, `finals_voice_pack_on`, `finals_voice_key`): `usable` —
  только `enabled && url.startsWith('https://') && key.isNotEmpty`; подпись
  кэша `signature = hash(url|model|voice)` (смена голоса/модели/адреса → другой
  файл). Записи лежат в `<app support>/voice/…` (`fileFor`), синтез —
  OpenAI-совместимый `/v1/audio/speech` (`synthesize`). Сеть/ошибка синтеза —
  не падать: `FinalsAnnouncer.say` уйдёт в системный TTS.
- `VoicePacks.ensureAll(db)`/`ensureNames` — фоновая догрузка при старте
  экрана финала (`initState` → `unawaited`); `status` — ValueNotifier прогресса.
  Ключ `finals_voice_key` — в SecretBox (шифруется), не логировать.
- `FinalsAnnouncer.say(db, text, refs: …)`: если есть готовые записи `refs` и
  пакет включён — проигрывает склейку (`VoicePacks.play`), иначе/при сбое —
  системный `FlutterTts` (`speak`, ru-RU). `queue: true` по умолчанию — не
  обрывать звучащее. `stop()` — при уходе с экрана (`dispose`).
- Настройки озвучки — `FinalsPrefs`: voice (вкл.), voiceAll (у всех), hostSilent,
  chiefHint. Хост говорит, если `voice && (!hostSilent || voiceAll)`; гость —
  только если `voiceAll` ИЛИ (хост молчит и гость — главный судья/тренер с
  подсказкой). Не менять это без решения (иначе все говорят одновременно).

## Что нельзя менять «по креативу»

- Состав объявлений: только топ-3 + своё место от 4-го; выбывшие — по одному
  имени «Выбывает …»; после пристрелки — состав участников, а не места.
- Формат фраз «Лидирует …», «Второй …», «Третий …», «N-е место», «Выбывает …»,
  «Участники финала: …», команды «Пристрелка/Заряжай/Старт/Стоп/Финал окончен» —
  это озвучка по правилам/решению владельца (в т.ч. тесты `voice_packs_test`).
- Ключи кэша/шаблонов, подпись `VoiceConfig.signature`, имена ключей настроек.
- Условия запуска комментария (`phase == loading && secondsLeft > 5`) и
  единожды-на-фронте (AnnounceTracker) — иначе двойная озвучка или пропуски.
