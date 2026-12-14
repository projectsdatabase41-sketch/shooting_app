import { contextBridge, ipcRenderer } from 'electron'

/**
 * Мост «окно ↔ ядро». Flutter-слой получает только эти методы —
 * никаких прямых секретов и файловых путей.
 */
contextBridge.exposeInMainWorld('nexus', {
  status: () => ipcRenderer.invoke('nexus:status'),
  platform: process.platform,
  version: process.versions.electron,
})
