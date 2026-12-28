# Мини-приложения Nexus (APK)

> Trust-слой 28.12.2026: манифест, проверка кода, публичная библиотека, экспорт и очередь физического удаления таблиц — см. [docs/miniapps-trust.md](../miniapps-trust.md). Инструкции ниже описывают базовый HTML-контракт; для приложений с собственными таблицами `ma_*` обязателен манифест.

Строка таблицы `public.miniapps` личной базы Supabase = одно мини-приложение:
самодостаточный HTML (визуализация + логика + стили) и его собственные данные
в JSONB-ячейке `data` той же строки. Приложение — универсальная оболочка:
скачивает строку по запросу пользователя, открывает HTML в песочнице WebView
и даёт ему мост `window.Nexus` к базе. APK при этом не пересобирается.

## Что уже работает

- **Настройки → «Мини-приложения»** — список доступных строк
  `miniapps` (название, версия, состояние: не установлено / установлено /
  есть обновление). Список читается при открытии экрана и вручную свайпом
  сверху вниз. Фоновая проверка и push отсутствуют: переписанная в базе
  строка сама телефон не трогает.
- **«Загрузить»** — скачивает код отсутствующего мини-приложения.
  **«Обновить»** — заменяет код/метаданные/права; ячейка `data` и `rev`
  пользователя не перезаписываются (ни на устройстве, ни в базе).
- **Плитка на главном экране** — установленное мини-приложение появляется
  плиткой среди пространств/сервисов; порядок и скрытие — как у остальных
  плиток. После удаления с устройства плитка исчезает.
- **Запуск** — WebView с HTML из локальной копии (работает и без сети),
  мост `window.Nexus`, тема приложения через CSS-переменные.
- **Локальное хранилище** — таблица SQLite `miniapps_installed` (создаётся
  автоматически, в т.ч. на уже существующих базах).
- **Данные** — `Nexus.loadState/pullState/saveState` с оптимистичной
  блокировкой по `rev`; при отсутствии сети сохранение остаётся на
  устройстве (`pending`) и дожимается при следующем `pullState`.

## Установка

1. Supabase → SQL Editor вашей личной базы → выполнить `sql/miniapps.sql`
   (идемпотентно). Полный установщик `lib/db/nexus_personal_db.sql` уже
   пересобран и содержит эту часть — можно просто перезалить его.
2. Чтобы сразу проверить связку, выполнить `docs/miniapps/demo-counter.sql`
   (демо «Счётчик и таймер»).
3. В приложении: Настройки → «Мини-приложения» → потянуть вниз →
   «Загрузить» у «Счётчик и таймер» → плитка появится на главном экране.

## Как попросить ИИ создать мини-приложение

Описание таблицы и контракта для внешних ИИ лежит в `table_docs.miniapps`
(попадает туда из `sql/miniapps.sql`). Внешнему ИИ с доступом к Supabase
достаточно сказать примерно так:

> Создай мини-приложение Nexus: «Дневник давления» — ввод верхнего/нижнего
> давления и пульса, список записей, фильтр за 7/30 дней, средние значения,
> график. Инструкция — в table_docs.miniapps моей личной базы.

Всё остальное (шаблон INSERT, `owner_id` владельца из `auth.users`, запрет
прямых внешних ресурсов и `window.fetch`, контракт `window.Nexus`, `data`/`rev`, чек-лист)
уже написано в `table_docs.miniapps` и в `table_docs.nexus_ai_guide` — просить
пользователя диктовать это ИИ не нужно.

ИИ вставляет строку (или вы вставляете её SQL-файлом). Обновление — тот же
`INSERT`/`UPDATE`: новый `code`, `version + 1`, колонку `data` не трогать.

## HTML-контракт

- Один полный документ: `<!DOCTYPE html><html><head>…</head><body>…</body></html>`.
- Всё внутри файла: CSS в `<style>`, JS в `<script>`, без `src`/`href` на
  внешние ресурсы. CSP запрещает прямую сеть: `connect-src 'none'`, `default-src 'none'`;
  разрешены inline-стили/скрипты и `data:`/`blob:` картинки и медиа.
  Никаких CDN, внешних шрифтов, `window.fetch`/`XMLHttpRequest` — интернет
  только через `Nexus.fetch` (домены из `permissions.hosts`), файлы — через
  `Nexus.pickImage/pickFile`.
- `localStorage`/`IndexedDB` отключены: своё состояние храните в `data` или
  в таблицах через `Nexus.select/insert/update/rpc`.
- Многостраничность — переключение экранов на JS (показ/скрытие блоков
  или `innerHTML`); переходы WebView по URL отменяются.
