# Инварианты важных подсистем Nexus (НЕ трогать «по креативу»)

Эти файлы — пометки для будущих правок (человеком или ИИ). Здесь записано, что в
коде привязано к правилам, контрактам и безопасности и что менять нельзя без
явной причины: правила ISSF, контракты доступа, формат данных, поведение,
на которое есть тесты.

**Перед правкой соответствующей подсистемы прочитай её файл и сверься с тестами.**
Если меняешь правило/контракт осознанно — обнови этот файл, тесты и (если это
видно ИИ/пользователю) `table_docs` в личной базе.

| Подсистема | Главные файлы | Пометки | Ключевые тесты |
|---|---|---|---|
| Безопасность, доступы, контракты | `docs/sql/2026-12-13-readers-contract.sql`, `sql/share-policy.sql`, `sql/schema.sql`, `docs/sql/2026-12-19-ai-guard*`, `lib/services/coach_access_service.dart`, `coach_links_sync.dart`, `secret_box.dart`, `app_lock.dart`, `ai_data_access.dart`, `supabase_auth_service.dart` | [security-contracts.md](security-contracts.md) | `coach_links_sync_test`, `secret_box_test`, `db_setup_check_test`, `supabase_rest_prefer_test`, `ai_access_mode_test` |
| Мессенджер | `lib/features/communication/chat/**` (в `lib/services/chat_*.dart` только ре-экспорт), `sql/chat-*.sql`, `sql/chat-schema.sql`, `supabase/functions/*`, `lib/logic/chat_media_utils.dart`, `chat_vault_*` | [messenger.md](messenger.md) | `live_chat_test`, `group_live_test`, `chat_*_test`, `chat_group_smoke_test`, `chat_home_smoke_test`, `chat_vault_crypto_test`, `chat_ai_export_test` |
| Упражнения, серии, финалы | `lib/models/exercise.dart`, `series_spec.dart`, `training_session.dart`, `logic/series_layout.dart`, `logic/session_logic.dart`, `state/target_view_model.dart`, `features/finals/logic/final_engine.dart`, `final_run.dart`, `bot.dart`, `round_label.dart` | [exercises-finals.md](exercises-finals.md) | `series_layout_test`, `series_canonical_test`, `round_label_test`, `final_engine_test`, `final_run_test`, `final_time_no_negative_test`, `final_suspend_test`, `manual_rings_bot_test`, `final_bots_auto_test` |
| Озвучивание финалов | `lib/features/finals/logic/announcer.dart`, `voice_packs.dart`, `voice_texts.dart`, `finals_phrases.dart`, `announcer`-вызовы в `final_run_screen.dart`, `final_room_screens.dart` | [finals-voice.md](finals-voice.md) | `voice_packs_test`, `phase_commands_test`, `final_room_view_test`, `final_run_test` (auto-announce) |

Рабочие правила проекта — `CLAUDE.md` (кратко) и `docs/PROJECT-GUIDE.md` (устарел
по путям: модули переехали в `lib/features/**`, а `lib/services/**` и
`lib/finals/**` — ре-экспорт для совместимости). Инструкции для внешнего ИИ по
базе — `docs/ai/nexus_ai_guide.md` (синхронизируется в `table_docs.nexus_ai_guide`
через `tools/sync_ai_guide.ps1`).

## Общие правила, которые нельзя нарушать при правках

- Коммитить только явные пути; в `sql/` есть файлы другого ИИ — не трогать.
- `flutter analyze` — без error/warning (info не валит); после правок гонять
  профильные тесты; для финалов/серий — набор из таблицы выше.
- Никаких значений «на глаз»: тайминги, размеры серий, число выстрелов, пороги
  выбывания — из правил/решений владельца, зафиксированы в `final_engine.dart`
  и `final_run.dart`. Меняешь — меняй тесты и документ.
- Строки интерфейса/озвучки на русском — `tr('…')` (i18n), не хардкодить в
  обход словаря.
- Секреты и токены — только в защищённом хранилище/`SecretBox`, не в логах, не
  в чате, не в коммитах.
