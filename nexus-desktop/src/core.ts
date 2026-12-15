import { Context } from 'cordis'
import { DatabaseSync } from 'node:sqlite'
import * as fs from 'node:fs'

/**
 * Ядро Nexus Desktop (документ docs/desktop-2026-12-13.md).
 *
 * Всё есть плагин Cordis: `data` читает личную SQLite-базу приложения
 * (тот же файл, что пишет Flutter-версия), `stats` считает сводки,
 * `assistant` отвечает по локальным данным. При выгрузке ядра службы
 * снимаются, соединение с базой закрывается.
 */

export interface SessionRow {
  id: string
  exercise: string
  code: string
  status: string
  startedAt: string | null
  finishedAt: string | null
  shots: number
  avg: number | null
  best: number | null
  series: number
}

export interface ShotRow {
  shot: number
  series: number
  x: number
  y: number
  score: number | null
  counts: number
  trashed: number
}

export interface ExerciseRow {
  id: string
  code: string
  name: string
  face: string
  totalShots: number
  seriesSize: number
}

export interface TargetFace {
  code: string
  name: string
  distanceM: number
  caliberMm: number
  bullseyeMm: number
  blankMm: number
}

export interface SessionDetail extends SessionRow {
  face: TargetFace | null
  shotsRows: ShotRow[]
  comments: Array<{ role: string; text: string; at: string; series: number | null }>
}

export interface DeskStatus {
  ready: boolean
  plugins: string[]
  startedAt: string
  version: string
}

function num(v: unknown): number | null {
  return typeof v === 'number' && Number.isFinite(v) ? v : null
}

/** Служба `data`: чтение SQLite приложения. Только SELECT — чужой файл не портим. */
export class DataService {
  readonly dbPath: string
  readonly dbSizeBytes: number
  private db: DatabaseSync | null = null
  readonly error: string | null = null

  constructor(dbPath: string) {
    this.dbPath = dbPath
    try {
      if (!fs.existsSync(dbPath)) {
        throw new Error('База ещё не создана: приложение Flutter не запускалось')
      }
      this.db = new DatabaseSync(dbPath, { readOnly: true })
      this.dbSizeBytes = fs.statSync(dbPath).size
    } catch (e) {
      this.error = e instanceof Error ? e.message : String(e)
      this.dbSizeBytes = 0
    }
  }

  close(): void {
    try {
      this.db?.close()
    } catch {}
    this.db = null
  }

  get ready(): boolean {
    return this.db !== null
  }

  private all(sql: string, params: Array<string | number | null> = []): any[] {
    if (!this.db) return []
    try {
      return this.db.prepare(sql).all(...params) as any[]
    } catch {
      return []
    }
  }

  private one(sql: string, params: Array<string | number | null> = []): any {
    if (!this.db) return null
    try {
      return this.db.prepare(sql).get(...params)
    } catch {
      return null
    }
  }

  /** Список тренировок со счётчиками выстрелов (без удалённых). */
  sessions(limit = 200): SessionRow[] {
    const rows = this.all(
      `SELECT s.id, s.started_at, s.finished_at, s.status,
        COALESCE(e.name, '') AS exercise, COALESCE(e.code, '') AS code,
        (SELECT COUNT(*) FROM shots sh WHERE sh.session_id = s.id
           AND sh.is_trashed = 0 AND sh.counts = 1) AS shots,
        (SELECT AVG(sh.score) FROM shots sh WHERE sh.session_id = s.id
           AND sh.is_trashed = 0 AND sh.counts = 1) AS avg,
        (SELECT MAX(sh.score) FROM shots sh WHERE sh.session_id = s.id
           AND sh.is_trashed = 0 AND sh.counts = 1) AS best,
        (SELECT COUNT(DISTINCT sh.series_no) FROM shots sh WHERE sh.session_id = s.id
           AND sh.is_trashed = 0 AND sh.counts = 1) AS series
        FROM training_sessions s
        LEFT JOIN exercises e ON e.id = s.exercise_id
        WHERE COALESCE(s.pending_delete, 0) = 0 AND COALESCE(s.local_hidden, 0) = 0
        ORDER BY COALESCE(s.started_at, s.finished_at, s.created_at) DESC
        LIMIT ?`,
      [limit],
    )
    return rows.map((r) => ({
      id: String(r.id),
      exercise: String(r.exercise ?? ''),
      code: String(r.code ?? ''),
      status: String(r.status ?? ''),
      startedAt: r.started_at ?? null,
      finishedAt: r.finished_at ?? null,
      shots: Number(r.shots ?? 0),
      avg: num(r.avg),
      best: num(r.best),
      series: Number(r.series ?? 0),
    }))
  }