- Стиль — через CSS-переменные, которые приложение подставляет в `:root`:
  `--nexus-bg`, `--nexus-surface`, `--nexus-surface-2`, `--nexus-text`,
  `--nexus-muted`, `--nexus-primary`, `--nexus-on-primary`,
  `--nexus-border`, `--nexus-error`, `--nexus-radius`.

## `window.Nexus` (внедряется оболочкой)

Все методы возвращают Promise. При ошибке Promise отклоняется (`Error.message`).

| Метод | Аргументы | Результат |
|---|---|---|
| `getApp()` | — | `{id, title, version}` |
| `loadState()` | — | `{data, rev, pending}` — локальная копия ячейки `data` |
| `pullState()` | — | `{data, rev, pending?, offline?, conflict?}` — свежие данные из базы (сначала дожимает локальное `pending`) |
| `saveState(data, rev)` | объект, `rev` из `loadState/pullState` | `{ok, rev, pending?}`; при конфликте `{ok:false, conflict:true, rev, data}` — свежие данные с сервера |
| `select(table, query)` | имя таблицы/VIEW, строка PostgREST-запроса (`select=*&order=created_at.desc&limit=20`) | `{rows:[…]}` |
| `insert(table, row)` | таблица, объект или массив | `{rows:[…]}` |
| `update(table, patch, query)` | таблица, объект изменений, обязательный фильтр (`id=eq.…`) | `{rows:[…]}` |
| `rpc(name, params)` | имя функции, объект параметров | `{result}` |
| `fetch(url, {method, headers, body, timeoutSec})` | только `https`, хост из `permissions.hosts` (`api.example.com` или `*.example.com`) | `{status, headers, body}` или `{status, headers, bodyBase64}` для бинарного ответа; максимум 3 МБ, таймаут до 30 с, редиректы только на разрешённые хосты |
| `openUrl(url)` | https-адрес из `permissions.hosts` | открывает ссылку в системном браузере |
| `pickImage({source, maxSize, quality})` | `source`: `gallery` (право `files:["image"]`) или `camera` (`files:["camera"]`); `maxSize` до 4096, `quality` 30–100 | `{name, mime, size, dataUrl}` — хост сам сжимает фото |
| `pickFile({extensions})` | право `files:["document"]`; например `["pdf","csv"]` | `{name, mime, size, dataUrl}`, файл до 5 МБ |
| `uploadFile(name, dataUrl, mime?)` | право `storage:true`; файл из `pickImage/pickFile` или сгенерированный | `{bucket:"miniapp-tmp", path, size}` — в приватный Storage под папкой пользователя; удаляется при закрытии мини-приложения |
| `startRecording({maxSeconds})` / `stopRecording()` | право `mic:true`, до 60 с | `{ok, maxSeconds, mime}` / `{name, mime, size, seconds, dataUrl}` |
| `transcribe({seconds})` | право `mic:true`; системное распознавание речи | `{text}` |
| `motion()` | права `sensors:["accel"]` и/или `["gyro"]`; опрос каждые 50–100 мс | `{accel:{x,y,z}|null, gyro:{x,y,z}|null, t}` — последние показания |
| `theme()` | — | `{theme:{bg, surface, surface2, text, muted, primary, onPrimary, border, error, radius}}` |
| `toast(text)` | строка | снип-бар приложения |
| `close()` | — | закрыть мини-приложение |

Пример:

```js
let { data, rev } = await Nexus.pullState();
data.count = (data.count || 0) + 1;
const r = await Nexus.saveState(data, rev);   // r.rev — новая версия
if (!r.ok && r.conflict) { /* r.data, r.rev — свежие с сервера */ }
const { rows } = await Nexus.select('health_records', 'select=*&order=created_at.desc&limit=20');
```

## Права (`permissions`, jsonb)

```json
{
  "tables": ["food_diary"],
  "write": ["food_diary"],
  "rpc": ["food_day_sum"],
  "hosts": ["api.example.com", "*.example.org"],
  "files": ["image", "camera", "document"],
  "sensors": ["accel", "gyro"],
  "mic": true,
  "storage": true
}
```

- `tables` — чтение (`select`); `write` — запись (`insert`/`update`), они же
  доступны на чтение; `rpc` — вызов функций.
- `hosts` — интернет через `Nexus.fetch`/`openUrl`: точный домен или
  `*.example.com` (только поддомены); только https.
- `files` — источники файлов: `image` (галерея), `camera` (съёмка),
  `document` (выбор файла). Файл отдаётся только как data-URL выбранного
  пользователем файла, путь к файловой системе в JS не попадает.
