# Session 3, task 3: Restore script (Windows PowerShell)
param(
    [string]$DbName = "campus_store",
    [string]$DbUser = "postgres"
)
$ErrorActionPreference = "Continue"
$env:PGOPTIONS = "-c client_min_messages=warning"
$rootDir = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$backupFile = Join-Path $PSScriptRoot "campus_store.dump"

$sw = [System.Diagnostics.Stopwatch]::StartNew()
pg_restore -U $DbUser -d $DbName -t fct_sales -n mart $backupFile
if ($LASTEXITCODE -ne 0) { throw "pg_restore failed" }
$sw.Stop()
Write-Output ("pg_restore (mart.fct_sales) completed in {0:N3} s" -f $sw.Elapsed.TotalSeconds)

Write-Output "=== Recreating dependent views, MV, index, and RLS policies dropped by CASCADE ==="
psql -U $DbUser -d $DbName -f (Join-Path $rootDir "sql/03_marts/04_metric_net_sales.sql")
psql -U $DbUser -d $DbName -f (Join-Path $rootDir "sql/07_security/01_row_level_security.sql")
psql -U $DbUser -d $DbName -c @"
CREATE INDEX IF NOT EXISTS idx_fct_sales_branch_term_product_cov
    ON mart.fct_sales (branch_key, term_key, product_key)
    INCLUDE (txn_type, line_amount, quantity);
CREATE MATERIALIZED VIEW IF NOT EXISTS mart.mv_branch_term_product_sales AS
SELECT b.branch_code, t.term_code, p.product_code, p.product_name,
       sum(v.net_units) AS net_units, sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_branch b ON b.branch_key = v.branch_key
JOIN shared.dim_term t ON t.term_key = v.term_key
JOIN mart.dim_product p ON p.product_key = v.product_key
GROUP BY b.branch_code, t.term_code, p.product_code, p.product_name;
ANALYZE mart.fct_sales;
"@

Write-Output "=== Post-restore totals ==="
psql -U $DbUser -d $DbName -c "SELECT total_fact_lines, net_sales FROM mart.v_net_sales_kpi;"
