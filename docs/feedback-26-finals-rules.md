# Отзыв 26 №12 — сверка финалов с правилами ISSF 2026 (итог)

## Источники (проверено 20.12.2026)

- ISSF, «LA28 final formats confirmed…» <https://www.issf-sports.org/news/5086> и
  «New 50m Rifle 3 Positions final format approved for LA28»
  <https://www.issf-sports.org/news/5089>: в 3P-финале колено и лёжа объединены в
  одну фазу с общим лимитом времени (переходы спортсмен выбирает сам, без
  команд), стоя и выбывания сохраняются. Финалы 10 м винтовка, 10 м пистолет,
  25 м пистолет (жен.) не изменились относительно Парижа-2024.
- Sportstar, репортаж с ЧМ-2026 (11.11.2026, Дoha):
  <https://sportstar.thehindu.com/shooting/issf-world-championship-2026-shooting-live-score-50m-rifle-3-positions-final-updates-highlights-commentary-aishwary-niraj/article71688956.ece> —
  «10 выстрелов с колена, 10 лёжа, 10 стоя, затем выбывают двое, далее по одному
  после каждого выстрела»; 5 минут подготовки и пристрелки; 8 финалистов.
- Трансляция ISSF (Wroclaw 2026, 50m Rifle 3P Women, YouTube `_ftNIioHUpo`,
  расшифровка): «22-минутный лимит на колено и лёжа, включая переход в стоя;
  10 колено, 10 лёжа, переходы внутри 22 минут; затем две серии по 5 стоя —
  всего 30 выстрелов».
- Scopos, «35 Shot Finals Format»: 10 колено + 10 лёжа + 2×5 стоя + пять
  одиночных на выбывание.

## Что изменено в приложении (`final_engine.dart`, `final_run.dart`, `round_label.dart`, `finals_screen.dart`)

`FinalFormat.rifle3p50m` переведён на формат ISSF 2026 (35 выстрелов):

| | было (старые правила) | стало (ISSF 2026) |
|---|---|---|
| Серии | 8 серий по 5: колено 3×5 (200 с), лёжа 3×5 (150 с), стоя 2×5 (250 с) | открытая фаза 20 выстрелов = 10 колено + 10 лёжа, 1320 с (22 мин); затем 2 серии стоя по 5 (250 с) |
| Переходы | командные смены: 420 с после колена, 540 с после лёжа | переходы внутри открытой фазы, спортсмен сам (без отдельных пауз) |
| Одиночные | 5 по 50 с | 5 по 50 с (без изменений) |
| Выбывания | после 40-го двое, затем после 41–44 по одному | после 30-го двое, затем после 31–34 по одному |
| Всего | 45 | **35** |
| Изготовка ботов | колено / лёжа / стоя по раундам | открытая фаза — общая статистика (`null`), серии и одиночные — стоя |

Описание правил на экране настройки 3P-финала обновлено; подписи раундов:
`open` → «С колена и лёжа: 20 выстрелов», `series:1/2` → «Стоя, серия 1/2 из 2»,
дальше «Выстрел N».

Тесты обновлены и проходят: `final_engine_test` (формат, места/число выстрелов
35/35/34/33/32/31/30/30, перестрелка за выбывание после 30-го), `final_run_test`
(открытая фаза open/20/1320 → 35 выстрелов), `final_bots_auto_test` (изготовка),
`round_label_test`; остальные финальные наборы (32 теста) — passed.

### Подтверждено официальным правилом (21.12.2026)
ISSF Rule Book 2026 Edition (Third Print 10/2026, effective 19 October 2026),
rule 6.17.3 «FINALS – 50m RIFLE 3-Position MEN AND WOMEN»:
- 10 MATCH shots kneeling + 10 MATCH shots prone, both in one 22-minute block;
  after prone the athlete changes to standing and may fire unlimited sighting
  shots in the time remaining;
- then two 5-shot series in standing on command, **250 seconds each**;
- the two lowest-ranked finalists are eliminated after 10 (2×5) shots (i.e.
  after the 30th shot of the final);
- then single shots on command, **each in 50 seconds**, lowest eliminated
  after every shot until two remain for the last shot; **35 shots total**.

So our timings 250 s / 50 s, 22-minute opening phase, 10+10+2×5+5 and the
eliminations after shots 30–34 match the official rules. Sources:
<https://backoffice.issf-sports.org/getfile.aspx?mod=docf&pane=1&inst=455&file=ISSF-Rule-Book-2026-Edition-2025-Third-Print-10-2026-Effective-19-October-2026.pdf>
(p. 273, rule 6.17.3) and the ISSF news items above.