  exercises(): ExerciseRow[] {
    return this.all(
      `SELECT e.id, e.code, e.name, e.target_face_code, e.total_shots, e.series_size
        FROM exercises e
        WHERE e.deleted_at IS NULL
        ORDER BY e.created_at, e.name`,
    ).map((r) => ({
      id: String(r.id),
      code: String(r.code ?? ''),
      name: String(r.name ?? ''),
      face: String(r.target_face_code ?? ''),
      totalShots: Number(r.total_shots ?? 0),
      seriesSize: Number(r.series_size ?? 0),
    }))
  }

  faces(): Record<string, TargetFace> {
    const out: Record<string, TargetFace> = {}
    for (const r of this.all(`SELECT * FROM target_faces`)) {
      out[String(r.code)] = {
        code: String(r.code),
        name: String(r.name ?? ''),
        distanceM: Number(r.distance_m ?? 0),
        caliberMm: Number(r.caliber_mm ?? 0),
        bullseyeMm: Number(r.bullseye_diameter_mm ?? 0),
        blankMm: Number(r.blank_size_mm ?? 0),
      }
    }
    return out
  }

  sessionDetail(id: string): SessionDetail | null {
    const rows = this.sessions(1000)
    const base = rows.find((r) => r.id === id)
    if (!base) return null
    const s = this.one(
      `SELECT s.id, s.started_at, s.finished_at, s.status, s.target_face_code,
        COALESCE(e.name, '') AS exercise, COALESCE(e.code, '') AS code
        FROM training_sessions s LEFT JOIN exercises e ON e.id = s.exercise_id
        WHERE s.id = ?`,
      [id],
    )
    const shotsRows: ShotRow[] = this.all(
      `SELECT shot_number, series_no, x_mm, y_mm, score, counts, is_trashed
        FROM shots WHERE session_id = ? AND is_trashed = 0
        ORDER BY COALESCE(series_no, 0), COALESCE(shot_number, 0)`,
      [id],
    ).map((r) => ({
      shot: Number(r.shot_number ?? 0),
      series: Number(r.series_no ?? 0),
      x: Number(r.x_mm ?? 0),
      y: Number(r.y_mm ?? 0),
      score: num(r.score),
      counts: Number(r.counts ?? 0),
      trashed: Number(r.is_trashed ?? 0),
    }))
    const comments = this.all(
      `SELECT level, shot_id, series_no, author_role, text, created_at
        FROM comments WHERE session_id = ? ORDER BY created_at`,
      [id],
    ).map((r) => ({
      role: String(r.author_role ?? ''),
      text: String(r.text ?? ''),
      at: String(r.created_at ?? ''),
      series: r.series_no == null ? null : Number(r.series_no),
    }))
    const face = s?.target_face_code ? this.faces()[String(s.target_face_code)] ?? null : null
    return { ...base, face, shotsRows, comments }
  }

