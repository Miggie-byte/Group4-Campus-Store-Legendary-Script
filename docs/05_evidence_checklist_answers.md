# Evidence Checklist Answers: UST Campus Store Warehouse

**Repository:** `Miggie-byte/Group4-Campus-Store`  
**Database:** PostgreSQL 18 / database `campus_store`  
**Final verified totals:** `9,359` fact lines, `₱1,541,594.50` net sales

## Team Members and Roles

| Member | Role | Evidence ownership |
|---|---|---|
| Joshua Miguel Sales | Data Architect | Star schema, dimensions, marts, SCD2 |
| Dartagnan Philippe Barcelon | ETL Engineer | Staging, cleaning, CDC, late data |
| Jan Enzo Bactad | Data Steward | Audit, tests, rejects, alerts, governance |
| Miguel Andrei Acerda | Performance Tuner | EXPLAIN/BUFFERS, dashboard performance, backup/restore |
| Jaycee Dela Rosa | Query Analyst | Governed metric, Q1-Q6, dashboard |

## Evidence Files

- Session 1: [`evidence/session1/session1_outputs.txt`](../evidence/session1/session1_outputs.txt)
- Session 2 CDC: [`evidence/session2/session2_cdc_outputs.txt`](../evidence/session2/session2_cdc_outputs.txt)
- Session 2 analytics: [`evidence/session2/session2_analytics_outputs.txt`](../evidence/session2/session2_analytics_outputs.txt)
- Session 3: [`evidence/session3/session3_outputs.txt`](../evidence/session3/session3_outputs.txt)

# Session 1: Initial Load and Data Quality

## 1.1 Staging

**Name/role:** Dartagnan Philippe Barcelon - ETL Engineer  
**Query/command:**
```powershell
psql -U postgres -d campus_store -f sql/01_staging/01_stage_source.sql
```

```sql
SELECT tbl, src_rows, stg_rows, (src_rows = stg_rows) AS counts_match
FROM (
    SELECT 'branches' AS tbl, (SELECT count(*) FROM src.branches) AS src_rows, (SELECT count(*) FROM stg.stg_branches) AS stg_rows
    UNION ALL SELECT 'products', (SELECT count(*) FROM src.products), (SELECT count(*) FROM stg.stg_products)
    UNION ALL SELECT 'customers', (SELECT count(*) FROM src.customers), (SELECT count(*) FROM stg.stg_customers)
    UNION ALL SELECT 'academic_calendar', (SELECT count(*) FROM src.academic_calendar), (SELECT count(*) FROM stg.stg_academic_calendar)
    UNION ALL SELECT 'sales', (SELECT count(*) FROM src.sales), (SELECT count(*) FROM stg.stg_sales)
    UNION ALL SELECT 'enroll_students', (SELECT count(*) FROM src.enroll_students), (SELECT count(*) FROM stg.stg_enroll_students)
    UNION ALL SELECT 'enroll_courses', (SELECT count(*) FROM src.enroll_courses), (SELECT count(*) FROM stg.stg_enroll_courses)
    UNION ALL SELECT 'enroll_enrollments', (SELECT count(*) FROM src.enroll_enrollments), (SELECT count(*) FROM stg.stg_enroll_enrollments)
) counts
ORDER BY tbl;
```

**Output:**
```text
academic_calendar  3  3  t
branches           4  4  t
customers          76 76  t
enroll_courses     33 33  t
enroll_enrollments 106 106 t
enroll_students    73 73  t
products           41 41  t
sales              8815 8815 t
```

**Interpretation:** Every staging table has the same row count as its source table. The initial load staging step therefore preserves all source rows before cleaning.

## 1.2 Cleaning Rules

**Name/role:** Dartagnan Philippe Barcelon - ETL Engineer; Jan Enzo Bactad - Data Steward  
**Query/command:**
```sql
CALL int.process_sales_batch('src_sales_full', false);
SELECT entity, rule_name, action_type, rows_touched, description
FROM audit.cleaning_rule_stats
WHERE batch_tag = 'src_sales_full'
ORDER BY rule_name;
```

