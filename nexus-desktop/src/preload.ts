import { contextBridge, ipcRenderer } from 'electron'

/**
 * Мост «окно ↔ ядро». Окно в песочнице и видит только эти методы —
 * никаких файловых путей и Node-модулей напрямую.
 */
contextBridge.exposeInMainWorld('nexus', {
  status: () => ipcRenderer.invoke('nexus:status'),
  call: (service: string, method: string, args?: unknown[]) =>
    ipcRenderer.invoke('nexus:invoke', service, method, args ?? []),
  appInfo: () => ipcRenderer.invoke('nexus:appInfo'),
  openExternal: (url: string) => ipcRenderer.invoke('nexus:openExternal', url),
  devMode: () => ipcRenderer.invoke('nexus:devMode'),
  sendFeedback: (text: string) => ipcRenderer.invoke('nexus:feedback', text),
  win: (action: string) => ipcRenderer.invoke('nexus:win', action),
  platform: process.platform,
  version: process.versions.electron,
})
