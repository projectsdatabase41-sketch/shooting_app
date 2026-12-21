# Инварианты: упражнения, серии, финалы

Читать перед правкой: `lib/models/exercise.dart`, `series_spec.dart`,
`training_session.dart`, `shot.dart`, `lib/logic/series_layout.dart`,
`lib/logic/session_logic.dart`, `lib/state/target_view_model.dart`,
`lib/features/finals/logic/final_engine.dart`, `final_run.dart`, `bot.dart`,
`round_label.dart`, `lib/features/finals/screens/finals_screen.dart`.
Правила финалов и ссылки на источники — `docs/feedback-26-finals-rules.md`.

## А. Упражнение и серии

- `Exercise.series: List<SeriesSpec>` — описание серий. `SeriesSpec`: `name`,
  `shotCount` (сколько выстрелов; null — лимит по времени), `timeLimit` (null —
  по выстрелам), `counts` (по умолчанию true), `sightingMode`, `stance`.
  Пустой `series` — упражнение старого вида: серии по `seriesSize`/`totalShots`.
- **Раскладка выстрелов по сериям — единственный источник истины**
  (`lib/logic/series_layout.dart`), а не сохранённый `shot.seriesNo`:
  - `layoutSeries(specs, shots, seriesSize, totalShots)` → `SeriesLayout{series,
    sighting, extra}`. В `series` — только зачётные серии (spec.counts), каждая
    забирает `spec.shotCount ?? seriesSize` подряд идущих зачётных выстрелов
    (shotCount <= 0 — «без ограничения»: забирает остаток); `extra` — зачётные
    сверх суммы серий; `sighting` — выстрелы с `counts == false`.
    Для старого вида: число серий = `ceil(totalShots / seriesSize)`.
  - `countingSeriesOf(ex, shots)` — непустые зачётные серии;
    `shotsWithCountingSeries(ex, shots)` — те же выстрелы с номером серии 1..N
    (пристрелка и extra отбрасываются). Ими пользуются статистика, история,
    «Результат по сериям», графики, `series_count` в облачной карточке.
  - Не возвращать нумерацию «как в сохранённом seriesNo»: пристрелка не занимает
    номер зачётной серии (решение владельца, отзыв 02.12; отзыв 26 «подсчёт
    серий везде из кол-ва выстрелов и самих серий»).
- **Подпись серии** — `Exercise.countingSeriesLabel(i)` (i — индекс ЗАЧЁТНОЙ
  серии), внутри берёт позицию i-й зачётной серии в `exercise.series` и зовёт
  `displaySeriesLabel`. Ошибка 20.12: в историю передавали `i+1` напрямую — при
  пристрелке первой (counts:false) первая зачётная называлась «Пристрелка»,
  следующие сдвигались, в конце добавлялась вторая «Пристрелка». Не повторять:
  позиция в `series` ≠ номер зачётной серии. `displaySeriesNo` — сколько
  зачётных серий до данной включительно.
- **Как выстрел получает серию и зачёт** — `SessionLogic.seriesNoFor(session,
  exercise, shotNumber, now)` и `addShot`:
  - идём по `series` слева направо; серия закрыта, если набрано `shotCount`
    выстрелов ИЛИ с её начала прошло `timeLimit` (проверка ДО размещения
    выстрела); выстрел после закрытия — уже в следующей серии;
  - последняя серия не закрывается (лишние выстрелы остаются в ней);
  - отсчёт времени серии — от `session.startedAt` для первой и от времени
    первого выстрела серии для последующих; используются времена выстрелов;
  - `counts` ставится из `exercise.countsSeries(seriesNo)` (= spec.counts, по
    умолчанию true) и **хранится на выстреле** (`Shot.counts`) — это флаг
    пристрелки, а не вычисляемое поле; `counts=false` не входит в сумму/статистику,
    но видна на мишени;
  - «опоздавших» пометок нет: выстрел после лимита времени записывается.
- `TargetViewModel`: `currentSeriesNo = SessionLogic.seriesNoFor(session,
  exercise, session.shots.length + 1, now)`; `isSightingSeries` =
  `currentSeriesSpec?.counts == false`; `isSightingByReadiness` — серия
  `SightingMode.byReadiness` и ещё не завершена вручную.
  - `completeSightingByReadiness()` — пристрелка «по готовности»: `shotCount =
    max(1, сколько уже сделано)`, лимит времени снимается, `extra['sightingDone']=true`.
  - `skipSighting()` (отзыв 27) — «Пропустить пристрелку» для ЛЮБОЙ пристрелки:
    `shotCount = сколько сделано` (может быть 0), `clearTimeLimit`, для
    byReadiness — `_sightingManuallyCompleted`, `extra['sightingDone']=true`;
    следующие выстрелы идут в первую зачётную, сделанные пристрелочные остаются.
  - `draftShotLabel` — подпись черновика: `P{n}` в пристрелке (n — сколько
    пристрелочных + 1), иначе порядковый номер среди зачётных; `nextShotLabel` —
    то же для следующего выстрела (показывается в фокус-режиме).