**Output:** Sales rules touched 12 exact duplicates, 3 conflicting duplicates, 162 blank discounts, 221 date formats, 78 money formats, 95 branch codes, 142 product codes, 94 transaction types, and 20 rejected rows. Duplicate and reject counts are separate from ordinary fixes.

**Interpretation:** Normalization is explicit and measurable. Invalid sales were quarantined rather than silently included in the mart.

## 1.3 Dimensions

**Name/role:** Joshua Miguel Sales - Data Architect  
**Query/command:**
```sql
SELECT 'shared.dim_term' AS dimension_table, count(*) AS row_count FROM shared.dim_term
UNION ALL SELECT 'shared.dim_date', count(*) FROM shared.dim_date
UNION ALL SELECT 'mart.dim_branch', count(*) FROM mart.dim_branch
UNION ALL SELECT 'mart.dim_product', count(*) FROM mart.dim_product
UNION ALL SELECT 'mart.dim_customer', count(*) FROM mart.dim_customer
ORDER BY dimension_table;

SELECT * FROM shared.dim_term ORDER BY term_key;
SELECT * FROM mart.dim_customer WHERE customer_key = -1;
```

**Output:**
```text
mart.dim_branch: 4
mart.dim_customer: 76
mart.dim_product: 40
shared.dim_date: 365
shared.dim_term: 4
```

**Unknown members:** `dim_customer` has `customer_key = -1` / `UNKNOWN`; `shared.dim_term` has `term_key = -1` / `NO-TERM`. The term row has academic year `N/A`, name `Outside Term`, and null start/end dates.

**Interpretation:** The dimensions were loaded completely and include required unknown members for safe fact-key resolution.

## 1.4 Surrogate Keys

**Name/role:** Joshua Miguel Sales - Data Architect  
**Query/command:**
```sql
SELECT count(*) AS fct_sales_rows FROM mart.fct_sales;

SELECT
    count(*) FILTER (WHERE d.date_key IS NULL) AS missing_date_key,
    count(*) FILTER (WHERE t.term_key IS NULL) AS missing_term_key,
    count(*) FILTER (WHERE b.branch_key IS NULL) AS missing_branch_key,
    count(*) FILTER (WHERE p.product_key IS NULL OR f.sold_at < p.valid_from OR f.sold_at >= p.valid_to) AS wrong_or_missing_product_key,
    count(*) FILTER (WHERE c.customer_key IS NULL) AS missing_customer_key
FROM mart.fct_sales f
LEFT JOIN shared.dim_date d ON d.date_key = f.date_key
LEFT JOIN shared.dim_term t ON t.term_key = f.term_key
LEFT JOIN mart.dim_branch b ON b.branch_key = f.branch_key
LEFT JOIN mart.dim_product p ON p.product_key = f.product_key
LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key;
```

**Output:**
```text
fct_sales_rows = 8780
missing_date_key = 0
missing_term_key = 0
missing_branch_key = 0
wrong_or_missing_product_key = 0
missing_customer_key = 0
```

**Interpretation:** All 8,780 initial fact rows resolve to valid surrogate keys or the approved unknown-member keys.

## 1.5 Audit Totals

**Name/role:** Jan Enzo Bactad - Data Steward  
**Query/command:** `psql -U postgres -d campus_store -f sql/04_tests/02_audit_totals.sql`

**Output:** Initial reconciliation:
```text
source rows = 8815
exact duplicates = 12
conflicting duplicates = 3
rejected rows = 20
mart fact rows = 8780
unexplained row difference = 0

raw gross pesos = 1505780.60
exact duplicate pesos = 1825.80
conflicting duplicate pesos = 965.00
rejected pesos = 6330.00
mart gross line amount = 1496659.80
unexplained peso difference = 0.00
```

