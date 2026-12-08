-- SESSION 2, task 1a: CDC with a watermark                     Lead: ETL Engineer
-- Prerequisite: run source/02_source_changes_to_may07.sql (or any newer src.sales delta).
-- Loads ONLY src.sales rows with updated_at > audit.load_watermarks.watermark_ts,
-- cleans & deduplicates them via int.process_sales_batch(), upserts into mart.fct_sales,
-- and advances the watermark. Safe to run twice (second run picks up 0 rows).
\set ON_ERROR_STOP on

-- Capture one corrected row BEFORE upsert (when it exists in mart.fct_sales and is in the delta)
CREATE TEMP TABLE _wm_before_sample AS
SELECT f.receipt_no, f.line_no, f.quantity, f.discount_amount, f.line_amount, f.source_updated_at
FROM mart.fct_sales f
JOIN audit.load_watermarks w ON w.source_name = 'src.sales'
JOIN src.sales s
  ON trim(s.receipt_no) = f.receipt_no
 AND trim(s.line_no) ~ '^[1-9][0-9]*$'
 AND trim(s.line_no)::integer = f.line_no
WHERE s.updated_at::timestamp > w.watermark_ts
ORDER BY f.receipt_no, f.line_no
LIMIT 5;

CREATE TEMP TABLE _wm_run_summary (
    watermark_before    timestamp,
    watermark_after     timestamp,
    rows_picked_up      integer,
    rows_inserted       integer,
    rows_updated        integer,
    rows_rejected       integer,
    dups_removed        integer
);

DO $$
DECLARE
    v_wm_before     timestamp;
    v_wm_after      timestamp;
    v_has_oc        boolean;
    v_picked_up     integer := 0;
    v_already_in_mart integer := 0;
    v_valid_batch   integer := 0;
    v_inserted      integer := 0;
    v_updated       integer := 0;
    v_rejected      integer := 0;
    v_dups          integer := 0;
    v_batch_tag     text;
BEGIN
    SELECT watermark_ts INTO v_wm_before
    FROM audit.load_watermarks
    WHERE source_name = 'src.sales';

    IF v_wm_before IS NULL THEN
        RAISE EXCEPTION 'Watermark for src.sales not initialized. Run Session 1 first.';
    END IF;

    TRUNCATE TABLE int.sales_batch_input;

    SELECT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'src' AND table_name = 'sales' AND column_name = 'order_channel'
    ) INTO v_has_oc;

    IF v_has_oc THEN
        EXECUTE 'ALTER TABLE stg.stg_sales ADD COLUMN IF NOT EXISTS order_channel text';
        EXECUTE '
            INSERT INTO int.sales_batch_input (
                receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
                txn_type, quantity, unit_price, discount, line_total, payment_method,
                updated_at, order_channel
            )
            SELECT receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
                   txn_type, quantity, unit_price, discount, line_total, payment_method,
                   updated_at, order_channel
            FROM src.sales
            WHERE updated_at::timestamp > $1' USING v_wm_before;
    ELSE
        INSERT INTO int.sales_batch_input (
            receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
            txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
        )
        SELECT receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
               txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
        FROM src.sales
        WHERE updated_at::timestamp > v_wm_before;
    END IF;

    SELECT count(*) INTO v_picked_up FROM int.sales_batch_input;

    IF v_picked_up = 0 THEN
        INSERT INTO _wm_run_summary VALUES (v_wm_before, v_wm_before, 0, 0, 0, 0, 0);
        RAISE NOTICE 'Watermark CDC: 0 new rows since %.', v_wm_before;
        RETURN;
    END IF;

    SELECT max(int.parse_sold_at(updated_at)) INTO v_wm_after FROM int.sales_batch_input;
    v_batch_tag := 'cdc_watermark_' || to_char(v_wm_after, 'YYYYMMDD_HH24MISS');

    -- Refresh stg.stg_sales so staging stays in sync with src.sales
    TRUNCATE TABLE stg.stg_sales;
    IF v_has_oc THEN
        EXECUTE '
            INSERT INTO stg.stg_sales (
                receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
                txn_type, quantity, unit_price, discount, line_total, payment_method,
                updated_at, order_channel
            )
            SELECT receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
                   txn_type, quantity, unit_price, discount, line_total, payment_method,
                   updated_at, order_channel
            FROM src.sales';
    ELSE
        INSERT INTO stg.stg_sales (
            receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
            txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
        )
        SELECT receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
               txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
        FROM src.sales;
    END IF;

    CALL int.process_sales_batch(v_batch_tag, false);

    SELECT count(*) INTO v_valid_batch
    FROM int.int_sales WHERE _batch_tag = v_batch_tag;

    SELECT count(*) INTO v_already_in_mart
    FROM int.int_sales s
    JOIN mart.fct_sales f ON f.receipt_no = s.receipt_no AND f.line_no = s.line_no
    WHERE s._batch_tag = v_batch_tag;

    v_updated := v_already_in_mart;
    v_inserted := v_valid_batch - v_already_in_mart;

    PERFORM mart.load_fct_sales_from_int();

    UPDATE audit.load_watermarks
    SET watermark_ts = v_wm_after,
        updated_at   = now()
    WHERE source_name = 'src.sales';

    SELECT rows_rejected, duplicates_removed
    INTO v_rejected, v_dups
    FROM audit.load_log
    WHERE step_name = 'process_sales_batch' AND batch_tag = v_batch_tag
    ORDER BY load_id DESC LIMIT 1;

    INSERT INTO audit.load_log (step_name, batch_tag, rows_read, rows_inserted, rows_updated, rows_rejected, duplicates_removed, notes)
    VALUES ('01_watermark_load', v_batch_tag, v_picked_up, v_inserted, v_updated, v_rejected, v_dups,
            format('watermark %s -> %s', v_wm_before, v_wm_after));

    INSERT INTO _wm_run_summary VALUES (v_wm_before, v_wm_after, v_picked_up, v_inserted, v_updated, v_rejected, v_dups);
END $$;

-- Evidence 2.1: Watermark before/after, row counts, and corrected row before/after
SELECT * FROM _wm_run_summary;

SELECT 'BEFORE' AS state, b.receipt_no, b.line_no, b.quantity, b.discount_amount, b.line_amount, b.source_updated_at
FROM _wm_before_sample b
UNION ALL
SELECT 'AFTER' AS state, f.receipt_no, f.line_no, f.quantity, f.discount_amount, f.line_amount, f.source_updated_at
FROM mart.fct_sales f
JOIN _wm_before_sample b ON b.receipt_no = f.receipt_no AND b.line_no = f.line_no
ORDER BY receipt_no, line_no, state DESC;
