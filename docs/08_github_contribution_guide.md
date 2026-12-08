# Chronological GitHub Build & Push Guide (Team Contribution Plan)

This guide breaks down the **UST Campus Store Warehouse** project into **30 chronological work packages** across **3 sessions**, with each package's owner, files, purpose, checklist mapping, and commit message. Follow the order so prerequisites land before dependent SQL and dashboard work.

The repository already contains the listed project files. Treat steps as ownership and contribution assignments: make the described change, review it, then commit it under the real contributor's Git identity. Do not manufacture commits or attribute another member's work to them. The 30 commits below are a planned maximum (one per completed work package), not a requirement to split one change unnaturally.

---

## Member Contribution Summary

| Member | Role | Assigned Steps | Total Commits |
|---|---|---|---|
| Joshua Miguel Sales | **Data Architect** | Steps 1, 2, 6, 8, 16, 18 | Up to 6 |
| Dartagnan Philippe Barcelon | **ETL Engineer** | Steps 3, 4, 5, 7, 9, 14, 15, 17, 19, 29 | Up to 10 |
| Jan Enzo Bactad | **Data Steward** | Steps 11, 12, 13, 20, 26, 27 | Up to 6 |
| Miguel Andrei Acerda | **Performance Tuner** | Steps 10, 23, 28, 30 | Up to 4 |
| Jaycee Dela Rosa | **Query Analyst** | Steps 21, 22, 24, 25 | Up to 4 |

### GitHub workflow (each member)

Use your own GitHub account and local Git identity. Work on a contributor branch, push that branch, and open a pull request to `main`; merge in the numbered order below so dependent work is based on the latest `main`. Never share credentials or push directly to `main`.

```powershell
# One-time identity setup on your own computer (use your own GitHub email).
git config --global user.name "Your Name"
git config --global user.email "your-email@example.com"

# Start or update your role branch from the latest main.
git switch main
git pull --ff-only origin main
git switch -c contribution/your-name

# After completing one assigned work package, push its real changes.
.\scripts\push_contribution.ps1 `
  -Message "feat(scope): describe the completed change" `
  -Paths "sql/00_setup/03_audit_and_reject_tables.sql"
```

For another work package, start a fresh branch from the latest `origin/main` after the previous pull request is merged. If continuing an unmerged branch, fetch and rebase it on `origin/main`, resolve and test any conflicts, then run the helper with that package's actual changed paths and a specific commit message. Use one commit per coherent, completed work package; combine or split only when that better reflects the real change. Review the diff before committing. The helper refuses to run on `main` and stages only the paths passed to it.

The Git commands in each work package show the intended file scope and commit message. On a contributor branch, use `git push -u origin HEAD` rather than pushing to `main` directly; alternatively, use the helper above, which stages, commits, and pushes the listed paths. Step 1's `main` push is only for the one-time creation of a brand-new remote and must not be repeated on an existing repository.

---

## Phase 0 — Repository Initialization

### 1. Initialize the GitHub repository with the starter kit
- **Owner:** Joshua Miguel Sales — Data Architect
- **Skip if:** The remote repository already exists and has its initial commit. Do not replay this step or push its starter files to `main` again.
- **Folders created:** `docs/`, `source/`, `source/csv/`, `sql/00_setup/`, `dashboard/`, `evidence/`
- **Files:** `.gitignore`, starter `README.md`, `docs/01_business_questions.md` through `docs/05_evidence_checklist.md`, `source/01..06_*.sql`, `source/csv/*.csv`, `sql/00_setup/01_schemas.sql`, `sql/00_setup/02_star_schema.sql`, starter `dashboard/README.md`, `evidence/README.md`
- **What it contains:** The course starter kit—raw source extracts, business questions, grain/star schema DDL (`src`, `stg`, `int`, `mart`, `shared`, `rej`, `audit` schemas and empty star-schema tables), and templates.
- **Commit & Push:**
```bash
git add .gitignore README.md docs/01_business_questions.md docs/02_grain_and_star_schema.md docs/03_ADR-001_architecture.md docs/04_source_data_dictionary.md docs/05_evidence_checklist.md docs/06_lineage_template.md docs/07_runbook_template.md source/ sql/00_setup/01_schemas.sql sql/00_setup/02_star_schema.sql dashboard/README.md evidence/README.md
git commit -m "chore: initialize UST Campus Store starter kit repository"
git push -u origin main
```

