import { Context } from 'cordis'

/**
 * Ядро Nexus Desktop.
 *
 * Правила (документ `docs/desktop-2026-12-13.md`):
 * - ядро держит сессии, плагины, инструменты ИИ и доступ к личной базе;
 * - Flutter-слой только рисует и отдаёт команды, секретов у него нет;
 * - всё, что может сломаться, живёт в плагине с обратимыми эффектами
 *   (Cordis снимает таймеры и слушатели при выгрузке).
 */
export class NexusCore {
  readonly ctx: Context

  constructor() {
    this.ctx = new Context()
  }

  /** Статус для health-check и окна «Диагностика». */
  status(): { ready: boolean; plugins: number; startedAt: string } {
    return {
      ready: true,
      // Минус корневой fiber: считаем только загруженные плагины.
      plugins: Math.max(0, [...this.ctx.registry.values()].length - 1),
      startedAt: this.startedAt,
    }
  }

  private startedAt = new Date().toISOString()

  /** Загружает плагины ядра. Порядок важен: база раньше инструментов. */
  async load(): Promise<void> {
    this.fibers.push(this.ctx.registry.plugin(placeholderPlugin('data')))
    this.fibers.push(this.ctx.registry.plugin(placeholderPlugin('sync')))
    this.fibers.push(this.ctx.registry.plugin(placeholderPlugin('contracts')))
  }

  /** Загруженные плагины — нужны для корректной выгрузки ядра. */
  private readonly fibers: Array<{ dispose: () => Promise<void> }> = []

  async dispose(): Promise<void> {
    // Cordis снимает эффекты плагина при его выгрузке — по одному, в обратном
    // порядке загрузки.
    for (const f of [...this.fibers].reverse()) {
      await f.dispose()
    }
    this.fibers.length = 0
  }
}

/**
 * Заглушка плагина: даёт структуру, в которую дальше кладутся настоящие
 * сервисы. Выгрузка через `ctx.dispose()` снимает всё, что плагин завёл.
 */
function placeholderPlugin(name: string) {
  return {
    name: `nexus-${name}`,
    apply(ctx: Context) {
      ctx.set(`nexus.${name}`, { name, healthy: true })
    },
  }
}