**Interpretation:** `8815 - 12 - 3 - 20 = 8780`; gross pesos reconcile after the same removals. No unexplained row or peso difference remains.

## 1.6 Shared Tables

**Name/role:** Joshua Miguel Sales - Data Architect  
**Query/command:** `psql -U postgres -d campus_store -f sql/03_marts/03_shared_dimensions.sql`

**Output:**
```text
shared.dim_college = 5
shared.dim_program = 12
shared.dim_student = 70
shared.dim_term = 4
```

The 24 observed raw college spellings mapped to five standard colleges:

| Code | Standard name |
|---|---|
| CCS | College of Computer Studies |
| CoE | College of Engineering |
| CBA | College of Business Administration |
| CAL | College of Arts and Letters |
| CoS | College of Science |

The customer/student join found 57 student customers, with 55 matched to `shared.dim_student` and 2 unmatched unknown student buyers.

**Interpretation:** Shared dimensions provide one standardized representation across the warehouse and connect 55 customers to valid student records.

## 1.7 Tests

**Name/role:** Jan Enzo Bactad - Data Steward  
**Query/command:** `psql -U postgres -d campus_store -f sql/04_tests/01_data_quality_tests.sql`

**Output:** Eight tests produced seven `PASS` results and one initial freshness `FAIL`:

```text
completeness: fct_sales_required_fields_not_null - PASS
validity: fct_sales_amounts_and_codes_valid - PASS
uniqueness: fct_sales_grain_and_dim_product_current_unique - PASS
consistency: fct_sales_referential_and_scd2_integrity - PASS
freshness: branch_feed_freshness_check - initially FAIL, then PASS after 2026-05-20
```

**Interpretation:** Structural, valid-value, unique-grain, and referential checks pass. The freshness failure correctly identified stale branch data and was resolved after the feed was refreshed.

## 1.8 Rejects

**Name/role:** Jan Enzo Bactad - Data Steward  
**Query/command:**
```sql
SELECT reject_reason, count(*) AS rejected_rows
FROM rej.rej_sales
GROUP BY reject_reason
ORDER BY rejected_rows DESC;

SELECT * FROM rej.rej_sales ORDER BY reject_id LIMIT 3;
```

**Output:**
```text
INVALID_QUANTITY 5
UNKNOWN_PRODUCT 5
LINE_TOTAL_MISMATCH 4
INVALID_SOLD_AT 3
UNKNOWN_BRANCH 2
INVALID_TXN_TYPE 1
```

Three samples: `BKS-MAIN-20250804-0007` has invalid quantity, `BKS-MAIN-20260113-0004` has unknown product, and `BKS-QPAV-20250804-0005` has invalid sold-at value.

**Interpretation:** Rejected rows are grouped and sampleable, enabling targeted correction without contaminating `mart.fct_sales`.

## 1.9 Alert

**Name/role:** Jan Enzo Bactad - Data Steward  
**Query/command:** `psql -U postgres -d campus_store -f sql/04_tests/03_freshness_alert.sql`

**Output:** As of `2026-05-01`, `BKS-QPAV` was stale: latest sale `2026-04-24`, `7` days old, against a `>2` day threshold.

**Interpretation:** The alert mechanism fires on the exact overdue branch and stores a resolvable `STALE_BRANCH` warning.

## 1.10 Plan

**Name/role:** Miguel Andrei Acerda - Performance Tuner  
**Query/command:**
```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    s.receipt_no, s.line_no, d.date_key, d.term_key, b.branch_key, p.product_key,
    COALESCE(c.customer_key, -1) AS customer_key
FROM int.int_sales s
JOIN shared.dim_date d ON d.full_date = s.sold_at::date
JOIN mart.dim_branch b ON b.branch_code = s.branch_code
JOIN mart.dim_product p ON p.product_code = s.product_code
    AND s.sold_at >= p.valid_from AND s.sold_at < p.valid_to
LEFT JOIN mart.dim_customer c ON c.customer_id = s.customer_id;
```