- `sensors` — `accel`, `gyro`; работают, только пока мини-приложение открыто.
- `mic` — запись (`startRecording/stopRecording`) и распознавание (`transcribe`);
  приложение спрашивает системное разрешение микрофона.
- `storage` — разовая загрузка файла в приватный бакет `miniapp-tmp` личной
  базы. Объекты лежат в `<user_id>/<miniapp_id>/…`, удаляются хостом при
  закрытии мини-приложения; в `data` большие base64 не класть.
- `{}` — только собственная ячейка `data` (счётчики, таймеры, дневники).
- Мост проверяет права на устройстве; дополнительно работает RLS вашей базы.
- Ключи Supabase в HTML не попадают: запросы к своей базе идут через сессию
  приложения. Ключи сторонних API ИИ может вшить в код по просьбе
  пользователя — они лежат в его личной строке (RLS) и уходят в
  `Nexus.fetch`; ключи владельца Nexus/Supabase вставлять нельзя.

## Интернет, файлы, датчики, микрофон: пример

```js
// Интернет (hosts: ["api.example.com"])
const r = await Nexus.fetch('https://api.example.com/v1/items', {
  method: 'POST',
  headers: { 'Authorization': 'Bearer <ключ>', 'Content-Type': 'application/json' },
  body: { q: 'test' },
});
if (r.status === 200) { const data = JSON.parse(r.body); }

// Фото (files: ["image","camera"], storage: true)
const img = await Nexus.pickImage({ source: 'gallery', maxSize: 1280, quality: 80 });
preview.src = img.dataUrl;                              // показать на экране
const up = await Nexus.uploadFile(img.name, img.dataUrl); // один раз в Supabase
await Nexus.saveState({ ...state, lastFile: up.path }, rev); // в data — путь, не base64
// при закрытии мини-приложения файл из miniapp-tmp удалится сам

// Микрофон/речь (mic: true)
const t = await Nexus.transcribe({ seconds: 8 });

// Датчики (sensors: ["accel","gyro"])
const m = await Nexus.motion(); // {accel:{x,y,z}, gyro:{x,y,z}, t}
```

## Обновление кода

- Автор строки меняет `code` (и по желанию `version`). `updated_at`
  обновляется триггером, `code_hash` (md5) — генерируемая колонка.
- Список в настройках сравнивает `code_hash` и `permissions` установленной
  копии с базой и показывает «есть обновление» (права — тоже часть строки:
  добавили `mic`/`sensors` без правки HTML — обновление всё равно появится);
  скачивание — только по нажатию.
- Обновление не трогает `data` и `rev`; если новая версия изменила формат
  данных — код сам мигрирует их при запуске.
- Удаление с устройства не удаляет строку в базе.

## Ограничения текущей версии

- Запуск — только Android APK (на вебе/ПК пока заглушка «открывается на смартфоне»).
- Интернет — только https и только домены из `permissions.hosts`; прямые
  запросы из HTML (включая картинки/CDN) по-прежнему заблокированы CSP.
- Работает с текущей личной базой приложения; подключение «других баз» — позже.
- Датчики/камера/микрофон/файлы/Storage доступны только в APK.
- `partners` — список id импортированных партнёрских подключений; разрешает `Nexus.partner(connectionId, method, params)` (токен хранится в vault хоста, не в HTML). См. `docs/miniapps-partner.md`.
- `permissions` меняются вместе с кодом; отдельного подтверждения новых прав
  в UI пока нет (пользователь сам инициирует обновление).
- Ошибки JS не показываются пользователю (видны в `adb logcat` в debug-сборке).

## Файлы

- `sql/miniapps.sql` — таблица, RLS, триггер, бакет `miniapp-tmp` с политиками,
  `table_docs`.
- `docs/miniapps/demo-counter.html` + `demo-counter.sql` — демо.
- `lib/features/miniapps/mini_app_package.dart` — модель строки и прав.
- `.../mini_apps_cloud.dart` — REST к `miniapps` и вызовы из моста.
- `.../mini_apps_installed_store.dart` — локальная таблица `miniapps_installed`.
- `.../mini_app_bridge.dart` — обработчик `window.Nexus`, CSP и тема.
- `.../mini_app_device_*.dart` — датчики, выбор фото/файла, запись, распознавание
  речи (APK; на вебе заглушка).
- `.../mini_app_webview*.dart` — WebView-песочница (Android/iOS и заглушки).
- `.../mini_app_screen.dart` — экран запуска.
- `.../mini_apps_center_screen.dart` — «Мини-приложения».
- `lib/screens/home_shell.dart`, `settings_screen.dart` — плитка и вход в настройки.
- `test/miniapps_test.dart` — разбор, установка/обновление, CSP, мост.
