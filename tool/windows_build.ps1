# tool/windows_build.ps1 — сборка Windows без Firebase.
# Flutter не умеет отдельные зависимости по платформам, поэтому на время
# сборки подменяем pubspec.yaml версией pubspec.windows.yaml (без
# firebase_*), затем возвращаем исходный. Код на Windows не использует
# firebase: push и крашлитика живут только на Android/iOS, мессенджер
# работает через Supabase.
param([switch]$Release, [switch]$NoRestore)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$orig = Get-Content pubspec.yaml -Raw
Copy-Item pubspec.windows.yaml pubspec.yaml -Force
try {
  if ($Release) { flutter build windows --release } else { flutter build windows --debug }
} finally {
  if (-not $NoRestore) { Set-Content pubspec.yaml $orig -NoNewline }
}