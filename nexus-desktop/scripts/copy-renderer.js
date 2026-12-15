// Копирует статические файлы окна (HTML/CSS/JS) в dist/renderer после сборки TypeScript.
const fs = require('node:fs')
const path = require('node:path')
const src = path.join(__dirname, '..', 'src', 'renderer')
const dst = path.join(__dirname, '..', 'dist', 'renderer')
fs.mkdirSync(dst, { recursive: true })
for (const f of fs.readdirSync(src)) {
  fs.copyFileSync(path.join(src, f), path.join(dst, f))
}
console.log('renderer copied:', fs.readdirSync(dst).join(', '))
