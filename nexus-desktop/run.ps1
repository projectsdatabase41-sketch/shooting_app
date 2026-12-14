# Запуск (эта машина): ELECTRON_RUN_AS_NODE не должен быть задан, иначе
# electron.exe стартует как Node и модуль electron возвращает пустоту.
Remove-Item Env:\ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
\ = 'D:\Android\electron'
npm run build
node_modules\electron\dist\electron.exe .
