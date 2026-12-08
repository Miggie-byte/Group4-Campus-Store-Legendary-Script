# Session 3, task 3: Backup and recovery drill

Lead: Performance Tuner, with the ETL Engineer.

## Drill Results (Executed on PostgreSQL 18.4, `campus_store`)

1. **Pre-backup totals (`mart.v_net_sales_kpi`):**
   - `total_fact_lines`: `9,359`
   - `net_sales`: `1,541,594.50`
2. **Backup command, size, and timing (`sql/08_ops/backup.ps1` / `backup.sh`):**
   - Command: `pg_dump -U postgres -Fc -f sql/08_ops/campus_store.dump campus_store`
   - File size: `921,996 bytes` (~900 KB)
   - Duration: `0.799 s`
3. **Simulated failure:**
   - Command: `DROP TABLE mart.fct_sales CASCADE;`
   - Side effect: PostgreSQL `CASCADE` also dropped `mart.v_net_sales`, `mart.v_net_sales_kpi`, `mart.mv_branch_term_product_sales`, `idx_fct_sales_branch_term_product_cov`, and the RLS policy/grants on `mart.fct_sales`.
4. **Restore command and timing (`sql/08_ops/restore.ps1` / `restore.sh`):**
   - Command: `pg_restore -U postgres -d campus_store -t fct_sales -n mart sql/08_ops/campus_store.dump`
   - Duration: `0.239 s`
5. **Post-restore totals (`mart.v_net_sales_kpi`):**
   - `total_fact_lines`: `9,359` (matches step 1)
   - `net_sales`: `1,541,594.50` (matches step 1)
6. **What had to be re-created after `DROP ... CASCADE`:**
   - Re-ran `sql/03_marts/04_metric_net_sales.sql` (`mart.v_net_sales`, `mart.v_net_sales_kpi`).
   - Re-ran `sql/07_security/01_row_level_security.sql` (`GRANT SELECT` + `ENABLE ROW LEVEL SECURITY` + `CREATE POLICY branch_manager_isolation`), verified `mgr_bks_main` sees `1,915` rows (`615,484.50`) and `mgr_cnt_tyk` sees `2,835` rows (`179,005.00`).
   - Recreated covering index `idx_fct_sales_branch_term_product_cov` and `mart.mv_branch_term_product_sales`.