**Output:** Hash joins for customer, branch, date, and product lookup; `8,780` rows returned; `182` shared buffer hits in the outer hash join; execution time `18.761 ms`.

**Interpretation:** The fact-load lookup uses hash joins across small dimensions. The measured plan and buffer results confirm the initial lookup set and execution cost.

# Session 2: Change Handling and Analytics

## 2.1 Watermark Load

**Name/role:** Dartagnan Philippe Barcelon - ETL Engineer  
**Query/command:**
```powershell
psql -U postgres -d campus_store -f source/02_source_changes_to_may07.sql
psql -U postgres -d campus_store -f sql/05_cdc/01_watermark_load.sql
```

**Output:**
```text
watermark before: 2026-04-30 16:58:03
watermark after:  2026-05-07 17:55:31
rows picked up: 195
inserted: 188
updated: 5
rejected: 1
duplicates removed: 1
```

One corrected row changed from quantity `2`, discount `0`, line amount `24.00` to quantity `3`, line amount `36.00`.

**Interpretation:** The watermark advanced correctly and updates superseded stale fact values. Reconciliation after the load had `8,968` rows and `0.00` unexplained peso difference.

## 2.2 Change Log Load

**Name/role:** Dartagnan Philippe Barcelon - ETL Engineer  
**Query/command:**
```powershell
psql -U postgres -d campus_store -f source/03_change_log_may08_to_14.sql
psql -U postgres -d campus_store -f sql/05_cdc/02_change_log_load.sql
psql -U postgres -d campus_store -f sql/05_cdc/02_change_log_load.sql
```

**Output:** First run: 224 events read, last LSN `48,222,510`, 210 inserts, 7 updates, 3 deletes, 4 duplicate LSNs skipped, 0 rejected. Three deleted rows were absent from `mart.fct_sales`. Re-running produced last-LSN unchanged and inserted/updated/deleted counts of zero.

**Interpretation:** CDC applies I/U/D events once and is idempotent. Deletes become tombstones and are not resurrected by duplicate log replay.

## 2.3 SCD Type 2

**Name/role:** Joshua Miguel Sales - Data Architect  
**Query/command:**
```powershell
psql -U postgres -d campus_store -f source/04_price_change_may15.sql
psql -U postgres -d campus_store -f sql/05_cdc/03_scd2_product_price.sql
```

**Output:** Example - `BK-0003` had old row key `2` at `₱350.00`, expired `2026-05-15 06:00`, and new row key `41` at `₱380.00`, valid from that time. Its old key has 280 fact rows through `2026-05-12`; the new key has 2 fact rows on `2026-05-16`.

**Interpretation:** Sales before the effective-time boundary join to the old price row; sales after the boundary join to the new price row.

## 2.4 Late Sale

**Name/role:** Dartagnan Philippe Barcelon - ETL Engineer  
**Query/command:**
```powershell
psql -U postgres -d campus_store -f source/05_late_sales_and_new_column_may19.sql
psql -U postgres -d campus_store -f sql/05_cdc/04_late_data_and_new_column.sql
```

**Output:** Late-sale examples:

```text
CNT-TYK-20260513-9001 sold_at 2026-05-13, unit price 85.00
CNT-TYK-20260514-9002 sold_at 2026-05-14, unit price 20.00
```

**Interpretation:** Arriving later does not force the current catalog price. The SCD2 time join assigns the historical price valid on the transaction date.

## 2.5 New Column

**Name/role:** Joshua Miguel Sales - Data Architect; Dartagnan Philippe Barcelon - ETL Engineer  
**Query/command:**
```sql
ALTER TABLE stg.stg_sales ADD COLUMN IF NOT EXISTS order_channel text;
ALTER TABLE rej.rej_sales ADD COLUMN IF NOT EXISTS order_channel text;
ALTER TABLE int.int_sales ADD COLUMN IF NOT EXISTS order_channel text;
ALTER TABLE mart.fct_sales ADD COLUMN IF NOT EXISTS order_channel text NOT NULL DEFAULT 'UNKNOWN';
```

