# Sincronizza docs/ai/nexus_ai_guide.md -> public.table_docs.nexus_ai_guide
# (личная база Supabase). Ключи — из %USERPROFILE%\.dsh\.credentials.yaml:
# SUPABASE_PERSONAL_URL, SUPABASE_PERSONAL_SERVICE_KEY.
# Запуск:  pwsh -File tools\sync_ai_guide.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$guidePath = Join-Path $root 'docs\ai\nexus_ai_guide.md'
$credsPath = Join-Path $env:USERPROFILE '.dsh\.credentials.yaml'
if (-not (Test-Path $guidePath)) { throw "Нет файла: $guidePath" }
if (-not (Test-Path $credsPath)) { throw "Нет credentials: $credsPath" }
$credLines = Get-Content $credsPath
function Get-Ref([string]$name) {
    $l = $credLines | Where-Object { $_ -match "^  ${name}:\s*(.+)$" } | Select-Object -First 1
    if ($l -and $l -match "^  ${name}:\s*(.+)$") { return $Matches[1].Trim() }
    return ''
}
$key = Get-Ref 'SUPABASE_PERSONAL_SERVICE_KEY'
$url = Get-Ref 'SUPABASE_PERSONAL_URL'
if (-not $key -or -not $url) { throw 'Нет SUPABASE_PERSONAL_URL / SUPABASE_PERSONAL_SERVICE_KEY в credentials' }
$bodyText = [IO.File]::ReadAllText($guidePath)
$now = (Get-Date).ToUniversalTime().ToString('o')
$patch = @{ body = $bodyText; updated_at = $now } | ConvertTo-Json
$headers = @{
    apikey        = $key
    Authorization = "Bearer $key"
    'User-Agent'  = 'NexusAdminCLI/1.0'
    Prefer        = 'return=minimal'
}
Invoke-WebRequest -Uri "$url/rest/v1/table_docs?entry_key=eq.nexus_ai_guide" -Method Patch `
    -Headers $headers -ContentType 'application/json' `
    -Body ([Text.Encoding]::UTF8.GetBytes($patch)) -UseBasicParsing | Out-Null
Write-Output "Синхронизировано: nexus_ai_guide ($($bodyText.Length) символов)"
