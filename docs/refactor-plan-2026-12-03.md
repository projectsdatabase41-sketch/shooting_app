# План рефакторинга Nexus (03.12.2026)

Основание: отзывы 28, аудит DeepSeek структуры и кода, ручная проверка файлов.
Резервные копии:

- `C:\Users\Admin\Desktop\nexus-backup-2026-12-03_1126-d546710.zip`
- `C:\Users\Admin\Desktop\nexus-backup-2026-12-03_1126-d546710.git.bundle`
- более ранняя: `nexus-backup-2026-12-01_2209-5592e33.*`

## Фазы

### Фаза 1. Устойчивость и данные (сначала)

1. **Устойчивый старт**: `SecretBox.init` в try/catch, обёртка инициализации до `_aiChat` с экраном ошибки, сохранение таймеров и их отмена.
2. **Транзакции сохранения**: единый `Lock`/`transaction` для `upsertSession` и фоновой синхронизации; точечный upsert выстрелов вместо `DELETE+INSERT` всех.
3. **Безопасность обновления**: разрешать только `https` и ожидаемый хост/путь релиза, сверять `sha`, подтверждение пользователя.

Проверки: тест 60 выстрелов с параллельным сохранением и синком, тест поддельного URL, `flutter analyze` + полный `flutter test`.

### Фаза 2. Единый ModuleGate

- Один реестр `module → {tabs, screens, routes, pushHandlers}`.
- `HomeShell`, `TargetScreen`, настройки, push-обработчики берут решение только из него; `widgets/ai_gate.dart` удалить.
- Тест-матрица: выключенный модуль не даёт вкладку, кнопку, сервис, push.

### Фаза 3. Перенос фич в `lib/features/`

Порядок (от простого к связанному):

1. `voice/` → `features/ai/voice/`
2. `viewer/` → `features/content/viewer/`
3. `gdrive/` → `features/knowledge/drive/`
4. `tasks/` → `features/shooting/tasks/`
5. `import/` → `features/content/import/`
6. `finals/` + `screens/final_*` → `features/finals/`
7. мессенджер: модели/сервисы, затем экраны

Правило: старые пути остаются барелями (`export`), пока не пройдут тесты; после — удалить.

### Фаза 4. Разбиение god-файлов и дублей

- `target_screen.dart`: шапка/панели, списки, раскладки, диалоги — отдельные файлы.
- История/статистика: общие виджеты с `readOnly`/`coachMode` вместо двух копий.
- Финалы: логика в `features/finals/logic`, UI в `features/finals/screens`.

### Фаза 5. Мелочи аудита

- `storageKeepCount`: только с явным подтверждением и экспортом.
- Каскад `share_grants` при удалении.
- Восстановление detached-сессий заданий.
- Проверка `_openTaskFromPush` (модуль tasks отсутствует — решить, нужен ли).

## Правила коммитов

- Один коммит = одна фаза/подзадача.
- Перед коммитом: `flutter analyze --no-fatal-infos`, полный `flutter test`, для крупных — `flutter build web --release`.
- Не трогать чужие файлы (`sql/`, `.claudeignore`, `SUPABASE-CREATE.md`, `TASK-sync-mapping.md`, `windows/flutter/generated_*`).
- При риске — откат на бэкап-коммит.

## Статус

- [x] Фаза 1.1 Устойчивый старт
- [x] Фаза 1.2 Точечная запись выстрелов (транзакция оставлена синхронной)
- [x] Фаза 1.3 URL обновления
- [x] Фаза 2 ModuleGate (единая точка ModuleGate.isOn/isOnContext)
- [x] Фаза 3 Перенос фич (voice, viewer, gdrive, tasks, import, finals, чат-сервисы и экраны)
- [x] Фаза 4 God-файлы и дубли (target_screen 2405→1210; chat_thread 4300→3489; общие StatisticsSelection и HistoryTargetBlock)
- [x] Фаза 5 Мелочи (лимит хранения + push-гейты + тесты; detached-сессии не подтвердились)