**Output:** `order_channel` is present in staging and mart fact data:

```text
staging NULL/pre-upgrade: 9074
staging COUNTER: 85
staging PREORDER_APP: 16
mart UNKNOWN: 9244
mart COUNTER: 85
mart PREORDER_APP: 16
```

**Interpretation:** Existing rows retain `UNKNOWN`/null values and remain valid; newly arriving rows populate `COUNTER` or `PREORDER_APP`. The data-location decision is recorded in [`docs/03_ADR-001_architecture.md`](03_ADR-001_architecture.md).

## 2.6 Rerun

**Name/role:** Dartagnan Philippe Barcelon - ETL Engineer  
**Query/command:** `psql -U postgres -d campus_store -f sql/05_cdc/05_rerun_and_backfill.sql`

**Output:**
```text
before rerun: 9345 rows, ₱1,573,327.10 gross, ₱1,540,838.50 net
after rerun:  9345 rows, ₱1,573,327.10 gross, ₱1,540,838.50 net
deleted rows resurrected: false
```

**Interpretation:** A full rerun leaves totals unchanged and tombstones prevent deleted facts from reappearing.

## 2.7 Backfill

**Name/role:** Dartagnan Philippe Barcelon - ETL Engineer  
**Query/command:**
```powershell
psql -U postgres -d campus_store -f source/06_reextract_2026-03-17.sql
psql -U postgres -d campus_store -f sql/05_cdc/05_rerun_and_backfill.sql
psql -U postgres -d campus_store -f sql/05_cdc/05_rerun_and_backfill.sql
```

**Output:**
```text
2026-03-17 before: 27 rows, net ₱6139.00
after first load: 41 rows, net ₱6895.00
after second load: 41 rows, net ₱6895.00
all other days: 9318 rows, net ₱1,534,699.50 before and after
```

**Interpretation:** The backfill added 14 rows and ₱756.00 once; replaying it did not add duplicates or change other days.

## 2.8 Layers

**Name/role:** Joshua Miguel Sales - Data Architect  
**Output:** The repository tree in [`README.md`](../README.md) shows:

```text
source/
sql/01_staging/
sql/02_intermediate/
sql/03_marts/
sql/04_tests/
sql/05_cdc/
sql/06_analytics/
dashboard/
evidence/
```

**Interpretation:** Raw source files are separate from staging, intermediate, mart, testing, CDC, analytics, and dashboard layers.

## 2.9 Analytical SQL

**Name/role:** Jaycee Dela Rosa - Query Analyst  
**Query/command:** `psql -U postgres -d campus_store -f sql/06_analytics/business_questions.sql`

**Output summary:**

- **Q1 ROLLUP:** Grand total `₱1,541,594.50`, branch-type subtotals `₱1,192,318.50` bookstores and `₱349,276.00` canteens. Branch and leaf checks match the grand total.
- **Q2 CUBE:** Grand total `₱1,541,594.50`. Category, customer-type, and detail-cell sums all equal the grand total.
- **Q3:** Top five products per branch and term. Example: `BKS-MAIN / 2025-1` is led by `BK-0002` at `₱36,766.00`.
- **Q4:** Monthly net sales, month-over-month changes, term running totals, and 7-day canteen moving averages are calculated.
- **Q5:** Canteens earned `₱40,128.00` in 20 exam operating days (`₱2,006.40` average) and `₱309,148.00` in 203 regular days (`₱1,522.90` average). CCS had the highest student average spend at `₱13,291.33`.
- **Q6:** Three changed products show old/new price periods and corresponding units and net sales.

**Interpretation:** All analytical queries read the governed view. The explicit ROLLUP and CUBE checks return `t`, proving no subtotal is missing or duplicated.

## 2.10 Metric

**Name/role:** Jaycee Dela Rosa - Query Analyst  
**Definition:**

```sql
CASE WHEN txn_type = 'SALE'
     THEN line_amount
     ELSE -line_amount
END
```

