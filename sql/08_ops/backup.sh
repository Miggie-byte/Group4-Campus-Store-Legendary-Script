#!/usr/bin/env bash
# Session 3, task 3: Backup script for campus_store warehouse
set -euo pipefail

DB_NAME="${PGDATABASE:-campus_store}"
DB_USER="${PGUSER:-postgres}"
BACKUP_DIR="$(cd "$(dirname "$0")" && pwd)"
BACKUP_FILE="${BACKUP_DIR}/campus_store.dump"

echo "Recording pre-backup totals..."
psql -U "$DB_USER" -d "$DB_NAME" -c "SELECT total_fact_lines, net_sales FROM mart.v_net_sales_kpi;"

echo "Taking custom-format pg_dump backup to ${BACKUP_FILE}..."
time pg_dump -U "$DB_USER" -Fc -f "$BACKUP_FILE" "$DB_NAME"
ls -lh "$BACKUP_FILE"