- `TrainingSession.countingShots` = shots where counts; `totalScore` — только
  counts. `series` (таблица Supabase) — необязательный паспорт серии, ключ
  группировки — `shots.series_no`.
- Тесты-сторожа: `series_layout_test`, `series_canonical_test`,
  `series_spec_test`, `series_stance_test`, `skip_sighting_test`.

## Б. Финалы: форматы (не менять без правил!)

`FinalFormat` (`final_engine.dart`): `faceCode`, `finalists` (8), `seriesShots`
(размеры серий по порядку), `singleShots`, `seriesSeconds`, `singleSeconds`,
`sightingSeconds=300`, `eliminationAfter` (после какого по счёту выстрела
выбывает), `eliminationCounts` (сколько выбывает на точке, по умолчанию 1),
`openSeconds` (открытая фаза без команд — для первого раунда), `seriesSecondsList`,
`changeAfterSeries` (устарело для 3P-2026, оставлено для конструктора).

- **10 м винтовка и пистолет** (`airRifle10m`, `airPistol10m`): пристрелка 300 с;
  `seriesShots [5,5]`, `seriesSeconds 250`; `singleShots 14`, `singleSeconds 50`;
  `eliminationAfter [12,14,16,18,20,22]`, по одному; при ничьей — перестрелка.
  По официальному ISSF (news 5086/5089) эти финалы не менялись с Парижа-2024.
- **50 м, 3 положения** (`rifle3p50m`) — **ISSF 2026, 35 выстрелов**:
  `seriesShots [20,5,5]`, `seriesSecondsList [1320,250,250]`, `openSeconds 1320`,
  `singleShots 5`, `eliminationAfter [30,31,32,33,34]`,
  `eliminationCounts [2,1,1,1,1]`. Открытая фаза 22 мин = 10 с колена + 10 лёжа
  (переходы и пристрелка внутри фазы, спортсмен сам), затем 2 серии по 5 стоя,
  после 30-го выбывают двое, дальше 5 одиночных по 50 с. Раньше было 45
  выстрелов (3×5 колено, 3×5 лёжа, 2×5 стоя, 5 одиночных) — НЕ откатывать.
  Лимиты 250 с на серию стоя и 50 с на одиночный подтверждены официальным
  Rule Book 2026 (6.17.3, с. 273): 10+10 в 22 минуты, затем 2×5 стоя по 250 с,
  выбывают двое после 10 стоя (30-й выстрел финала), далее одиночные по 50 с
  до двух последних; всего 35.
- **Свой финал** `FinalFormat.custom(...)`: `series × perSeries + singles`,
  6 выбываний по одному с шагом `step`: `first = total − step*6`,
  `eliminationAfter = first + step*i`; `null`, если `first < 1` или `total < 1`.
- `totalShots = ΣseriesShots + singleShots`; `eliminationsAt(i)` — из
  `eliminationCounts`. В `FinalEngine` `_checkpoints = [...eliminationAfter,
  totalShots]`; на контрольной точке выбывает `eliminationsAt` слабейших (по
  сумме; ничья → перестрелка shoot-off, перестрелочные выстрелы в зачёт не
  идут); места 1..8. `secondsForShot` — по границам серий.
- Подписи раундов: `open` → «С колена и лёжа: 20 выстрелов»; для 3P-2026
  `series:1/2` → «Стоя, серия 1/2 из 2» (`round_label.dart`), одиночные →
  «Выстрел N». `_currentStance()`: rifle_50m — раунд 0 (open) → `null` (общая
  статистика бота), дальше `standing`; перестрелка — стоя.

## В. Ход финала (`FinalRunController`, `final_run.dart`)

- Фазы `RunPhase`: test → sighting → loading → shooting → grace → finished.
  `startWithTest: true` у настоящих финалов (до «Готов» тика нет).