---

## Phase 1 — Session 1: Initial Load & Data Quality (35 points)

### 2. Create audit, reject, and CDC tracking tables
- **Owner:** Joshua Miguel Sales — Data Architect
- **Folder & File:** inside `sql/00_setup/`, create `03_audit_and_reject_tables.sql`
- **What it contains:** Creates `rej.rej_sales`, `rej.rej_enrollment`, `audit.load_watermarks`, `audit.load_log`, `audit.cleaning_rule_stats`, `audit.test_results`, `audit.alerts`, `audit.deleted_sales_keys`, and `audit.applied_change_log_events`.
- **Checklist:** Foundation for 1.2, 1.5, 1.7, 1.8, 1.9, 2.1, 2.2
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/00_setup/03_audit_and_reject_tables.sql
git commit -m "feat(setup): add audit, reject, and CDC tracking tables"
git push -u origin HEAD
```

### 3. Build staging load script
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer
- **Folder & File:** create `sql/01_staging/`, inside it create `01_stage_source.sql`
- **What it contains:** Copies all 8 `src.*` tables (`branches`, `products`, `customers`, `academic_calendar`, `sales`, `enroll_students`, `enroll_courses`, `enroll_enrollments`) verbatim as `text` into `stg.stg_*`, handles schema evolution dynamically for `order_channel`, initializes the `src.sales` watermark in `audit.load_watermarks`, and prints `src` vs `stg` row-count comparison.
- **Checklist:** `1.1` (Staging)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/01_staging/01_stage_source.sql
git commit -m "feat(staging): stage all source tables and initialize sales watermark"
git push -u origin HEAD
```

### 4. Implement sales cleaning, deduplication, and reject logging
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer
- **Folder & File:** create `sql/02_intermediate/`, inside it create `01_clean_sales.sql`
- **What it contains:** Defines parsing helpers (`int.parse_sold_at`, `int.parse_money`, `int.parse_discount`), `int.int_sales`, `int.sales_batch_input`, and the reusable `int.process_sales_batch()` procedure that removes exact duplicates (`12`), resolves conflicting duplicates by newest `updated_at` (`3`), skips tombstoned deletes, enforces all 10 validity/referential/arithmetic rules, quarantines invalid rows (`20`) to `rej.rej_sales`, and logs per-rule counts to `audit.cleaning_rule_stats`.
- **Checklist:** `1.2` (Cleaning rules), `1.8` (Rejects)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/02_intermediate/01_clean_sales.sql
git commit -m "feat(int): implement sales cleaning rules, deduplication, and reject logging"
git push -u origin HEAD
```

### 5. Implement branch, product, customer, and calendar cleaning
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer
- **Folder & File:** inside `sql/02_intermediate/`, create `02_clean_dimensions.sql`
- **What it contains:** Cleans `stg_branches`, `stg_products` (trims/uppercases `product_code`, defaults empty category to `'Uncategorized'`, strips `PHP`/commas, deduplicates `cn-0007`), `stg_customers` (standardizes `customer_type`/`id_number`, deduplicates `C0021`), and `stg_academic_calendar` into `int.*` tables.
- **Checklist:** `1.2` (Cleaning rules)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/02_intermediate/02_clean_dimensions.sql
git commit -m "feat(int): clean branch, product, customer, and calendar dimensions"
git push -u origin HEAD
```

