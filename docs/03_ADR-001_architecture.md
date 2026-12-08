# ADR-001: Architecture of the Campus Store mart

**Status:** Accepted (given). **Date:** November 2026. **Decided by:** the course, for all groups.

## Context

The store's point-of-sale (POS) system keeps only current data and exports it with problems:
mixed date formats, repeated rows, codes typed in different ways. The manager needs trusted sales
numbers by branch, product, term and buyer type, and a history of prices. The team is 4 to 5 students,
on laptops, with free tools, for three lab sessions. The same patterns will be reused in the Course Project,
where six marts must join through shared dimensions.

## Decision

1. **Kimball dimensional mart.** One star schema for one business process (retail sales), at the grain of one receipt line.
2. **ELT inside PostgreSQL 16.** Load the source as it is, then clean and transform with SQL in the database. dbt is allowed; the layers stay the same.
3. **Three layers.** `stg` (source copy, unchanged) → `int` (cleaned, typed, conformed) → `mart` (dimensions and facts). Rejected rows go to `rej`. Load logs, watermarks and test results go to `audit`.
4. **Conformed dimensions in their own schema.** `shared.dim_date`, `dim_term`, `dim_student`, `dim_program`, `dim_college` are built once and reused by every mart.
5. **Type 2 history for product price.** The source overwrites prices; the warehouse keeps each price period.
6. **Loads can be run again safely.** A fact row is identified by `receipt_no` + `line_no`. Loading the same data twice must give the same result.
7. **Bad rows are rejected, not dropped and not guessed.** Every rejected row is kept with a reason.
8. **Security in the database.** Row-level security is done in PostgreSQL, so it holds under any dashboard tool.

## Options that were not chosen

| Option | Why not here |
|---|---|
| Inmon: a normalized enterprise warehouse first, marts later | Too much modeling before any answer; three sessions is not enough |
| Data Vault (hubs, links, satellites) | Good for many changing sources and audit needs; too many tables for one small source |
| One big table | Fast to build, but no shared dimensions for the project and no clean place for price history |
| ETL outside the database | Extra tools to install; SQL in PostgreSQL is what the class already knows |

## What this decision costs

- Queries need joins. That is accepted; the tables are small.
- Type 2 makes the product lookup depend on the sale time. Late sales must be checked.
- Shared dimensions need agreed standards (see `02_grain_and_star_schema.md`).

## Decisions made by our group

### ADR-002: Plain SQL scripts inside PostgreSQL 18 (over dbt)
We chose plain SQL scripts (`sql/01_staging/` through `sql/07_security/`) executed with `psql -v ON_ERROR_STOP=1` rather than dbt. Plain SQL matches the course setup, requires zero extra tooling on laptops, and lets us encapsulate reusable batch cleaning (`int.process_sales_batch`), SCD Type 2 lookups (`mart.load_fct_sales_from_int`), and PostgreSQL Row-Level Security (`CREATE POLICY`) directly inside the database.

### ADR-003: Change-log deletes (`op = 'D'`) use hard delete + tombstone table
When `src.sales_change_log` emits `op = 'D'`, we delete the row from `mart.fct_sales` and `int.int_sales` so voided lines never appear in fact queries or net sales totals, **and** we record `(receipt_no, line_no, deleted_lsn, deleted_at)` in `audit.deleted_sales_keys`. During full source reruns, `int.process_sales_batch` skips any `src.sales` row whose key has a tombstone with `deleted_at >= source_updated_at`, guaranteeing deleted rows (such as `CNT-CARP-20260506-0005` line `1`) do not resurrect.

### ADR-004: Placement of `order_channel` as a degenerate dimension on `mart.fct_sales`
After the May 18 POS upgrade (`source/05_late_sales_and_new_column_may19.sql`), `order_channel` (`COUNTER`, `PREORDER_APP`) is added directly to `stg.stg_sales`, `rej.rej_sales`, `int.int_sales`, and `mart.fct_sales` (`NOT NULL DEFAULT 'UNKNOWN'`) as a degenerate dimension—matching `txn_type` and `payment_method` already on `mart.fct_sales`. Pre-upgrade rows default to `'UNKNOWN'` and remain 100% valid without inflating joins with a 3-row dimension table.

### ADR-005: Deterministic conflict resolution for duplicate students, courses, and receipt lines
- **Receipt lines (`src.sales`)**: Exact duplicates across all columns are collapsed to one row; conflicting rows sharing `(receipt_no, line_no)` keep the row with the newest `updated_at` (`ORDER BY updated_at DESC, src_ctid DESC`).
- **Students (`src.enroll_students`)**: Conflicting rows sharing normalized `student_id` (`S2024005`, `S2024031`) keep the record with the highest valid `year_level`, then non-null `program_code`, then latest extract order (`ctid DESC`); superseded records are logged in `rej.rej_enrollment`.
- **Courses (`src.enroll_courses`)**: Conflicting rows sharing `course_code` (`CS102`, `ENGR102`) keep the latest extract record (`ctid DESC`), preferring the standardized college mapping (`ENGR102` -> `CoE`); superseded records are logged in `rej.rej_enrollment`.

### ADR-006: Additions to the given schema (`02_star_schema.sql`)
All given tables, columns, and grains in `sql/00_setup/02_star_schema.sql` remain unchanged. Additions:
- `mart.fct_sales.order_channel text NOT NULL DEFAULT 'UNKNOWN'` (POS upgrade column, Session 2 Task 3).
- `mart.idx_fct_sales_branch_term_product_cov` covering index and `mart.mv_branch_term_product_sales` materialized view (Performance Tuner, Session 2 Task 6).
- `mart.branch_manager_access`, `mart.v_net_sales`, and `mart.v_net_sales_kpi` (governed metric & RLS, Session 2 Task 7 & Session 3 Task 1).
- Supporting `rej.*` (`rej_sales`, `rej_enrollment`) and `audit.*` (`load_watermarks`, `load_log`, `cleaning_rule_stats`, `test_results`, `alerts`, `deleted_sales_keys`, `applied_change_log_events`) tables in `sql/00_setup/03_audit_and_reject_tables.sql`.