  bundle(): Record<string, any> {
    const overview = this.overview()
    return {
      ready: this.ready,
      error: this.error,
      dbPath: this.dbPath,
      dbSizeBytes: this.dbSizeBytes,
      overview,
      sessions: this.sessions(100),
      exercises: this.exercises(),
      inbox: this.inbox(100),
      reminders: this.reminders(),
      workouts: this.workouts(100),
      meals: this.meals(100),
      selfReports: this.selfReports(30),
      medical: this.medical(100),
      notes: this.notes(100),
      knowledge: this.knowledge(100),
      chats: this.chats(),
      finals: this.finals(50),
      services: this.services(50),
      comments: this.comments(100),
      tables: this.tables(),
    }
  }

  overview(): Record<string, any> {
    const c = (sql: string) => Number(this.one(sql)?.n ?? 0)
    const sessions = this.sessions(100)
    const allWithAvg = sessions.filter((s) => s.avg != null)
    const avg = allWithAvg.length
      ? allWithAvg.reduce((a, s) => a + (s.avg ?? 0), 0) / allWithAvg.length
      : null
    const best = sessions.reduce<number | null>(
      (a, s) => (s.best != null && (a == null || s.best > a) ? s.best : a),
      null,
    )
    return {
      sessions: sessions.length,
      shots: c(`SELECT COUNT(*) AS n FROM shots WHERE COALESCE(is_trashed, 0) = 0 AND COALESCE(counts, 1) = 1`),
      exercises: c(`SELECT COUNT(*) AS n FROM exercises WHERE deleted_at IS NULL`),
      inboxUnread: c(`SELECT COUNT(*) AS n FROM health_inbox WHERE status IN ('new','parsed_failed')`),
      inbox: c(`SELECT COUNT(*) AS n FROM health_inbox`),
      notes: c(`SELECT COUNT(*) AS n FROM training_notes WHERE COALESCE(is_trashed, 0) = 0`),
      workouts: c(`SELECT COUNT(*) AS n FROM fitness_workouts WHERE deleted_at IS NULL`),
      meals: c(`SELECT COUNT(*) AS n FROM nutrition_meals WHERE deleted_at IS NULL`),
      medical: c(`SELECT COUNT(*) AS n FROM health_records`),
      reminders: c(`SELECT COUNT(*) AS n FROM reminders WHERE enabled = 1`),
      chats: c(`SELECT COUNT(*) AS n FROM chat_contacts`),
      messages: c(`SELECT COUNT(*) AS n FROM chat_local_messages`),
      finals: c(`SELECT COUNT(*) AS n FROM finals_runs`),
      knowledge: c(`SELECT COUNT(*) AS n FROM ai_knowledge_docs`),
      avg,
      best,
      lastSession: sessions[0] ?? null,
      recent: sessions.slice(0, 6),
      // Средний результат по дням (для мини-графика на главной).
      trend: sessions
        .filter((s) => s.avg != null)
        .slice(0, 12)
        .reverse()
        .map((s) => ({ date: s.startedAt ?? s.finishedAt ?? '', avg: s.avg ?? 0, id: s.id })),
    }
  }

  tables(): Array<{ name: string; rows: number }> {
    const names = this.all(
      `SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name`,
    ).map((r) => String(r.name))
    return names.map((name) => {
      let rows = 0
      try {
        rows = Number(this.one(`SELECT COUNT(*) AS n FROM "${name.replace(/"/g, '""')}"`)?.n ?? 0)
      } catch {}
      return { name, rows }
    })
  }

  inbox(limit = 100): any[] {
    return this.all(
      `SELECT id, created_at, source, raw_text, status, kind, space
        FROM health_inbox ORDER BY created_at DESC LIMIT ?`,
      [limit],
    )
  }

  reminders(): any[] {
    return this.all(`SELECT id, title, hour, minute, enabled, weekdays FROM reminders ORDER BY hour, minute`)
  }

  workouts(limit = 100): any[] {
    return this.all(
      `SELECT id, occurred_at, title, sets, reps, weight_kg, rpe, duration_min, activity
        FROM fitness_workouts WHERE deleted_at IS NULL ORDER BY occurred_at DESC LIMIT ?`,
      [limit],
    )
  }