### 6. Implement enrollment extract cleaning & college standardization
- **Owner:** Joshua Miguel Sales — Data Architect
- **Folder & File:** inside `sql/02_intermediate/`, create `03_clean_enrollment.sql`
- **What it contains:** Maps all raw college spellings to the 5 class-standard codes (`CCS`, `CoE`, `CBA`, `CAL`, `CoS`), cleans `student_id` (`S` + 7 digits) and `year_level`, resolves conflicting students (`S2024005`, `S2024031`) and courses (`CS102`, `ENGR102`), cleans enrollments, and logs superseded/invalid records to `rej.rej_enrollment`.
- **Checklist:** `1.6` (Shared tables — college spelling mapping)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/02_intermediate/03_clean_enrollment.sql
git commit -m "feat(int): clean registrar enrollment extracts to class standards"
git push -u origin HEAD
```

### 7. Load conformed date/term and store dimensions
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer
- **Folder & File:** create `sql/03_marts/`, inside it create `01_load_dimensions.sql`
- **What it contains:** Populates `shared.dim_term` (including `-1` `NO-TERM`), `shared.dim_date` (`2025-08-01` to `2026-07-31` with `is_exam_week` flags), `mart.dim_branch`, `mart.dim_product` (SCD2-safe initial load), and `mart.dim_customer` (including `-1` `UNKNOWN`), printing dimension row counts and sample rows.
- **Checklist:** `1.3` (Dimensions)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/03_marts/01_load_dimensions.sql
git commit -m "feat(mart): load conformed date/term and store dimensions with -1 defaults"
git push -u origin HEAD
```

### 8. Load shared college, program, and student dimensions
- **Owner:** Joshua Miguel Sales — Data Architect
- **Folder & File:** inside `sql/03_marts/`, create `03_shared_dimensions.sql`
- **What it contains:** Populates `shared.dim_college` (`5` rows), `shared.dim_program` (`12` rows), and `shared.dim_student` (`70` Type 2-ready rows), and verifies the join from `mart.dim_customer` to `shared.dim_student` (showing the 2 unmatched older-cohort students `S2023118`, `S2022045`).
- **Checklist:** `1.6` (Shared tables)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/03_marts/03_shared_dimensions.sql
git commit -m "feat(shared): build shared college, program, and student dimensions"
git push -u origin HEAD
```

### 9. Implement surrogate-key lookup and idempotent fact load
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer
- **Folder & File:** inside `sql/03_marts/`, create `02_load_fct_sales.sql`
- **What it contains:** Defines `mart.load_fct_sales_from_int()` to resolve `date_key`, `term_key`, `branch_key`, time-bounded SCD2 `product_key`, and `customer_key` (`-1` fallback), upserts into `mart.fct_sales`, and verifies `0` missing or invalid keys across all `8,780` rows.
- **Checklist:** `1.4` (Surrogate keys)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/03_marts/02_load_fct_sales.sql
git commit -m "feat(mart): implement idempotent fct_sales load with surrogate key lookups"
git push -u origin HEAD
```

### 10. Profile fact load lookup execution plan
- **Owner:** Miguel Andrei Acerda — Performance Tuner
- **Folder & File:** update `sql/03_marts/02_load_fct_sales.sql`
- **What it contains:** Appends `EXPLAIN (ANALYZE, BUFFERS)` for the multi-dimension surrogate-key lookup query (4 Hash Joins, `182` shared buffer hits, `18.091 ms`).
- **Checklist:** `1.10` (Plan)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/03_marts/02_load_fct_sales.sql
git commit -m "perf(mart): add EXPLAIN (ANALYZE, BUFFERS) plan for fact load lookup"
git push -u origin HEAD
```

### 11. Build audit totals reconciliation query
- **Owner:** Jan Enzo Bactad — Data Steward
- **Folder & File:** create `sql/04_tests/`, inside it create `02_audit_totals.sql`
- **What it contains:** Single reusable query reconciling `src.sales` rows (`8,815`) = `fct_sales` (`8,780`) + `rej.rej_sales` (`20`) + exact duplicates (`12`) + conflicting duplicates (`3`), plus full peso reconciliation (`0.00` unexplained difference), compatible with all Session 2 CDC/backfill stages.
- **Checklist:** `1.5` (Audit totals)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/04_tests/02_audit_totals.sql
git commit -m "test(audit): add end-to-end row and peso reconciliation query"
git push -u origin HEAD
```

