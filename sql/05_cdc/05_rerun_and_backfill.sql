-- SESSION 2, task 4: Rerun and backfill                        Lead: ETL Engineer + Data Steward
-- Prerequisite:
--   Part A can run anytime after Session 2 task 3.
--   Part B requires source/06_reextract_2026-03-17.sql to have been run.
--
-- a) RERUN: Re-run the whole load from the start of src.sales + change log.
--    Totals must remain identical and deleted rows must NOT return.
-- b) BACKFILL: Load src.sales_reextract_20260317 (all branches for 2026-03-17).
--    Loads only the missing branch's rows (CNT-CARP), then loads a second time to prove idempotency.
\set ON_ERROR_STOP on

-- ================================================================ PART A: FULL RERUN
CREATE TEMP TABLE _rerun_check (
    phase           text,
    fct_rows        bigint,
    gross_pesos     numeric(14,2),
    net_sales_pesos numeric(14,2)
);

INSERT INTO _rerun_check
SELECT '1_BEFORE_RERUN', count(*),
       coalesce(sum(line_amount), 0),
       coalesce(sum(CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END), 0)
FROM mart.fct_sales;

-- Re-stage full source, clean, load dimensions, load fact, and re-check change log
\i sql/01_staging/01_stage_source.sql
\i sql/02_intermediate/01_clean_sales.sql
\i sql/02_intermediate/02_clean_dimensions.sql
\i sql/03_marts/01_load_dimensions.sql
\i sql/03_marts/02_load_fct_sales.sql
\i sql/05_cdc/02_change_log_load.sql

INSERT INTO _rerun_check
SELECT '2_AFTER_RERUN', count(*),
       coalesce(sum(line_amount), 0),
       coalesce(sum(CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END), 0)
FROM mart.fct_sales;

-- ================================================================ PART B: BACKFILL 2026-03-17
CREATE TEMP TABLE _backfill_check (
    phase               text,
    mar17_rows          bigint,
    mar17_net_sales     numeric(14,2),
    other_days_rows     bigint,
    other_days_net      numeric(14,2)
);

INSERT INTO _backfill_check
SELECT '1_BEFORE_BACKFILL',
       count(*) FILTER (WHERE date_key = 20260317),
       coalesce(sum(CASE WHEN date_key = 20260317 THEN CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END ELSE 0 END), 0),
       count(*) FILTER (WHERE date_key <> 20260317),
       coalesce(sum(CASE WHEN date_key <> 20260317 THEN CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END ELSE 0 END), 0)
FROM mart.fct_sales;

-- Reusable helper block to load src.sales_reextract_20260317 if present
DO $$
BEGIN
    IF to_regclass('src.sales_reextract_20260317') IS NULL THEN
        RAISE EXCEPTION 'src.sales_reextract_20260317 does not exist. Run source/06_reextract_2026-03-17.sql first.';
    END IF;
END $$;

-- First backfill pass
TRUNCATE TABLE int.sales_batch_input;
INSERT INTO int.sales_batch_input (
    receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
    txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
)
SELECT receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
       txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
FROM src.sales_reextract_20260317;

CALL int.process_sales_batch('backfill_20260317', false);
SELECT * FROM mart.load_fct_sales_from_int();

INSERT INTO _backfill_check
SELECT '2_AFTER_FIRST_BACKFILL',
       count(*) FILTER (WHERE date_key = 20260317),
       coalesce(sum(CASE WHEN date_key = 20260317 THEN CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END ELSE 0 END), 0),
       count(*) FILTER (WHERE date_key <> 20260317),
       coalesce(sum(CASE WHEN date_key <> 20260317 THEN CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END ELSE 0 END), 0)
FROM mart.fct_sales;

-- Second backfill pass (idempotency proof)
TRUNCATE TABLE int.sales_batch_input;
INSERT INTO int.sales_batch_input (
    receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
    txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
)
SELECT receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
       txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
FROM src.sales_reextract_20260317;

CALL int.process_sales_batch('backfill_20260317', false);
SELECT * FROM mart.load_fct_sales_from_int();

INSERT INTO _backfill_check
SELECT '3_AFTER_SECOND_BACKFILL',
       count(*) FILTER (WHERE date_key = 20260317),
       coalesce(sum(CASE WHEN date_key = 20260317 THEN CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END ELSE 0 END), 0),
       count(*) FILTER (WHERE date_key <> 20260317),
       coalesce(sum(CASE WHEN date_key <> 20260317 THEN CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END ELSE 0 END), 0)
FROM mart.fct_sales;

-- Evidence 2.6: Rerun totals & deleted rows stay deleted
SELECT * FROM _rerun_check ORDER BY phase;

SELECT d.receipt_no, d.line_no,
       EXISTS (SELECT 1 FROM mart.fct_sales f WHERE f.receipt_no = d.receipt_no AND f.line_no = d.line_no) AS resurrected
FROM audit.deleted_sales_keys d
ORDER BY d.deleted_lsn;

-- Evidence 2.7: Backfill totals before, after 1st load, after 2nd load, and 2026-03-17 per branch
SELECT * FROM _backfill_check ORDER BY phase;

SELECT b.branch_code, count(*) AS rows_20260317,
       sum(CASE WHEN f.txn_type = 'SALE' THEN f.line_amount ELSE -f.line_amount END) AS net_sales_20260317
FROM mart.fct_sales f
JOIN mart.dim_branch b ON b.branch_key = f.branch_key
WHERE f.date_key = 20260317
GROUP BY b.branch_code
ORDER BY b.branch_code;
