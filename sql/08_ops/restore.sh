#!/usr/bin/env bash
# Session 3, task 3: Restore script for campus_store warehouse (after table/schema failure)
set -euo pipefail

DB_NAME="${PGDATABASE:-campus_store}"
DB_USER="${PGUSER:-postgres}"
OPS_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "${OPS_DIR}/../.." && pwd)"
BACKUP_FILE="${OPS_DIR}/campus_store.dump"

echo "Restoring mart.fct_sales from ${BACKUP_FILE}..."
time pg_restore -U "$DB_USER" -d "$DB_NAME" -t fct_sales -n mart "$BACKUP_FILE"

echo "Recreating dependent views, summary materialized view, indexes, and RLS policies..."
psql -U "$DB_USER" -d "$DB_NAME" -f "${ROOT_DIR}/sql/03_marts/04_metric_net_sales.sql"
psql -U "$DB_USER" -d "$DB_NAME" -f "${ROOT_DIR}/sql/07_security/01_row_level_security.sql"
psql -U "$DB_USER" -d "$DB_NAME" -c "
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
"

echo "Verifying post-restore totals..."
psql -U "$DB_USER" -d "$DB_NAME" -c "SELECT total_fact_lines, net_sales FROM mart.v_net_sales_kpi;"