### 12. Build branch freshness test and alert trigger
- **Owner:** Jan Enzo Bactad — Data Steward
- **Folder & File:** inside `sql/04_tests/`, create `03_freshness_alert.sql`
- **What it contains:** Evaluates every branch's newest `sold_at` against the load date (`2026-05-01` for Session 1), logs alerts to `audit.alerts`, updates the `freshness` row in `audit.test_results`, and emits `RAISE WARNING` (flagging `BKS-QPAV` as stale by `7` days).
- **Checklist:** `1.9` (Alert)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/04_tests/03_freshness_alert.sql
git commit -m "test(freshness): add branch staleness check and alert trigger"
git push -u origin HEAD
```

### 13. Build 5-category data quality tests & save Session 1 evidence
- **Owner:** Jan Enzo Bactad — Data Steward
- **Folders & Files:** inside `sql/04_tests/`, create `01_data_quality_tests.sql`; create `evidence/session1/`, inside it save `session1_outputs.txt`
- **What it contains:** Tests for completeness, validity, uniqueness, consistency, and freshness saved to `audit.test_results`, plus reject summary (`rej.rej_sales` grouped by reason + 3 sample rows) and captured Session 1 outputs.
- **Checklist:** `1.7` (Tests), `1.8` (Rejects), `1.1–1.10` evidence
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/04_tests/01_data_quality_tests.sql evidence/session1/session1_outputs.txt
git commit -m "test(dq): add 5-category data quality tests and Session 1 evidence"
git push -u origin HEAD
```

---

## Phase 2 — Session 2: Change Handling, Analytics, & Dashboard (35 points)

### 14. Implement watermark CDC load (May 2–7)
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer
- **Folder & File:** create `sql/05_cdc/`, inside it create `01_watermark_load.sql`
- **What it contains:** Captures a before-sample of corrected rows, extracts `src.sales` rows with `updated_at > watermark_ts`, cleans via `int.process_sales_batch()`, upserts `mart.fct_sales`, advances `audit.load_watermarks`, and reports inserted (`188`) vs updated (`5`) vs rejected (`1`) vs duplicate (`1`) counts.
- **Checklist:** `2.1` (Watermark load)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/05_cdc/01_watermark_load.sql
git commit -m "feat(cdc): implement watermark-based incremental sales load"
git push -u origin HEAD
```

### 15. Implement change-log CDC processor (May 8–14)
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer
- **Folder & File:** inside `sql/05_cdc/`, create `02_change_log_load.sql`
- **What it contains:** Stages `src.sales_change_log`, deduplicates at-least-once LSNs (`4` duplicate LSNs skipped), processes `I`/`U`/`D` events strictly in `lsn ASC` order above `last_lsn`, deletes voided rows from `mart.fct_sales` while recording tombstones in `audit.deleted_sales_keys`, and tracks applied LSNs in `audit.applied_change_log_events` for idempotency.
- **Checklist:** `2.2` (Change log load)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/05_cdc/02_change_log_load.sql
git commit -m "feat(cdc): add idempotent change-log processor with delete tombstones"
git push -u origin HEAD
```