Net sales is the sum of sale line amounts minus refund line amounts. The definition is implemented in `mart.v_net_sales` and summarized by `mart.v_net_sales_kpi`.

**Query and result:**

```sql
SELECT * FROM mart.v_net_sales_kpi;
```

```text
total_fact_lines 9359
gross_sales 1557838.80
refund_amount 16244.30
net_sales 1541594.50
```

**Interpretation:** The SQL metric exactly matches the dashboard KPI. The view is `security_invoker`, so RLS remains effective for branch-manager users.

## 2.11 Dashboard

**Name/role:** Jaycee Dela Rosa - Query Analyst  
**Evidence:** [`dashboard/index.html`](../dashboard/index.html), [`dashboard/data.json`](../dashboard/data.json), [`dashboard/queries.sql`](../dashboard/queries.sql), and [`dashboard/README.md`](../dashboard/README.md).

**Dashboard contents:** Net-sales KPI, net sales by branch/term, category/customer CUBE, monthly trend, exam-week comparison, and price-change analysis. The dashboard is designed to show 3-5 analytical charts with the final KPI.

**Interpretation:** The dashboard is backed by live SQL against `mart.v_net_sales`, so charts use the same metric and same `₱1,541,594.50` total.

## 2.12 Plan

**Name/role:** Miguel Andrei Acerda - Performance Tuner  
**Business question:** Q3 - top products by branch and term.
**Query/command:**

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT b.branch_code, t.term_code, p.product_code, p.product_name,
       sum(v.net_units) AS net_units, sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_branch b ON b.branch_key = v.branch_key
JOIN shared.dim_term t ON t.term_key = v.term_key
JOIN mart.dim_product p ON p.product_key = v.product_key
GROUP BY b.branch_code, t.term_code, p.product_code, p.product_name;
```

```sql
CREATE INDEX idx_fct_sales_branch_term_product_cov
    ON mart.fct_sales (branch_key, term_key, product_key)
    INCLUDE (txn_type, line_amount, quantity);

CREATE MATERIALIZED VIEW mart.mv_branch_term_product_sales AS
SELECT b.branch_code, t.term_code, p.product_code, p.product_name,
       sum(v.net_units) AS net_units, sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_branch b ON b.branch_key = v.branch_key
JOIN shared.dim_term t ON t.term_key = v.term_key
JOIN mart.dim_product p ON p.product_key = v.product_key
GROUP BY b.branch_code, t.term_code, p.product_code, p.product_name;

