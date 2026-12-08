# UST Campus Store Warehouse

CSELEC1C Data Warehousing · Final Case Study (Complete Solution)

A Kimball dimensional data mart in PostgreSQL 18 with three-layer ELT (`stg` → `int` → `mart` + `shared`), data-quality quarantine (`rej`), audit reconciliation & freshness alerting (`audit`), incremental CDC (watermark & change log), SCD Type 2 price history, schema evolution + late data handling, governed `net_sales` metric, analytical SQL (`ROLLUP`, `CUBE`, window functions), live interactive dashboard, Row-Level Security, and backup/recovery scripts.

## Repository Structure

```text
├── dashboard/
│   ├── README.md
│   ├── data.json                  # Live-exported mart.v_net_sales JSON snapshot
│   ├── export_data.py             # Queries PostgreSQL mart.v_net_sales -> data.json
│   ├── index.html                 # 5-chart interactive analytics dashboard
│   ├── queries.sql                # SQL queries backing every dashboard chart
│   └── server.py                  # Live HTTP server (http://localhost:8765)
├── docs/
│   ├── 01_business_questions.md
│   ├── 02_grain_and_star_schema.md
│   ├── 03_ADR-001_architecture.md # Includes ADR-001 through ADR-006
│   ├── 04_source_data_dictionary.md
│   ├── 05_evidence_checklist.md
│   ├── 06_lineage_template.md     # Full Mermaid lineage & column trace
│   └── 07_runbook_template.md     # One-page operational runbook
├── evidence/
│   ├── session1/session1_outputs.txt
│   ├── session2/session2_cdc_outputs.txt
│   ├── session2/session2_analytics_outputs.txt
│   └── session3/session3_outputs.txt
├── source/                        # Raw source SQL & CSV extracts (01..06)
└── sql/
    ├── 00_setup/                  # Schemas, star schema, audit & reject tables
    ├── 01_staging/                # 01_stage_source.sql
    ├── 02_intermediate/           # 01_clean_sales.sql, 02_clean_dimensions.sql, 03_clean_enrollment.sql
    ├── 03_marts/                  # 01_load_dimensions.sql, 02_load_fct_sales.sql, 03_shared_dimensions.sql, 04_metric_net_sales.sql
    ├── 04_tests/                  # 01_data_quality_tests.sql, 02_audit_totals.sql, 03_freshness_alert.sql
    ├── 05_cdc/                    # 01_watermark_load.sql .. 05_rerun_and_backfill.sql
    ├── 06_analytics/              # business_questions.sql (Q1–Q6 + EXPLAIN plans)
    ├── 07_security/               # 01_row_level_security.sql
    └── 08_ops/                    # backup.ps1/.sh, restore.ps1/.sh, backup_and_restore.md
```

## Run Everything From Scratch (Fresh Laptop)

Requires PostgreSQL 16+ (`psql`, `createdb`, `dropdb`, `pg_dump`, `pg_restore`) and Python 3 (stdlib only).

### Session 1: Initial Load & Data Quality

```powershell
dropdb -U postgres --if-exists campus_store
createdb -U postgres campus_store

psql -U postgres -d campus_store -f source/01_campus_store_source.sql
psql -U postgres -d campus_store -f sql/00_setup/01_schemas.sql
psql -U postgres -d campus_store -f sql/00_setup/02_star_schema.sql
psql -U postgres -d campus_store -f sql/00_setup/03_audit_and_reject_tables.sql

psql -U postgres -d campus_store -f sql/01_staging/01_stage_source.sql
psql -U postgres -d campus_store -f sql/02_intermediate/01_clean_sales.sql
psql -U postgres -d campus_store -f sql/02_intermediate/02_clean_dimensions.sql
psql -U postgres -d campus_store -f sql/02_intermediate/03_clean_enrollment.sql
psql -U postgres -d campus_store -f sql/03_marts/01_load_dimensions.sql
psql -U postgres -d campus_store -f sql/03_marts/03_shared_dimensions.sql
psql -U postgres -d campus_store -f sql/03_marts/02_load_fct_sales.sql

psql -U postgres -d campus_store -f sql/04_tests/02_audit_totals.sql
psql -U postgres -d campus_store -f sql/04_tests/03_freshness_alert.sql
psql -U postgres -d campus_store -f sql/04_tests/01_data_quality_tests.sql
```

### Session 2: CDC, SCD Type 2, Late Data, Backfill, Analytics & Dashboard

```powershell
# 1a. Watermark CDC (May 2–7)
psql -U postgres -d campus_store -f source/02_source_changes_to_may07.sql
psql -U postgres -d campus_store -f sql/05_cdc/01_watermark_load.sql
psql -U postgres -d campus_store -f sql/04_tests/02_audit_totals.sql

# 1b. Change-log CDC (May 8–14) + idempotency check
psql -U postgres -d campus_store -f source/03_change_log_may08_to_14.sql
psql -U postgres -d campus_store -f sql/05_cdc/02_change_log_load.sql
psql -U postgres -d campus_store -f sql/05_cdc/02_change_log_load.sql
psql -U postgres -d campus_store -f sql/04_tests/02_audit_totals.sql

# 2. SCD Type 2 Price Change (May 15–16)
psql -U postgres -d campus_store -f source/04_price_change_may15.sql
psql -U postgres -d campus_store -f sql/05_cdc/03_scd2_product_price.sql

# 3. Late Data & Schema Evolution (May 18–19 + order_channel)
psql -U postgres -d campus_store -f source/05_late_sales_and_new_column_may19.sql
psql -U postgres -d campus_store -f sql/05_cdc/04_late_data_and_new_column.sql

# 4. Full Rerun & 2026-03-17 Backfill
psql -U postgres -d campus_store -f source/06_reextract_2026-03-17.sql
psql -U postgres -d campus_store -f sql/05_cdc/05_rerun_and_backfill.sql

# Final audit & quality tests
psql -U postgres -d campus_store -f sql/04_tests/02_audit_totals.sql
psql -U postgres -d campus_store -f sql/04_tests/03_freshness_alert.sql
psql -U postgres -d campus_store -f sql/04_tests/01_data_quality_tests.sql

# 6 & 7. Governed Net Sales Metric, Business Questions (Q1–Q6), and Dashboard
psql -U postgres -d campus_store -f sql/03_marts/04_metric_net_sales.sql
psql -U postgres -d campus_store -f sql/06_analytics/business_questions.sql
python dashboard/export_data.py
python dashboard/server.py
```

### Session 3: Row-Level Security & Backup/Restore Drill

```powershell
psql -U postgres -d campus_store -f sql/07_security/01_row_level_security.sql

# Recovery drill
./sql/08_ops/backup.ps1
psql -U postgres -d campus_store -c "DROP TABLE mart.fct_sales CASCADE;"
./sql/08_ops/restore.ps1
```