  meals(limit = 100): any[] {
    return this.all(
      `SELECT id, occurred_at, description, grams, kcal, protein_g, fat_g, carbs_g
        FROM nutrition_meals WHERE deleted_at IS NULL ORDER BY occurred_at DESC LIMIT ?`,
      [limit],
    )
  }

  selfReports(limit = 30, from?: string): any[] {
    if (from) {
      return this.all(
        `SELECT * FROM self_reports WHERE day >= ? ORDER BY day DESC LIMIT ?`,
        [from, limit],
      )
    }
    return this.all(`SELECT * FROM self_reports ORDER BY day DESC LIMIT ?`, [limit])
  }

  medical(limit = 100): any[] {
    return this.all(
      `SELECT id, occurred_at, discipline, kind, title, note, source, dose, frequency, days
        FROM health_records ORDER BY occurred_at DESC LIMIT ?`,
      [limit],
    )
  }

  notes(limit = 100): any[] {
    return this.all(
      `SELECT id, topic, body, created_at, updated_at FROM training_notes
        WHERE COALESCE(is_trashed, 0) = 0 ORDER BY COALESCE(updated_at, created_at) DESC LIMIT ?`,
      [limit],
    )
  }

  knowledge(limit = 100): any[] {
    return this.all(
      `SELECT id, title, file_name, created_at FROM ai_knowledge_docs ORDER BY created_at DESC LIMIT ?`,
      [limit],
    )
  }

  chats(): { contacts: any[]; messages: any[] } {
    const contacts = this.all(
      `SELECT id, nickname, chat_code, avatar_base64, about, kind FROM chat_contacts ORDER BY added_at DESC LIMIT 100`,
    )
    const messages = this.all(
      `SELECT m.id, m.contact_id, m.direction, m.text, m.msg_type, m.created_at, c.nickname
        FROM chat_local_messages m LEFT JOIN chat_contacts c ON c.id = m.contact_id
        ORDER BY m.created_at DESC LIMIT 200`,
    )
    return { contacts, messages }
  }

  finals(limit = 50): any[] {
    return this.all(
      `SELECT id, format_id, finished_at, user_place, user_total FROM finals_runs
        ORDER BY finished_at DESC LIMIT ?`,
      [limit],
    )
  }

  services(limit = 50): any[] {
    return this.all(`SELECT id, name, icon_name, url, method FROM custom_services ORDER BY created_at DESC LIMIT ?`, [limit])
  }

  comments(limit = 100): any[] {
    return this.all(
      `SELECT c.id, c.session_id, c.level, c.series_no, c.author_role, c.text, c.created_at,
        COALESCE(e.name, '') AS exercise
        FROM comments c LEFT JOIN training_sessions s ON s.id = c.session_id
        LEFT JOIN exercises e ON e.id = s.exercise_id
        ORDER BY c.created_at DESC LIMIT ?`,
      [limit],
    )
  }