EXPLAIN (ANALYZE, BUFFERS)
SELECT branch_code, term_code, product_code, product_name, net_units, net_sales
FROM mart.mv_branch_term_product_sales;
```

**Before:** Hash joins and a full fact-table hash aggregate, `23.895 ms` execution time, `165` shared buffer hits.

**After:** Created `idx_fct_sales_branch_term_product_cov` and materialized `mart.mv_branch_term_product_sales`. The plan became a sequential scan of the 164-row summary table with `2` shared buffer hits and `0.052 ms` execution time.

**Interpretation:** The summary table and covering index reduce repeated joins and aggregation. For this workload, planning time fell from `3.951 ms` to `1.341 ms`.

# Session 3: Governance and Recovery

## 3.1 Row-Level Security

**Name/role:** Jan Enzo Bactad - Data Steward  
**Query/command:** `psql -U postgres -d campus_store -f sql/07_security/01_row_level_security.sql`

**Role and policy:** `branch_manager`, `mgr_bks_main`, `mgr_bks_qpav`, `mgr_cnt_carp`, and `mgr_cnt_tyk` receive least-privilege `SELECT`. `mart.fct_sales` has RLS enabled and policy `branch_manager_isolation`, based on `mart.branch_manager_access`.

**Output:**

```text
owner postgres: 9359 rows, net ₱1541594.50, 4 branches
mgr_bks_main: 1915 rows, net ₱615484.50, BKS-MAIN only
mgr_cnt_tyk: 2835 rows, net ₱179005.00, CNT-TYK only
```

**Interpretation:** The owner sees all branches, while each branch manager sees only assigned branch facts. RLS is tested through real role context.

## 3.2 Lineage

**Name/role:** Jan Enzo Bactad - Data Steward  
**Evidence:** [`docs/06_lineage_template.md`](06_lineage_template.md)

**Interpretation:** The diagram traces source SQL/CSV extracts through `src`, `stg`, `int` and `rej`, to marts/shared dimensions, governed metric views, Q1-Q6, materialized summary views, and dashboard charts.

## 3.3 Recovery Drill

**Name/role:** Miguel Andrei Acerda - Performance Tuner  
**Query/command:**
```powershell
powershell -ExecutionPolicy Bypass -File sql/08_ops/backup.ps1
powershell -ExecutionPolicy Bypass -File sql/08_ops/restore.ps1
```

The break and restore commands include:
```sql
DROP TABLE mart.fct_sales CASCADE;
SELECT total_fact_lines, net_sales FROM mart.v_net_sales_kpi;
```

**Before:** `9,359` fact lines and `₱1,541,594.50` net sales.

**Backup:** `pg_dump -U postgres -Fc ... campus_store.dump`, `921,996 bytes`, `0.799 s`.

**Break:** `DROP TABLE mart.fct_sales CASCADE;` removed the fact table and dependent views, materialized view, covering index, RLS policy, and grants.

**Restore:** `pg_restore ... -t fct_sales -n mart ...`, `0.239 s`.

**After:** `9,359` fact lines and `₱1,541,594.50` net sales; both totals match.

**Post-restore fixes:** Recreate `v_net_sales` and `v_net_sales_kpi`, branch-manager RLS policy/grants, covering index, and `mv_branch_term_product_sales`.

**Interpretation:** The recovery preserved fact data and totals. The drill also identified all dependent objects that must be rebuilt after a cascaded drop.

## 3.4 Runbook

**Name/role:** Jan Enzo Bactad - Data Steward  
**Evidence:** [`docs/07_runbook_template.md`](07_runbook_template.md)

**Interpretation:** The one-page runbook covers initial load, CDC, rerun/backfill, backup, restore, test failures, stale feeds, and verification totals.

## 3.5 Demo

**Name/role:** All members  
**Live demonstration checklist:**

1. Load one change using the watermark or change-log CDC script.
2. Run a test and show a bad row quarantined in `rej.rej_sales`.
3. Answer a dashboard question using the live metric.
4. Log in as `mgr_bks_main` and show only BKS-MAIN.

**Status:** Repository evidence supports each demo step, but the live five-minute lab run must be completed and recorded by the team on presentation day.

# Last Page: Member Three-Line Summary

> Complete these lines from each member's personal contribution and experience. Do not copy another member's section.

### Joshua Miguel Sales - Data Architect

- **What I built:** Star schema, dimensions/shared dimensions, marts, and SCD2 price history.
- **What broke:** ________________________________
- **What I would change:** ________________________________

### Dartagnan Philippe Barcelon - ETL Engineer

- **What I built:** Staging, cleaning, CDC, late-data handling, and rerun/backfill processes.
- **What broke:** ________________________________
- **What I would change:** ________________________________

### Jan Enzo Bactad - Data Steward

- **What I built:** Audit reconciliation, quality tests, rejects, freshness alerts, RLS, lineage, and runbook.
- **What broke:** ________________________________
- **What I would change:** ________________________________

### Miguel Andrei Acerda - Performance Tuner

- **What I built:** Query plans, summary/index optimization, backup and restore drill.
- **What broke:** ________________________________
- **What I would change:** ________________________________

### Jaycee Dela Rosa - Query Analyst

- **What I built:** Governed net-sales metric, analytical SQL Q1-Q6, and dashboard.
- **What broke:** ________________________________
- **What I would change:** ________________________________
