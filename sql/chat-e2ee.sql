-- E2EE-инфраструктура публичного чата (фаза 1, без интеграции в UI).
-- Хранит ТОЛЬКО публичные ключи устройств и обёрнутые (wrapped) ключи
-- чата: сами ключи чата и сообщения в открытом виде здесь не появляются.
-- Идемпотентно: файл можно накатывать повторно.

create table if not exists chat_e2ee_keys (
  user_id    text not null,
  device_id  text not null,
  public_key text not null,
  alg        text not null default 'x25519',
  updated_at timestamptz not null default now(),
  primary key (user_id, device_id)
);

create table if not exists chat_e2ee_members (
  chat_id     text not null,
  user_id     text not null,
  device_id   text not null,
  epoch       int not null default 0,
  wrapped_key text not null,
  created_at  timestamptz not null default now(),
  primary key (chat_id, user_id, device_id, epoch)
);

create index if not exists chat_e2ee_keys_user_idx on chat_e2ee_keys (user_id);
create index if not exists chat_e2ee_members_chat_idx
  on chat_e2ee_members (chat_id, user_id, epoch);

alter table chat_e2ee_keys enable row level security;
alter table chat_e2ee_members enable row level security;

-- Публичные ключи читают все залогиненные (нужны, чтобы обернуть ключ
-- чата для собеседника). Пишут только свои строки.
drop policy if exists chat_e2ee_keys_select on chat_e2ee_keys;
create policy chat_e2ee_keys_select on chat_e2ee_keys
  for select to authenticated using (true);

drop policy if exists chat_e2ee_keys_insert on chat_e2ee_keys;
create policy chat_e2ee_keys_insert on chat_e2ee_keys
  for insert to authenticated with check (user_id = auth.uid()::text);

drop policy if exists chat_e2ee_keys_update on chat_e2ee_keys;
create policy chat_e2ee_keys_update on chat_e2ee_keys
  for update to authenticated
  using (user_id = auth.uid()::text)
  with check (user_id = auth.uid()::text);

-- Обёрнутые ключи чата. wrapped_key зашифрован открытым ключом именно
-- того получателя, чья строка, — чужие строки читать бессмысленно,
-- поэтому select открыт для залогиненных (нужен и при ротации epoch).
-- Вставку не ограничиваем своим user_id: создатель ключа чата оборачивает
-- его сразу для ВСЕХ устройств участников.
drop policy if exists chat_e2ee_members_select on chat_e2ee_members;
create policy chat_e2ee_members_select on chat_e2ee_members
  for select to authenticated using (true);

drop policy if exists chat_e2ee_members_insert on chat_e2ee_members;
create policy chat_e2ee_members_insert on chat_e2ee_members
  for insert to authenticated with check (true);

notify pgrst, 'reload schema';