### 16. Implement SCD Type 2 product price history (May 15–16)
- **Owner:** Joshua Miguel Sales — Data Architect
- **Folder & File:** inside `sql/05_cdc/`, create `03_scd2_product_price.sql`
- **What it contains:** Re-stages/cleans `src.products`, closes expired price rows (`valid_to`, `is_current = false`) for `BK-0003`, `CN-0001`, and `CN-0012`, inserts new current price versions and new products (`BK-0021`, `CN-0021`), loads May 15–16 sales via watermark CDC, and proves pre/post-change sales point to the right `product_key`.
- **Checklist:** `2.3` (SCD Type 2)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/05_cdc/03_scd2_product_price.sql
git commit -m "feat(scd2): handle May 15 product price history in dim_product"
git push -u origin HEAD
```

### 17. Handle POS schema upgrade (`order_channel`) & late sales (May 18–19)
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer
- **Folder & File:** inside `sql/05_cdc/`, create `04_late_data_and_new_column.sql`
- **What it contains:** Safely adds `order_channel` to `stg_sales`, `rej_sales`, `int_sales`, and `mart.fct_sales` (`DEFAULT 'UNKNOWN'`), runs watermark CDC, shows pre-upgrade rows remain valid, and verifies late sales (`CNT-TYK-20260513-9001`, `CNT-TYK-20260514-9002`) join to historical pre-May-15 `dim_product` prices.
- **Checklist:** `2.4` (Late sale), `2.5` (New column)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/05_cdc/04_late_data_and_new_column.sql
git commit -m "feat(cdc): evolve schema for order_channel and load late sales"
git push -u origin HEAD
```

### 18. Record architectural decisions (ADR-002 through ADR-006)
- **Owner:** Joshua Miguel Sales — Data Architect
- **Folder & File:** update `docs/03_ADR-001_architecture.md`
- **What it contains:** Documents decisions on plain SQL vs dbt (ADR-002), hard delete + tombstones (ADR-003), `order_channel` degenerate dimension placement (ADR-004), duplicate conflict resolution rules (ADR-005), and schema additions (ADR-006).
- **Checklist:** `2.5` (ADR note)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add docs/03_ADR-001_architecture.md
git commit -m "docs(adr): record ADR-002 through ADR-006 architectural decisions"
git push -u origin HEAD
```

### 19. Implement full rerun verification & March 17 backfill
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer
- **Folder & File:** inside `sql/05_cdc/`, create `05_rerun_and_backfill.sql`
- **What it contains:** Re-runs the full load from `src.sales` + `sales_change_log` proving identical totals (`9,345` rows, `₱1,540,838.50`) and zero resurrected deletes, then loads `src.sales_reextract_20260317` twice—adding `14` missing `CNT-CARP` rows on pass 1 and `0` rows on pass 2 while leaving all other days untouched.
- **Checklist:** `2.6` (Rerun), `2.7` (Backfill)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/05_cdc/05_rerun_and_backfill.sql
git commit -m "feat(cdc): add full-rerun verification and 2026-03-17 backfill script"
git push -u origin HEAD
```

### 20. Capture Session 2 CDC & audit evidence
- **Owner:** Jan Enzo Bactad — Data Steward
- **Folder & File:** create `evidence/session2/`, inside it save `session2_cdc_outputs.txt`
- **What it contains:** Recorded outputs for watermark CDC, change log + idempotency, SCD2, late sales + `order_channel`, rerun, backfill, final `02_audit_totals.sql` (`0` unexplained rows/pesos), and `8/8` passing data-quality tests.
- **Checklist:** `2.1–2.7` evidence
- **Commit & Push:**
```bash
git pull --rebase origin main
git add evidence/session2/session2_cdc_outputs.txt
git commit -m "docs(evidence): capture Session 2 CDC, SCD2, rerun, and backfill outputs"
git push -u origin HEAD
```

