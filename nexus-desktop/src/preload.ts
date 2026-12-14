import { contextBridge, ipcRenderer } from 'electron'

/**
 * Мост «окно ↔ ядро». Flutter-слой получает только эти методы —
 * никаких прямых секретов и файловых путей.
 */
contextBridge.exposeInMainWorld('nexus', {
  status: () => ipcRenderer.invoke('nexus:status'),
  // Кнопка отзывов: показывается только в режиме разработчика.
  devMode: () => ipcRenderer.invoke('nexus:devMode'),
  sendFeedback: (text: string) => ipcRenderer.invoke('nexus:feedback', text),
  platform: process.platform,
  version: process.versions.electron,
})