  /** Поиск по локальным данным: упражнения, тренировки, заметки, записи. */
  search(q: string): Array<{ group: string; title: string; subtitle: string; action: any }> {
    const s = q.trim().toLowerCase()
    if (s.length < 2) return []
    const like = `%${s}%`
    const out: Array<{ group: string; title: string; subtitle: string; action: any }> = []
    for (const e of this.exercises()) {
      if (e.name.toLowerCase().includes(s) || e.code.toLowerCase().includes(s)) {
        out.push({ group: 'Упражнение', title: e.name, subtitle: `код ${e.code} · ${e.totalShots} выстрелов`, action: { open: 'exercises' } })
      }
    }
    for (const x of this.sessions(50)) {
      if (x.exercise.toLowerCase().includes(s) || x.code.toLowerCase().includes(s)) {
        out.push({ group: 'Тренировка', title: `${x.exercise} · ${fmtDate(x.startedAt)}`, subtitle: `${x.shots} выстр. · средний ${x.avg?.toFixed(2) ?? '—'}`, action: { open: 'session', id: x.id } })
      }
    }
    for (const n of this.notes(50)) {
      const body = String(n.body ?? '')
      if (String(n.topic ?? '').toLowerCase().includes(s) || body.toLowerCase().includes(s)) {
        out.push({ group: 'Заметка', title: String(n.topic ?? 'без темы'), subtitle: body.slice(0, 80), action: { space: 'knowledge', section: 'knowledge-notes' } })
      }
    }
    for (const n of this.inbox(50)) {
      const t = String(n.raw_text ?? '')
      if (t.toLowerCase().includes(s)) {
        out.push({ group: 'Запись', title: t.slice(0, 60), subtitle: String(n.status ?? ''), action: { space: 'knowledge', section: 'knowledge-notes' } })
      }
    }
    for (const c of this.chats().contacts) {
      if (String(c.nickname ?? '').toLowerCase().includes(s)) {
        out.push({ group: 'Контакт', title: String(c.nickname ?? ''), subtitle: String(c.about ?? '').slice(0, 60), action: { space: 'communication', section: 'comm-chats' } })
      }
    }
    return out.slice(0, 30)
  }

  /** Диагностика для раздела «Разработчик → Тесты». */
  diagnostics(): Record<string, any> {
    const checks: Array<{ name: string; ok: boolean; detail: string }> = []
    checks.push({ name: 'База данных', ok: this.ready, detail: this.error ?? this.dbPath })
    if (this.db) {
      const ic = this.one('PRAGMA integrity_check')
      const val = ic ? Object.values(ic)[0] : ''
      checks.push({ name: 'Целостность SQLite', ok: String(val) === 'ok', detail: String(val) })
      const tables = this.tables()
      checks.push({ name: 'Таблиц найдено', ok: tables.length > 0, detail: String(tables.length) })
      checks.push({ name: 'Тренировок', ok: true, detail: String(this.sessions(1000).length) })
    } else {
      checks.push({ name: 'Таблицы', ok: false, detail: 'база недоступна' })
    }
    return { checks, at: new Date().toISOString() }
  }
}

function fmtDate(v: string | null): string {
  if (!v) return '—'
  const d = new Date(v)
  if (Number.isNaN(d.getTime())) return v.slice(0, 10)
  const p = (n: number) => String(n).padStart(2, '0')
  return `${p(d.getDate())}.${p(d.getMonth() + 1)}.${d.getFullYear()}`
}

/** Локальный ассистент: отвечает по данным базы, без сети и ключей. */
export class AssistantService {
  constructor(private data: DataService) {}

  answer(question: string, context?: string): { text: string; local: boolean } {
    const q = question.toLowerCase()
    const o = this.data.overview()
    const sessions = this.data.sessions(100)
    if (/средн|avg/.test(q)) {
      if (!o.avg) return { text: 'В базе пока нет выстрелов с оценками — нечего усреднять.', local: true }
      return { text: `Средний результат по ${sessions.filter((s) => s.avg != null).length} тренировкам — ${o.avg.toFixed(2)}. Лучший выстрел: ${o.best?.toFixed(1) ?? '—'}.`, local: true }
    }
    if (/сколько.*(трениров|занятий)|последн/.test(q)) {
      if (!o.lastSession) return { text: 'В базе пока нет тренировок.', local: true }
      const s = o.lastSession
      return { text: `Последняя тренировка: ${s.exercise || 'без упражнения'} ${fmtDate(s.startedAt ?? s.finishedAt)}, выстрелов ${s.shots}, средний ${s.avg?.toFixed(2) ?? '—'}. Всего тренировок: ${o.sessions}.`, local: true }
    }
    if (/запис|заметк|inbox/.test(q)) {
      return { text: `В базе ${o.inbox} записей, из них неразобранных — ${o.inboxUnread}; заметок к тренировкам: ${o.notes}.`, local: true }
    }
    if (/здоров|самочувств|давлен|нагрузк/.test(q)) {
      return { text: `Дневник здоровья: тренировок-нагрузок ${o.workouts}, приёмов пищи ${o.meals}, медзаписей ${o.medical}. Раздел «Здоровье» покажет детали.`, local: true }
    }
    if (/сервер|ядр|cordis|плагин|ошибк/.test(q)) {
      return { text: 'Ядро Cordis работает локально. Подробности в «Разработчик → Тесты»: проверка базы и целостности.', local: true }
    }
    if (/привет|здравств/.test(q)) {
      return { text: 'Привет! Я локальный ассистент Nexus. Могу посчитать средний результат, последнюю тренировку, записи и здоровье по локальной базе.', local: true }
    }
    return {
      text: 'Я пока работаю только по локальной базе (без сети): спросите про средний результат, последнюю тренировку, записи или здоровье. Подключение модели ИИ — следующий шаг.',
      local: true,
    }
  }
}

