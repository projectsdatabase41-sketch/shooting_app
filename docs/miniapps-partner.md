# Связка «поставщик — клиент» для мини-приложений

Дата: 28.12.2026. Статус: SQL, модели/сервис, мост `Nexus.partner` (право `permissions.partners`), экран импорта/выдачи кода и тесты готовы.

## Идея

Приложение поставщика (например, витрина 3D-печати) живёт в личной базе владельца. Клиентское приложение покупателя имеет свои таблицы (корзина, избранное) в базе покупателя и вызывает **не таблицы**, а специальные RPC поставщика. Доступ к RPC даёт capability-токен, выпущенный поставщиком на конкретное клиентское приложение и scope. Токен хранится у поставщика только как SHA-256.

## SQL (личная база поставщика)

`sql/miniapp-partner.sql` (входит в общий установщик, часть 15):

- `miniapp_partner_grants` — `owner_id`, `partner_app_id` (id/метка клиентского приложения), `label`, `token_hash`, `scopes` (jsonb-массив, например `["catalog","quote"]`), `active`, `revoked_at`, `last_used_at`. RLS: владелец видит свои строки; anon грантов на таблицу не имеет.
- `miniapp_partner_issue_grant(p_partner_app_id, p_label, p_scopes)` — только authenticated; возвращает plaintext-токен один раз и сохраняет SHA-256. Повторный вызов для того же `partner_app_id` заменяет токен (старый перестаёт работать).
- `miniapp_partner_revoke(p_partner_app_id)` — отзыв.
- `miniapp_partner_check(p_token, p_scope)` — anon/authenticated; возвращает строку `(owner_id, partner_app_id, scopes)` только для активного токена и разрешённого scope; иначе 0 строк. Обновляет `last_used_at`.

### Как поставщик пишет RPC (инструкция для веб-ИИ)

```sql
create or replace function public.ma_shop_catalog(
  p_token text,
  p_limit integer default 50
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid;
begin
  select owner_id into v_owner
    from public.miniapp_partner_check(p_token, 'catalog');
  if v_owner is null then
    raise exception 'invalid or revoked partner token';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'title', p.title, 'preview_url', p.preview_url,
      'weight_range', p.weight_range, 'price_range', p.price_range
    )), '[]'::jsonb)
    from public.ma_shop_products p
    where p.owner_id = v_owner
    limit greatest(1, least(coalesce(p_limit, 50), 100))
  );
end $$;
```

Правила:

- RPC обязан быть `security definer` и сначала вызывать `miniapp_partner_check` с нужным scope; `owner_id` берётся только из результата проверки;
- никогда не строить динамический SQL из `p_token` или аргументов, не давать `SELECT` на `ma_*` таблицы;
- отдавать только очищенные данные/превью; оригинальные STL/G-code, ключи принтера и служебные поля не возвращать;
- запись (заказ) — отдельный RPC со scope `order`, который проверяет состав/цену на стороне поставщика; не принимать цену/итог от клиента как истину;
- после окончания доступа — `miniapp_partner_revoke`.

## Код APK

`lib/features/miniapps/mini_app_partner.dart`:

- `MiniAppPartnerLink` — адрес поставщика, anon key, токен, scopes; код `nexus-partner:<base64url(JSON)>` (`encodeCode` / `decodeCode`). Принимаются только `https://`, корректные имена scope и токен 32..256 символов.
- `MiniAppPartnerVault` — локальное хранилище импортированных ссылок в SQLite `miniapp_partner_links` (`importCode`, `save`, `byId`, `remove`).
- `MiniAppPartnerClient.call(link, method, params)` — POST на `${url}/rest/v1/rpc/${method}` с телом `{p_token, ...params}` и anon key; имя RPC проверяется по `^[a-z_][a-z0-9_]{0,63}$`.
- `MiniAppPartnerAdmin` — `issueGrant`, `revoke`, `linkFor` для приложения поставщика (работает с личной сессией владельца).
- Мост мини-приложения: `Nexus.partner(connectionId, method, params)`; `permissions.partners` должен перечислять id подключений; хост берёт токен из локального хранилища сам, `p_token` из HTML игнорируется; без права — `__bridgeError`. Анализатор кода проверяет `Nexus.partner('id', ...)` по `permissions.partners`.
- Экран «Партнёрские подключения» (иконка рукопожатия в шапке «Мини-приложения»): импорт кода покупателем, список/удаление импортированных подключений, выдача кода поставщиком (id поставщика/клиента, название, scopes) через `MiniAppPartnerAdmin`.

## Проверки

- SQL прогнан на временном PostgreSQL 16: выдача и хеширование токена, проверка scope (чужой scope → 0 строк), неверный токен → 0 строк, RLS (другой владелец не видит), отзыв (сразу 0 строк).
- `test/mini_app_partner_test.dart` — 6 тестов: код-ссылка и отказы (http, опасные scopes), хранилище, вызов RPC с `p_token`, запрет опасного имени метода, административные issue/revoke/linkFor, мост (разрешённое подключение + подмена p_token игнорируется; без права — отказ).

## Что осталось

- Роль `provider/client` в манифесте и UX связки: сейчас контракт на уровне SQL/сервиса; пример RPC поставщика (`ma_shop_catalog`) нужно создавать веб-ИИ по инструкции.
