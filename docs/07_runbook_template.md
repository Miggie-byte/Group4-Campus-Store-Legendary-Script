# Runbook: UST Campus Store Warehouse

| Item | Value |
|---|---|
| Database | PostgreSQL 18 (`campus_store`), schemas: `src`, `stg`, `int`, `mart`, `shared`, `rej`, `audit` |
| Repository | `campus-store-starter-kit/` (`sql/`, `source/`, `dashboard/`, `docs/`, `evidence/`) |
| Roles | ETL Engineer (`01_staging`, `02_intermediate`, `05_cdc`), Data Architect (`00_setup`, `03_marts`, SCD2), Data Steward (`04_tests`, `07_security`, `docs/06`), Query Analyst (`03_marts/04`, `06_analytics`, `dashboard`), Performance Tuner (`EXPLAIN`, `08_ops`) |

## 1. Load (first time — Session 1)
Run in order (~10 seconds total). Expected Session 1 verification: `8,780` rows in `mart.fct_sales`, `20` rows in `rej.rej_sales`, `0` unexplained rows/pesos in `02_audit_totals.sql`.
```powershell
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

## 2. Load new data (daily CDC — Session 2)
Watermarks and last applied change-log LSN are stored in `audit.load_watermarks` (`source_name = 'src.sales'`).
- **Watermark delta (`src.sales`):** `psql -U postgres -d campus_store -f sql/05_cdc/01_watermark_load.sql`
- **Change log (`src.sales_change_log`):** `psql -U postgres -d campus_store -f sql/05_cdc/02_change_log_load.sql`
- **SCD2 price changes:** `psql -U postgres -d campus_store -f sql/05_cdc/03_scd2_product_price.sql`
- **Schema upgrade + late data:** `psql -U postgres -d campus_store -f sql/05_cdc/04_late_data_and_new_column.sql`
- **Refresh metric, analytics MV & dashboard:** `psql -U postgres -d campus_store -f sql/03_marts/04_metric_net_sales.sql`, `REFRESH MATERIALIZED VIEW mart.mv_branch_term_product_sales;`, `python dashboard/export_data.py`

## 3. Run again / backfill a day
```powershell
psql -U postgres -d campus_store -f sql/05_cdc/05_rerun_and_backfill.sql
```
Safe to run twice because: (1) `int.process_sales_batch` deduplicates and only updates rows where `EXCLUDED.source_updated_at > int.int_sales.source_updated_at`; (2) `audit.deleted_sales_keys` tombstones prevent deleted lines from returning; (3) `audit.applied_change_log_events` skips already-applied `lsn`s; (4) `mart.fct_sales` upserts on `(receipt_no, line_no)`. Final verified totals: `9,359` rows, `₱1,541,594.50` net sales.

## 4. Back up
Run daily after ETL completes (`0.799 s`, `921,996 bytes` to `sql/08_ops/campus_store.dump`):
```powershell
./sql/08_ops/backup.ps1   # or bash sql/08_ops/backup.sh
```

## 5. Restore
Restore `mart.fct_sales` (`0.239 s` in drill) and rebuild dependent views (`v_net_sales`, `v_net_sales_kpi`), materialized view (`mv_branch_term_product_sales`), covering index, and RLS policies (`branch_manager_isolation`) that `DROP ... CASCADE` removes:
```powershell
./sql/08_ops/restore.ps1  # or bash sql/08_ops/restore.sh
```
Verify `SELECT total_fact_lines, net_sales FROM mart.v_net_sales_kpi;` matches pre-failure totals (`9,359` / `1,541,594.50`) and test `SET ROLE mgr_bks_main;` returns `1,915` rows.

## 6. When a test fails or data is stale
1. **First responder:** Data Steward checks `audit.test_results` (for `status = 'FAIL'`) and `audit.alerts` (for `resolved = false`).
2. **Where failing rows live:** Rejected sales are in `rej.rej_sales` (`reject_reason`); rejected enrollment rows are in `rej.rej_enrollment`.
3. **Stop vs continue:**
   - **STOP & rollback/fix** if `uniqueness`, `consistency` (referential/arithmetic), or `02_audit_totals.sql` unexplained diff `!= 0`. Do not refresh the dashboard.
   - **CONTINUE with alert** if `rej.rej_sales` isolated known bad POS rows (quarantined safely) or a branch feed is `STALE` (`> 2` days behind load date — e.g. `BKS-QPAV` on `2026-05-01`, stale by 7 days); notify the Branch POS Coordinator and Store Manager to re-extract missing dates (`source/06_reextract_2026-03-17.sql` pattern).