### 21. Define the single governed `net_sales` metric
- **Owner:** Jaycee Dela Rosa — Query Analyst
- **Folder & File:** inside `sql/03_marts/`, create `04_metric_net_sales.sql`
- **What it contains:** Defines `mart.v_net_sales` and `mart.v_net_sales_kpi` with `security_invoker = true`, implementing `net_sales_amount = SALE line_amount - REFUND line_amount` in one place (`₱1,541,594.50`).
- **Checklist:** `2.10` (Metric)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/03_marts/04_metric_net_sales.sql
git commit -m "feat(metric): define governed net_sales views in mart"
git push -u origin HEAD
```

### 22. Implement analytical SQL queries (Q1–Q6)
- **Owner:** Jaycee Dela Rosa — Query Analyst
- **Folder & File:** create `sql/06_analytics/`, inside it create `business_questions.sql`
- **What it contains:** Answers Q1 (`ROLLUP` + subtotal verification), Q2 (`CUBE` + `GROUPING()` + subtotal verification), Q3 (`DENSE_RANK` top 5 products per branch/term), Q4 (`LAG` MoM change, term running total, 7-day canteen moving average), Q5 (exam week lift + college spend per buyer), and Q6 (May 15 SCD2 old vs new price sales), all reading from `mart.v_net_sales`.
- **Checklist:** `2.9` (Analytical SQL)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/06_analytics/business_questions.sql
git commit -m "feat(analytics): answer Q1-Q6 business questions with ROLLUP/CUBE checks"
git push -u origin HEAD
```

### 23. Optimize Q3 with covering index, summary MV, & before/after plans
- **Owner:** Miguel Andrei Acerda — Performance Tuner
- **Folder & File:** update `sql/06_analytics/business_questions.sql`
- **What it contains:** Adds `idx_fct_sales_branch_term_product_cov`, `mart.mv_branch_term_product_sales`, and `EXPLAIN (ANALYZE, BUFFERS)` before (`22.117 ms`, `165` buffers) vs after (`0.048 ms`, `2` buffers).
- **Checklist:** `2.12` (Plan)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/06_analytics/business_questions.sql
git commit -m "perf(analytics): add covering index, summary MV, and before/after EXPLAIN plans"
git push -u origin HEAD
```

### 24. Build dashboard SQL queries and PostgreSQL JSON exporter
- **Owner:** Jaycee Dela Rosa — Query Analyst
- **Folder & Files:** inside `dashboard/`, create `queries.sql`, `export_data.py`, and `data.json`
- **What it contains:** SQL queries reading solely from `mart.v_net_sales` / `mart.v_net_sales_kpi`, zero-dependency Python exporter pulling live PostgreSQL metrics, and the exported `data.json` snapshot (`net_sales = 1,541,594.50`).
- **Checklist:** `2.10` (Metric parity)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add dashboard/queries.sql dashboard/export_data.py dashboard/data.json
git commit -m "feat(dashboard): add governed net_sales dashboard queries and JSON exporter"
git push -u origin HEAD
```

### 25. Build interactive 5-chart dashboard & save Session 2 analytics evidence
- **Owner:** Jaycee Dela Rosa — Query Analyst
- **Folders & Files:** inside `dashboard/`, create `index.html`, `server.py`, update `dashboard/README.md`; inside `evidence/session2/`, save `session2_analytics_outputs.txt`
- **What it contains:** Responsive 5-chart dashboard (KPI strip, Branch & Term, Monthly Trend, Category × Buyer Type, Exam Week Lift & College Spend, SCD2 Price Impact), live HTTP server (`http://localhost:8765`), and captured Q1–Q6 + plan outputs.
- **Checklist:** `2.9`, `2.10`, `2.11`, `2.12`
- **Commit & Push:**
```bash
git pull --rebase origin main
git add dashboard/index.html dashboard/server.py dashboard/README.md evidence/session2/session2_analytics_outputs.txt
git commit -m "feat(dashboard): build 5-chart interactive web dashboard and analytics evidence"
git push -u origin HEAD
```

---

## Phase 3 — Session 3: Governance, Security, & Recovery (30 points)

