// Nexus: серверный (второй) исполнитель очереди `drive_archive_queue`.
//
// Детерминированный алгоритм, НЕ ИИ: берёт pending/failed строки, у которых
// есть зашифрованный резерв ключей Google Диска (integration_secrets,
// читается только service_role через get_integration_secret_service),
// скачивает файл из Supabase Storage (bucket inbox-files), загружает его на
// Google Диск через мост Apps Script (папка folder_path, имя file_name),
// патчит очередь и inbox_files (archived, drive_file_id, drive_url), удаляет
// объект Storage. Ошибка → failed, attempts, next_retry_at (backoff), last_error.
// Работает, даже когда телефон недоступен. Файлы с destination='device'
// (Диск не подключён) обрабатывает телефонный воркер.
//
// Деплой: supabase functions deploy inbox-archive --project-ref <ref>
// Секреты функции: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (есть по умолчанию),
// CRON_SECRET (свой), можно задать supabase secrets set CRON_SECRET=...
// Вызов по расписанию (pg_cron + pg_net или внешний cron):
//   POST <functions-url>/inbox-archive   header: x-cron-secret: <CRON_SECRET>

import { createClient } from 'jsr:@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'content-type, x-cron-secret, authorization',
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', ...cors },
  });
}

function b64(bytes: Uint8Array): string {
  let s = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    s += String.fromCharCode(...bytes.subarray(i, i + chunk));
  }
  return btoa(s);
}

/** Один вызов моста Apps Script (тот же протокол, что GDriveService._call). */
async function bridgeCall(
  url: string,
  secret: string,
  action: string,
  payload: Record<string, unknown> = {},
): Promise<any> {
  let res = await fetch(url, {
    method: 'POST',
    redirect: 'manual',
    headers: { 'Content-Type': 'text/plain;charset=utf-8' },
    body: JSON.stringify({ secret, action, ...payload }),
  });
  let hops = 0;
  while ([301, 302, 303, 307, 308].includes(res.status) && hops++ < 5) {
    const loc = res.headers.get('location');
    if (!loc) break;
    res = await fetch(loc, { redirect: 'manual' });
  }
  const text = await res.text();
  if (res.status !== 200) throw new Error('Google Drive bridge HTTP ' + res.status);
  let body: any;
  try {
    body = JSON.parse(text);
  } catch (_) {
    throw new Error('Мост вернул не JSON — проверьте адрес и доступ «Все» у развёртывания');
  }
  if (body?.ok !== true) throw new Error('bridge: ' + String(body?.error ?? 'unknown'));
  return body.data;
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  const cronSecret = Deno.env.get('CRON_SECRET') ?? '';
  if (cronSecret) {
    const given = req.headers.get('x-cron-secret') ?? '';
    const auth = req.headers.get('authorization') ?? '';
    const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    if (given !== cronSecret && !(service && auth === `Bearer ${service}`)) {
      return json({ ok: false, error: 'forbidden' }, 403);
    }
  }

  const url = Deno.env.get('SUPABASE_URL')!;
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const admin = createClient(url, key, { auth: { persistSession: false } });

  const nowIso = new Date().toISOString();
  const { data: queue, error: qErr } = await admin
    .from('drive_archive_queue')
    .select('*')
    .eq('destination', 'drive')
    .in('status', ['pending', 'failed'])
    .lte('next_retry_at', nowIso)
    .order('created_at', { ascending: true })
    .limit(10);
  if (qErr) return json({ ok: false, error: qErr.message }, 500);

  let done = 0;
  for (const row of queue ?? []) {
    const id = Number(row.id);
    const fileId = String(row.file_id ?? '');
    const attempts = (Number(row.attempts) || 0) + 1;
    try {
      const { data: cfg, error: cfgErr } = await admin.rpc(
        'get_integration_secret_service',
        { p_owner: row.owner_id, p_kind: 'gdrive' },
      );
      if (cfgErr) throw new Error(cfgErr.message);
      if (!cfg || !String(cfg.url ?? '').startsWith('https://') || !cfg.secret) {
        // Нет резерва ключей этого владельца — обработает телефон.
        continue;
      }
      const { data: file, error: fErr } = await admin
        .from('inbox_files')
        .select('*')
        .eq('id', fileId)
        .limit(1)
        .single();
      if (fErr || !file) throw new Error('файл не найден в inbox_files');
      if (!file.storage_path) throw new Error('нет storage_path у файла');

      const { data: blob, error: dErr } = await admin.storage
        .from('inbox-files')
        .download(file.storage_path);
      if (dErr || !blob) throw new Error('Storage download: ' + (dErr?.message ?? 'empty'));
      const bytes = new Uint8Array(await blob.arrayBuffer());

      const folder = await bridgeCall(
        String(cfg.url),
        String(cfg.secret),
        'ensurePath',
        { path: row.folder_path || 'Nexus/Разное' },
      );
      const name = String(row.file_name || file.original_name || 'файл');
      const item = await bridgeCall(String(cfg.url), String(cfg.secret), 'put', {
        parentId: String(folder?.id ?? ''),
        name,
        mime: String(file.mime || 'application/octet-stream'),
        b64: b64(bytes),
      });
      if (!item?.id) throw new Error('Drive не вернул id файла');
      const at = new Date().toISOString();
      await admin
        .from('drive_archive_queue')
        .update({
          status: 'archived',
          attempts,
          drive_file_id: String(item.id),
          drive_url: String(item.url ?? ''),
          archived_at: at,
          last_error: '',
        })
        .eq('id', id);
      await admin
        .from('inbox_files')
        .update({
          status: 'archived',
          drive_file_id: String(item.id),
          drive_url: String(item.url ?? ''),
          archived_at: at,
          updated_at: at,
        })
        .eq('id', fileId);
      // Файл перемещён на Диск — буфер Storage больше не нужен.
      await admin.storage.from('inbox-files').remove([file.storage_path]);
      done++;
    } catch (e) {
      const backoffMin = Math.min(60, 1 << Math.min(attempts, 6));
      const msg = String((e as Error)?.message ?? e).slice(0, 500);
      await admin
        .from('drive_archive_queue')
        .update({
          status: 'failed',
          attempts,
          next_retry_at: new Date(Date.now() + backoffMin * 60000).toISOString(),
          last_error: msg,
        })
        .eq('id', id);
    }
  }
  return json({ ok: true, processed: done, checked: (queue ?? []).length });
});
