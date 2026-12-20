# Parity check: rpc_training_aggregate (5 metrics) vs raw shots vs view.
# Uses личная Supabase (service key from ~/.dsh/.credentials.yaml), read-only.
# Запуск: pwsh -File tools\parity_check.ps1
$ErrorActionPreference = 'Stop'
$credsPath = Join-Path $env:USERPROFILE '.dsh\.credentials.yaml'
$credLines = Get-Content $credsPath
function Get-Ref([string]$name) {
    $l = $credLines | Where-Object { $_ -match "^  ${name}:\s*(.+)$" } | Select-Object -First 1
    if ($l -and $l -match "^  ${name}:\s*(.+)$") { return $Matches[1].Trim() }
    return ''
}
$key = Get-Ref 'SUPABASE_PERSONAL_SERVICE_KEY'
$url = Get-Ref 'SUPABASE_PERSONAL_URL'
if (-not $key -or -not $url) { throw 'Нет SUPABASE_PERSONAL keys в credentials' }
$h = @{ apikey = $key; Authorization = "Bearer $key"; 'User-Agent' = 'NexusAdminCLI/1.0' }

$s0 = Invoke-RestMethod -Uri "$url/rest/v1/shots?select=exercise_id&limit=1" -Headers $h
$ex = $s0[0].exercise_id
if (-not $ex) { throw 'В shots нет ни одного выстрела' }
$rows = Invoke-RestMethod -Uri "$url/rest/v1/shots?select=final_score,counts&exercise_id=eq.$ex&limit=1000" -Headers $h
$vals = @($rows | Where-Object { $_.counts -ne $false } | ForEach-Object { [double]$_.final_score })
$n = $vals.Count
$sum = ($vals | Measure-Object -Sum).Sum
$expected = @{
    sum   = $sum
    avg   = if ($n) { $sum / $n } else { 0 }
    max   = ($vals | Measure-Object -Maximum).Maximum
    min   = ($vals | Measure-Object -Minimum).Minimum
    count = $n
}
Write-Output "exercise=$ex shots=$n"
foreach ($m in @('sum', 'avg', 'max', 'min', 'count')) {
    $body = @{ p_metric = $m; p_exercise_id = $ex } | ConvertTo-Json
    $got = Invoke-RestMethod -Uri "$url/rest/v1/rpc/rpc_training_aggregate" -Method Post -Headers $h -ContentType 'application/json' -Body $body
    $exp = [double]$expected[$m]
    $diff = [math]::Abs([double]$got - $exp)
    $ok = $diff -lt 1e-6
    Write-Output ("{0}: rpc={1} local={2} {3}" -f $m, $got, $exp, $(if ($ok) { 'OK' } else { 'MISMATCH' }))
    if (-not $ok) { exit 1 }
}
$vw = Invoke-RestMethod -Uri "$url/rest/v1/v_training_exercise_aggregates?select=*&exercise_id=eq.$ex" -Headers $h
if ($vw.Count -gt 0 -and [math]::Abs([double]$vw[0].avg_score - [double]$expected['avg']) -ge 1e-6) {
    Write-Output 'VIEW avg mismatch'; exit 1
}
Write-Output 'PARITY OK'