function makePlugin(name: string, apply: (ctx: Context) => void) {
  return {
    name: `nexus-${name}`,
    apply(ctx: Context) {
      apply(ctx)
    },
  }
}

export class NexusCore {
  readonly ctx: Context
  private startedAt = new Date().toISOString()
  private fibers: Array<{ dispose: () => Promise<void> }> = []
  private pluginNames: string[] = []
  private services = new Map<string, any>()
  private data: DataService | null = null
  readonly version: string

  constructor(private dbPath: string, version: string) {
    this.ctx = new Context()
    this.version = version
  }

  async load(): Promise<void> {
    const data = new DataService(this.dbPath)
    this.data = data
    const assistant = new AssistantService(data)
    // Реестр служб ведёт само ядро: ctx.set у плагина живёт в его дочернем
    // контексте, а IPC зовёт службы с корня.
    this.services.set('data', data)
    const dataPlugin = makePlugin('data', (ctx) => {
      ctx.set('nexus.data', data)
    })
    this.fibers.push(this.ctx.registry.plugin(dataPlugin))
    this.pluginNames.push(dataPlugin.name)
    this.services.set('assistant', assistant)
    const assistantPlugin = makePlugin('assistant', (ctx) => {
      ctx.set('nexus.assistant', assistant)
    })
    this.fibers.push(this.ctx.registry.plugin(assistantPlugin))
    this.pluginNames.push(assistantPlugin.name)
    for (const name of ['sync', 'contracts', 'plugins']) {
      const p = makePlugin(name, (ctx) => {
        const svc = { name, healthy: true }
        ctx.set(`nexus.${name}`, svc)
        this.services.set(name, svc)
      })
      this.fibers.push(this.ctx.registry.plugin(p))
      this.pluginNames.push(p.name)
    }
  }

  status(): DeskStatus {
    return {
      ready: this.data?.ready ?? false,
      plugins: this.pluginNames,
      startedAt: this.startedAt,
      version: this.version,
    }
  }

  /** Вызвать метод службы ядра (IPC). Возвращает data для сериализации. */
  invoke(service: string, method: string, args: unknown[] = []): unknown {
    if (!/^[a-zA-Z]+$/.test(service) || !/^[a-zA-Z]+$/.test(method)) {
      throw new Error('Недопустимый вызов службы')
    }
    // Службы зарегистрированы плагинами Cordis; храним их в реестре ядра
    // (контекст плагина — дочерний, родитель его свойства не видит).
    const svc = this.services.get(service) as Record<string, unknown> | undefined
    if (!svc) throw new Error(`Служба не найдена: ${service}`)
    const fn = svc[method]
    if (typeof fn !== 'function') throw new Error(`Метод не найден: ${service}.${method}`)
    return (fn as (...a: unknown[]) => unknown).apply(svc, args)
  }

  async dispose(): Promise<void> {
    for (const f of [...this.fibers].reverse()) {
      try {
        await f.dispose()
      } catch {}
    }
    this.fibers.length = 0
    this.services.clear()
    this.data?.close()
    this.data = null
  }
}