### 26. Implement PostgreSQL Row-Level Security (RLS)
- **Owner:** Jan Enzo Bactad — Data Steward
- **Folder & File:** create `sql/07_security/`, inside it create `01_row_level_security.sql`
- **What it contains:** Creates `branch_manager`, per-branch login roles (`mgr_bks_main`, `mgr_bks_qpav`, `mgr_cnt_carp`, `mgr_cnt_tyk`), `mart.branch_manager_access`, least-privilege `GRANT SELECT`, and one data-driven RLS policy (`branch_manager_isolation`) on `mart.fct_sales`, plus owner vs branch-manager verification queries.
- **Checklist:** `3.1` (Row-level security)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/07_security/01_row_level_security.sql
git commit -m "feat(security): enforce branch-level Row-Level Security on fct_sales"
git push -u origin HEAD
```

### 27. Document end-to-end data & column lineage
- **Owner:** Jan Enzo Bactad — Data Steward
- **Folder & File:** update `docs/06_lineage_template.md`
- **What it contains:** Complete Mermaid diagram from `source/01..06_*.sql` through `src`, `stg`, `int`, `rej`, `mart`/`shared`, `mart.v_net_sales`, and `dashboard/index.html`, plus column-level lineage tracing `line_total -> line_amount -> net_sales_amount -> net_sales`.
- **Checklist:** `3.2` (Lineage)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add docs/06_lineage_template.md
git commit -m "docs(lineage): document end-to-end table and column lineage"
git push -u origin HEAD
```

### 28. Build backup/restore scripts & record recovery drill evidence
- **Owner:** Miguel Andrei Acerda — Performance Tuner
- **Folders & Files:** inside `sql/08_ops/`, create `backup.sh`, `restore.sh`, `backup.ps1`, `restore.ps1`, update `backup_and_restore.md`; create `evidence/session3/`, inside it save `session3_outputs.txt`
- **What it contains:** Automated `pg_dump -Fc` (`921,996 bytes`, `0.799 s`) and `pg_restore` (`0.239 s`) scripts that also restore `CASCADE`-dropped views, MV, covering index, and RLS policies after `DROP TABLE mart.fct_sales CASCADE;`, plus drill results and RLS outputs.
- **Checklist:** `3.1`, `3.3` (Recovery drill)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add sql/08_ops/backup.sh sql/08_ops/restore.sh sql/08_ops/backup.ps1 sql/08_ops/restore.ps1 sql/08_ops/backup_and_restore.md evidence/session3/session3_outputs.txt
git commit -m "ops(recovery): add pg_dump/pg_restore scripts and recovery drill evidence"
git push -u origin HEAD
```

### 29. Complete the one-page operational runbook
- **Owner:** Dartagnan Philippe Barcelon — ETL Engineer *(with all members)*
- **Folder & File:** update `docs/07_runbook_template.md`
- **What it contains:** One-page copy-pasteable runbook covering first-time load, daily CDC, safe rerun/backfill, backup, restore + CASCADE recovery, and test-failure/staleness triage.
- **Checklist:** `3.4` (Runbook)
- **Commit & Push:**
```bash
git pull --rebase origin main
git add docs/07_runbook_template.md
git commit -m "docs(runbook): complete one-page warehouse operations runbook"
git push -u origin HEAD
```

### 30. Finalize `README.md` for fresh-laptop reproducibility
- **Owner:** Miguel Andrei Acerda — Performance Tuner *(with all members)*
- **Folder & File:** update `README.md`
- **What it contains:** Final repository tree (`2.8` Layers) and exact step-by-step commands to rebuild, test, launch the dashboard, and verify security/recovery from scratch.
- **Checklist:** `2.8` (Layers), fresh-laptop reproducibility
- **Commit & Push:**
```bash
git pull --rebase origin main
git add README.md
git commit -m "docs(readme): finalize end-to-end setup and execution instructions"
git push -u origin HEAD
```
