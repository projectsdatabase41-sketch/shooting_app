-- ============================================================================
-- Nexus: зашифрованный резерв ключей интеграций (решения владельца 18.12.2026).
-- Ключи Google Диска (URL моста Apps Script + пароль моста) хранятся локально
-- (SecretBox/DPAPI) и РЕЗЕРВНО — в личной базе, в зашифрованном виде
-- (pgp_sym_encrypt). Симметричный ключ лежит в отдельной служебной таблице,
-- к которой НЕТ доступа через REST (RLS + revoke all): читают только
-- security-definer функции. Владелец (authenticated) может сохранить/получить/
-- удалить только свой резерв; серверный воркер (service_role) — прочитать
-- резерв для архивации. Так при отказе телефона работает Edge Function, а при
-- отказе облака — телефон; в открытом виде ключи в таблицах не лежат.
-- Применять в SQL Editor личной базы владельца. Скрипт идемпотентный.
-- ============================================================================

create extension if not exists pgcrypto;

-- Служебный ключ шифрования (не доступен через API).
create table if not exists public.integration_secret_keys (
  name  text primary key,
  value text not null
);
alter table public.integration_secret_keys enable row level security;
revoke all on public.integration_secret_keys from anon, authenticated;
insert into public.integration_secret_keys (name, value)
values ('integration_default', encode(gen_random_bytes(32), 'hex'))
on conflict (name) do nothing;

-- Зашифрованные резервы владельцев: owner_id + kind ('gdrive') → ciphertext.
create table if not exists public.integration_secrets (
  owner_id   uuid not null,
  kind       text not null,
  ciphertext bytea not null,
  updated_at timestamptz not null default now(),
  primary key (owner_id, kind)
);
alter table public.integration_secrets enable row level security;
revoke all on public.integration_secrets from anon, authenticated;

-- Сохранить резерв (вызывает приложение владельца после подключения Диска).
create or replace function public.save_integration_secret(p_kind text, p_value jsonb)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  k text;
begin
  if auth.uid() is null then
    raise exception 'not authenticated';
  end if;
  select value into k from public.integration_secret_keys where name = 'integration_default';
  if k is null then raise exception 'integration key is not initialized'; end if;
  insert into public.integration_secrets (owner_id, kind, ciphertext, updated_at)
  values (auth.uid(), p_kind, pgp_sym_encrypt(p_value::text, k), now())
  on conflict (owner_id, kind) do update
    set ciphertext = excluded.ciphertext, updated_at = now();
end $$;

-- Получить свой резерв (расшифрованный) — для восстановления на новом устройстве.
create or replace function public.get_integration_secret(p_kind text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  k text;
  v text;
begin
  if auth.uid() is null then
    raise exception 'not authenticated';
  end if;
  select value into k from public.integration_secret_keys where name = 'integration_default';
  select pgp_sym_decrypt(ciphertext, k) into v
    from public.integration_secrets
   where owner_id = auth.uid() and kind = p_kind;
  return case when v is null then null else v::jsonb end;
end $$;

-- Удалить резерв (при отключении Диска).
create or replace function public.delete_integration_secret(p_kind text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'not authenticated';
  end if;
  delete from public.integration_secrets where owner_id = auth.uid() and kind = p_kind;
end $$;

-- Для серверного воркера (Edge Function, service_role): резерв любого владельца
-- по его id. Выполнять может только service_role; anon/authenticated — нет.
create or replace function public.get_integration_secret_service(p_owner uuid, p_kind text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  k text;
  v text;
begin
  select value into k from public.integration_secret_keys where name = 'integration_default';
  select pgp_sym_decrypt(ciphertext, k) into v
    from public.integration_secrets
   where owner_id = p_owner and kind = p_kind;
  return case when v is null then null else v::jsonb end;
end $$;

revoke all on function public.save_integration_secret(text, jsonb) from public, anon;
revoke all on function public.get_integration_secret(text) from public, anon;
revoke all on function public.delete_integration_secret(text) from public, anon;
revoke all on function public.get_integration_secret_service(uuid, text) from public, anon, authenticated;
grant execute on function public.save_integration_secret(text, jsonb) to authenticated;
grant execute on function public.get_integration_secret(text) to authenticated;
grant execute on function public.delete_integration_secret(text) to authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.get_integration_secret_service(uuid, text) to service_role;
  end if;
end $$;

-- Проверка: объекты созданы
select name, exists (
  select 1 from information_schema.tables where table_schema = 'public' and table_name = name
) as present
from unnest(array['integration_secrets', 'integration_secret_keys']) as name
order by name;