- `tick()` (раз в секунду, `SecondTicker`):
  - sighting/loading: `secondsLeft--`; при 0 и **не** `manual` — переход
    (`_beginLoading(pauseAfterSighting + 5)`, затем `_beginRound`). В `manual`
    (тренер ведёт финал) секунды не вычитаются вовсе (отзыв 27: время уходило
    в минус);
  - shooting: `clock++`, `roundSeconds++`, боты (`_fireDueBots`), при
    `roundSeconds >= roundLimit` → `_stopRound()`, либо `_allDone()` +
    `doneHoldSeconds`; `_stopRound`: grace только если `allowGraceAfterStop` и не
    все отметили (сетевой финал; в одиночном окна после «Стоп» нет — ISSF 2026),
    иначе `_endRound()`;
  - grace: если все отметили — `_endRound()`; иначе `secondsLeft--`, а после
    нуля ждём `missingIds` (`awaitingResult`, «Промах»/исключение);
  - finished — ничего.
  - Показ времени: `roundLimit − roundSeconds` (shooting) и `secondsLeft`
    клампятся снизу нулём.
- `_beginRound`: `shotsPerShooter` = `seriesShots[roundIndex]` или 1 (одиночные/
  перестрелка), `roundLimit` = `secondsForSeries(roundIndex)` или
  `singleSeconds`. `roundLabel`: `'open'`/`'series:N'`/`'shootoff'`.
- Паузы: `maxPauses = 2`, `maxPauseSeconds = 120` за финал; `pause(long:true)` —
  долгая (судьинская); `pause(counted:false, long:true)` — не тратит лимит;
  `holdPause()` превращает идущую паузу в долгую (чат с тренером на паузе);
  `pauseNotice` — отказ/автопродолжение; `pausedBy`.
- `manual` (сетевой финал, `manual: !solo`): команды подаёт тренер `advance()`;
  `advance` в sighting/loading запускает раунд; время стрельбы идёт с «Старта».
- **Выход с экрана = пауза** (отзыв 26 №3): `_confirmLeave` →
  `pause(counted:false, long:true)`; `suspendedFinals[format.id] = SuspendedFinal`
  (память приложения, не БД), на экране формата — «Продолжить финал» →
  `FinalRunScreen(resumed: true)` (без повторного «Готов»). Сетевой
  `FinalRoomView` этой логикой не покрыт.
- `toRecord()` — сохраняемый протокол (format, face, finishedAt, standings,
  shots, log); `FinalComparison` дописывает сравнение; `FinalsRepository.save`.
  `FinalsSnapshot.of(controller)` — снимок для гостей (включая `'ns'` — число
  выстрелов; старые гости `ns` не знают — null).
- **Боты** (`bot.dart`): `ShotStats(mx,my,sx,sy,n)`; `BotDifficulty` (easy/
  medium/hard/unpredictable/manual/auto); `BotShooter.shotPoint` — калибровка
  `calibrated(base, targetAvg, face)` под нужный средний, форма/камбэк `form`,
  волатильность; `BotStage` rest/aim/reload и `stagePause`; `byStance` для 3P.
  Ручной режим — **кольца на мишени** (отзыв 26 №18): `manualGroupRadiusMm` (R1) и
  `manualFlyerRadiusMm` (R2 ≥ R1); направление 0..360°, в группе r = R1·√u·0.9,
  отрыв с вероятностью `(1 − 1/(R2/R1))·0.5` (≤0.45) — радиус R1..R2. Старые
  параметры (min/max shot, STP, dispersion) используются, только если кольца не
  заданы. `_currentStance()` — см. выше.
- **Сложность как область результата** (`finals_screen.dart`): якорь = средний
  выстрел спортсмена, если ≥20 зачётных выстрелов анализа, иначе
  `RankNorms.averageFor(face.code, ранг)`; ширина w = 0.2 (анализ) / 0.35
  (нормативы); лёгкие `[−2w..−0.4w]`, нормальные `[−w..+w]`, сложные
  `[+0.4w..+2w]`, разные `[−1.5w..+1.5w]` — средний выстрел i-го бота, калибровка
  `BotShooter.calibrated`; «Авто» — без области. Подпись `_resultAreaLabel`.
- Тесты-сторожа: `final_engine_test` (35/35/34/33/32/31/30/30 для 3P),
  `final_run_test`, `round_label_test`, `final_bots_auto_test`,
  `phase_commands_test`, `final_time_no_negative_test`, `final_suspend_test`,
  `manual_rings_bot_test`, `final_room_view_test`, `finals_net_test`.

## Что нельзя менять без явного решения владельца

- Число выстрелов, размеры серий, тайминги, точки выбывания и правило ничьей —
  это правила ISSF/решения владельца. «Креатив» тут = сломанный финал.
- Нумерация зачётных серий без пристрелки; `counts` как флаг на выстреле, а не
  пересчёт из seriesNo.
- Ручной режим: время пристрелки/«Заряжай» стоит; окно grace только в сетевом
  финале; лимиты пауз 2×120 с.
- Озвучивание — см. `finals-voice.md`.
