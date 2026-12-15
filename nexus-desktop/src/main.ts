import { app, BrowserWindow, ipcMain, shell } from 'electron'
import * as path from 'node:path'
import { NexusCore } from './core'

/**
 * Nexus Desktop — окно и мост к ядру Cordis.
 *
 * Интерфейс полностью свой (renderer), без Flutter и старых мобильных
 * экранов. Ядро читает ту же локальную SQLite-базу, что пишет Flutter-
 * приложение, поэтому данные общие, а оформление — отдельное, под ПК.
 */

let core: NexusCore | null = null

function dbPath(): string {
  if (process.env.NEXUS_DB) return process.env.NEXUS_DB
  // Flutter path_provider на Windows: %APPDATA%\com.example\shooting_app\
  const appData = app.getPath('appData')
  return path.join(appData, 'com.example', 'shooting_app', 'shooting_app.sqlite3')
}

function createWindow(): BrowserWindow {
  const win = new BrowserWindow({
    width: 1440,
    height: 920,
    minWidth: 1100,
    minHeight: 700,
    backgroundColor: '#0F1115',
    title: 'Nexus Desktop',
    show: false,
    autoHideMenuBar: true,
    titleBarStyle: 'hidden',
    titleBarOverlay: process.platform === 'win32'
      ? { color: '#171A21', symbolColor: '#E6E8EC', height: 52 }
      : undefined,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      spellcheck: false,
    },
  })
  win.loadFile(path.join(__dirname, 'renderer', 'index.html'))
  win.webContents.on('did-finish-load', () => console.log('[main] did-finish-load'))
  win.webContents.on('did-fail-load', (_e, code, desc) => console.log('[main] did-fail-load', code, desc))
  win.once('ready-to-show', () => {
    console.log('[main] ready-to-show')
    win.maximize()
    win.show()
  })
  // Внешние ссылки — в системный браузер, окно не уводим.
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:\/\//.test(url)) void shell.openExternal(url)
    return { action: 'deny' }
  })
  return win
}

process.on('uncaughtException', (e) => {
  console.error('uncaught', e)
  try {
    require('node:fs').appendFileSync(
      path.join(app.getPath('userData'), 'errors.log'),
      new Date().toISOString() + ' ' + String(e) + '\n' + (e as Error).stack + '\n',
    )
  } catch {}
})

app.whenReady().then(async () => {
  app.setAppUserModelId('ru.bsshooting.nexusdesktop')
  core = new NexusCore(dbPath(), app.getVersion())
  await core.load()

  ipcMain.handle('nexus:status', () => core!.status())
  ipcMain.handle('nexus:invoke', (_e, service: unknown, method: unknown, args: unknown) =>
    core!.invoke(String(service), String(method), Array.isArray(args) ? (args as unknown[]) : []),
  )
  ipcMain.handle('nexus:appInfo', () => ({
    version: app.getVersion(),
    electron: process.versions.electron,
    node: process.versions.node,
    platform: process.platform,
    dbPath: dbPath(),
    userData: app.getPath('userData'),
  }))
  ipcMain.handle('nexus:openExternal', (_e, url: unknown) => {
    const s = String(url ?? '')
    if (/^https?:\/\//.test(s)) return shell.openExternal(s)
    return false
  })
  ipcMain.handle('nexus:devMode', () => process.env.NEXUS_DEV === '1')
  ipcMain.handle('nexus:feedback', (_e, text: unknown) => {
    const line = JSON.stringify({ at: new Date().toISOString(), text: String(text ?? '').slice(0, 2000) })
    require('node:fs').appendFileSync(path.join(app.getPath('userData'), 'feedback.jsonl'), line + '\n')
    return true
  })
  ipcMain.handle('nexus:win', (e, action: unknown) => {
    const win = BrowserWindow.fromWebContents(e.sender)
    if (!win) return
    switch (String(action)) {
      case 'minimize':
        win.minimize()
        break
      case 'toggle-maximize':
        if (win.isMaximized()) win.unmaximize()
        else win.maximize()
        break
      case 'close':
        win.close()
        break
      case 'reload':
        win.webContents.reload()
        break
      case 'devtools':
        win.webContents.openDevTools({ mode: 'detach' })
        break
    }
  })

  createWindow()
  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow()
  })
})

app.on('window-all-closed', async () => {
  await core?.dispose()
  core = null
  if (process.platform !== 'darwin') app.quit()
})
