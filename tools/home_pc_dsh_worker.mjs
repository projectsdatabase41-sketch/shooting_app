#!/usr/bin/env node
// Home PC worker for DeepSeek Harness (DSH).
//
// Speaks the same pc_* protocol as the Nexus PC app ("Домашний ПК"):
//   pc_poll(token)  -> pending phone tasks (marked running)
//   pc_reply(token, message_id, content, trace, error) -> assistant reply
// so the phone's «Домашний ПК» chat gets an answer from this PC.
//
// This worker answers through the DeepSeek API (DEEPSEEK_API_KEY from
// ~/.dsh/.credentials.yaml, model deepseek-chat) — it does NOT run inside a
// DSH session and has no access to DSH tools / files / workspace. It is the
// "assistant chat" endpoint; a full DSH session bridge needs a DSH plugin.
//
// Config:  ~/.dsh/home-pc-worker.json  {url, anonKey, hostId, token, name, model?}
// Log:     ~/.dsh/home-pc-worker.log
// Run:     node tools/home_pc_dsh_worker.mjs          (loop every 3 s)
//          node tools/home_pc_dsh_worker.mjs --once   (one poll, then exit)
import * as fs from 'node:fs'
import * as os from 'node:os'
import * as path from 'node:path'

const home = os.homedir()
const dshDir = process.env.DSH_HOME || path.join(home, '.dsh')
const cfgPath = process.env.HOME_PC_WORKER_CONFIG || path.join(dshDir, 'home-pc-worker.json')
const logPath = process.env.HOME_PC_WORKER_LOG || path.join(dshDir, 'home-pc-worker.log')
const once = process.argv.includes('--once')

const cfg = JSON.parse(fs.readFileSync(cfgPath, 'utf8'))
if (!cfg?.url || !cfg?.anonKey || !cfg?.token) {
  console.error('home-pc worker: bad config', cfgPath)
  process.exit(2)
}

function cred(name) {
  try {
    const lines = fs.readFileSync(path.join(dshDir, '.credentials.yaml'), 'utf8').split(/\r?\n/)
    for (const line of lines) {
      const m = line.match(new RegExp('^\\s{2}' + name + ':\\s*(.+?)\\s*$'))
      if (m) return m[1].replace(/^['"]|['"]$/g, '')
    }
  } catch { /* ignore */ }
  return ''
}

const apiKey = process.env.DEEPSEEK_API_KEY || cred('DEEPSEEK_API_KEY')
const apiBase = (process.env.DEEPSEEK_BASE_URL || 'https://api.deepseek.com').replace(/\/+$/, '')
const model = process.env.HOME_PC_MODEL || cfg.model || 'deepseek-chat'
if (!apiKey) { console.error('home-pc worker: DEEPSEEK_API_KEY is missing'); process.exit(2) }

function log(text) {
  try { fs.appendFileSync(logPath, new Date().toISOString() + ' ' + text + '\n') } catch { /* ignore */ }
}

async function rpc(fn, body) {
  const res = await fetch(`${cfg.url}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: { apikey: cfg.anonKey, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(20000),
  })
  const text = await res.text()
  let json = null
  try { json = JSON.parse(text) } catch { /* non-JSON */ }
  if (!res.ok) throw new Error(json?.message || `HTTP ${res.status}`)
  return json
}

const SYSTEM = [
  'Ты — DeepSeek Harness, ИИ-ассистент на домашнем ПК пользователя.',
  'Пользователь пишет тебе из чата «Домашний ПК» на телефоне; твой ответ появится в том же чате и сохранится в истории.',
  'Отвечай по-русски (или на языке сообщения), кратко и по делу, без лишних вступлений.',
  'Ты работаешь через API и не имеешь доступа к файлам, программам и инструментам этого ПК — если задание требует действий на компьютере, честно скажи об этом и объясни, что нужно сделать в самом DeepSeek Harness.',
].join('\n')

async function ask(content) {
  const res = await fetch(`${apiBase}/chat/completions`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      model,
      messages: [
        { role: 'system', content: SYSTEM },
        { role: 'user', content },
      ],
      max_tokens: 1400,
      temperature: 0.5,
    }),
    signal: AbortSignal.timeout(90000),
  })
  const text = await res.text()
  let json = null
  try { json = JSON.parse(text) } catch { /* non-JSON */ }
  if (!res.ok) throw new Error(json?.error?.message || json?.message || `DeepSeek HTTP ${res.status}`)
  return String(json?.choices?.[0]?.message?.content || '')
}

let busy = false
async function tick() {
  if (busy) return
  busy = true
  try {
    const rows = await rpc('pc_poll', { p_token: cfg.token })
    for (const row of Array.isArray(rows) ? rows : []) {
      if (!row?.message_id) continue
      let content = ''
      let error = false
      try {
        content = await ask(String(row.content || ''))
        if (!content.trim()) { content = '(пустой ответ модели)'; error = true }
      } catch (e) {
        content = String(e?.message || e).slice(0, 2000)
        error = true
      }
      try {
        await rpc('pc_reply', {
          p_token: cfg.token,
          p_message_id: row.message_id,
          p_content: content.slice(0, 20000),
          p_trace: [],
          p_error: error,
        })
      } catch (e) {
        log(`reply failed for ${row.message_id}: ${String(e?.message || e)}`)
      }
      log(`task ${row.message_id}: ${error ? 'error' : 'ok'} (${content.length} chars)`)
    }
  } catch (e) {
    log('poll: ' + String(e?.message || e))
  } finally {
    busy = false
  }
}

if (once) {
  await tick()
} else {
  log('worker started')
  const loop = async () => { await tick(); setTimeout(loop, 3000) }
  loop()
}
