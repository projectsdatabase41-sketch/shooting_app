import { app, BrowserWindow, ipcMain } from 'electron'
import * as path from 'node:path'
import { NexusCore } from './core'

/**
 * Окно Nexus Desktop.
 *
 * MVP (первый релиз по документу):
 * - одно окно с кастомной шапкой (свернуть/развернуть/закрыть, перетаскивание);
 * - слева боковая навигация, справа контент;
 * - health-check ядра в статусной строке — видно, что Cordis поднялся.
 *
 * Flutter-слой подключается позже: сначала окно и ядро, потом мост.
 */
const core = new NexusCore()

function createWindow(): BrowserWindow {
  const win = new BrowserWindow({
    width: 1280,
    height: 800,
    minWidth: 960,
    minHeight: 600,
    frame: true,
    backgroundColor: '#0B0D10',
    title: 'Nexus',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  })
  require('node:fs').appendFileSync('D:/work/nexus-main.err', 'window created, loading file\n')
  win.loadFile(path.join(__dirname, 'renderer', 'index.html'))
  win.webContents.on('did-finish-load', () =>
      require('node:fs').appendFileSync('D:/work/nexus-main.err', 'renderer loaded\n'))
  win.webContents.on('did-fail-load', (_e, code, desc) =>
      require('node:fs').appendFileSync('D:/work/nexus-main.err', 'load failed ' + code + ' ' + desc + '\n'))
  return win
}

process.on('uncaughtException', (e) => {
  console.error('uncaught', e)
  require('node:fs').appendFileSync('D:/work/nexus-main.err', String(e) + '\n' + (e as Error).stack + '\n')
})

app.whenReady().then(async () => {
  await core.load()
  ipcMain.handle('nexus:status', () => core.status())
  // Режим разработчика — переменная окружения NEXUS_DEV=1.
  ipcMain.handle('nexus:devMode', () => process.env.NEXUS_DEV === '1')
  // Отзыв из окна: пишем в файл рядом с папкой профиля (потом уедет в базу).
  ipcMain.handle('nexus:feedback', (_e, text: unknown) => {
    const line = JSON.stringify({ at: new Date().toISOString(), text: String(text ?? '').slice(0, 2000) })
    require('node:fs').appendFileSync(path.join(app.getPath('userData'), 'feedback.jsonl'), line + '\n')
    return true
  })
  createWindow()

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow()
  })
})

app.on('window-all-closed', async () => {
  await core.dispose()
  if (process.platform !== 'darwin') app.quit()
})
