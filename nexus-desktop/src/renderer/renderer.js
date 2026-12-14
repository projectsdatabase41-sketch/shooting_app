/**
 * Скрипт окна: только мост `window.nexus` из preload.
 * Никаких узловых модулей — окно в песочнице.
 */
const statusEl = document.getElementById('status')
const platformEl = document.getElementById('platform')
const versionEl = document.getElementById('version')

async function refresh() {
  try {
    const s = await window.nexus.status()
    statusEl.className = 'status ok'
    statusEl.innerHTML =
      `<span class="lamp"></span>ядро Cordis · плагинов ${s.plugins}`
    platformEl.textContent = `Платформа: ${window.nexus.platform}`
    versionEl.textContent = `Electron ${window.nexus.version} · ядро с ${new Date(s.startedAt).toLocaleTimeString()}`
  } catch (e) {
    statusEl.className = 'status'
    statusEl.innerHTML = '<span class="lamp"></span>ядро не ответило'
    platformEl.textContent = String(e)
  }
}

refresh()
setInterval(refresh, 5000)

// Кнопка отзывов: в режиме разработчика видна, нажатие — форма-заглушка.
const fab = document.getElementById('feedback-fab')
window.nexus.devMode().then((on) => {
  if (on && fab) {
    fab.hidden = false
    fab.addEventListener('click', () => {
      const msg = prompt('Отзыв (режим разработчика):')
      if (msg && msg.trim()) window.nexus.sendFeedback(msg.trim())
    })
  }
})