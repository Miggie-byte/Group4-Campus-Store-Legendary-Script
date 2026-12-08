# Session 3, task 3: Backup script (Windows PowerShell)
param(
    [string]$DbName = "campus_store",
    [string]$DbUser = "postgres"
)
$ErrorActionPreference = "Continue"
$env:PGOPTIONS = "-c client_min_messages=warning"
$backupFile = Join-Path $PSScriptRoot "campus_store.dump"

Write-Output "=== Pre-backup totals ==="
psql -U $DbUser -d $DbName -c "SELECT total_fact_lines, net_sales FROM mart.v_net_sales_kpi;"

$sw = [System.Diagnostics.Stopwatch]::StartNew()
pg_dump -U $DbUser -Fc -f $backupFile $DbName
if ($LASTEXITCODE -ne 0) { throw "pg_dump failed" }
$sw.Stop()

$size = (Get-Item $backupFile).Length
Write-Output ("Backup complete: {0} ({1:N0} bytes) in {2:N3} s" -f $backupFile, $size, $sw.Elapsed.TotalSeconds)
