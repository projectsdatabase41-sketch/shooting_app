-- Отзыв 32: вложения в сообщениях чата с домашним ПК (фото, файлы, голосовые).
-- attachments jsonb: [{kind: 'image'|'file'|'audio', name, mime, data: base64, seconds?}]
-- Применяется к уже существующей базе; для новой — колонка есть в home-pc.sql.

alter table public.pc_messages
  add column if not exists attachments jsonb not null default '[]'::jsonb;

notify pgrst, 'reload schema';
