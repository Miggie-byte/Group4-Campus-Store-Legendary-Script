-- SESSION 1, task 3: Surrogate key lookup and fact load        Lead: ETL Engineer
-- Looks up date_key, term_key, branch_key, product_key (SCD2 time-bounded), customer_key,
-- and idempotently upserts into mart.fct_sales.
-- Also defines mart.load_fct_sales_from_int() for reuse in Session 2 CDC & backfill.
\set ON_ERROR_STOP on

CREATE OR REPLACE FUNCTION mart.load_fct_sales_from_int()
RETURNS TABLE(inserted_or_updated integer)
LANGUAGE plpgsql
AS $$
DECLARE
    v_has_oc boolean;
    v_cnt    integer := 0;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'mart' AND table_name = 'fct_sales' AND column_name = 'order_channel'
    ) INTO v_has_oc;

    IF v_has_oc THEN
        EXECUTE $sql$
            INSERT INTO mart.fct_sales (
                receipt_no, line_no, date_key, term_key, branch_key, product_key, customer_key,
                txn_type, payment_method, quantity, unit_price, discount_amount, line_amount,
                sold_at, source_updated_at, order_channel
            )
            SELECT
                s.receipt_no,
                s.line_no,
                d.date_key,
                d.term_key,
                b.branch_key,
                p.product_key,
                COALESCE(c.customer_key, -1) AS customer_key,
                s.txn_type,
                s.payment_method,
                s.quantity,
                s.unit_price,
                s.discount_amount,
                s.line_amount,
                s.sold_at,
                s.source_updated_at,
                COALESCE(s.order_channel, 'UNKNOWN') AS order_channel
            FROM int.int_sales s
            JOIN shared.dim_date d
              ON d.full_date = s.sold_at::date
            JOIN mart.dim_branch b
              ON b.branch_code = s.branch_code
            JOIN mart.dim_product p
              ON p.product_code = s.product_code
             AND s.sold_at >= p.valid_from
             AND s.sold_at <  p.valid_to
            LEFT JOIN mart.dim_customer c
              ON c.customer_id = s.customer_id
            ON CONFLICT (receipt_no, line_no) DO UPDATE SET
                date_key          = EXCLUDED.date_key,
                term_key          = EXCLUDED.term_key,
                branch_key        = EXCLUDED.branch_key,
                product_key       = EXCLUDED.product_key,
                customer_key      = EXCLUDED.customer_key,
                txn_type          = EXCLUDED.txn_type,
                payment_method    = EXCLUDED.payment_method,
                quantity          = EXCLUDED.quantity,
                unit_price        = EXCLUDED.unit_price,
                discount_amount   = EXCLUDED.discount_amount,
                line_amount       = EXCLUDED.line_amount,
                sold_at           = EXCLUDED.sold_at,
                source_updated_at = EXCLUDED.source_updated_at,
                order_channel     = COALESCE(NULLIF(EXCLUDED.order_channel, 'UNKNOWN'), mart.fct_sales.order_channel)
            WHERE (
                mart.fct_sales.date_key, mart.fct_sales.term_key, mart.fct_sales.branch_key,
                mart.fct_sales.product_key, mart.fct_sales.customer_key, mart.fct_sales.txn_type,
                mart.fct_sales.payment_method, mart.fct_sales.quantity, mart.fct_sales.unit_price,
                mart.fct_sales.discount_amount, mart.fct_sales.line_amount, mart.fct_sales.sold_at,
                mart.fct_sales.source_updated_at, mart.fct_sales.order_channel
            ) IS DISTINCT FROM (
                EXCLUDED.date_key, EXCLUDED.term_key, EXCLUDED.branch_key,
                EXCLUDED.product_key, EXCLUDED.customer_key, EXCLUDED.txn_type,
                EXCLUDED.payment_method, EXCLUDED.quantity, EXCLUDED.unit_price,
                EXCLUDED.discount_amount, EXCLUDED.line_amount, EXCLUDED.sold_at,
                EXCLUDED.source_updated_at, COALESCE(NULLIF(EXCLUDED.order_channel, 'UNKNOWN'), mart.fct_sales.order_channel)
            )
            AND EXCLUDED.source_updated_at >= mart.fct_sales.source_updated_at
        $sql$;
    ELSE
        INSERT INTO mart.fct_sales (
            receipt_no, line_no, date_key, term_key, branch_key, product_key, customer_key,
            txn_type, payment_method, quantity, unit_price, discount_amount, line_amount,
            sold_at, source_updated_at
        )
        SELECT
            s.receipt_no,
            s.line_no,
            d.date_key,
            d.term_key,
            b.branch_key,
            p.product_key,
            COALESCE(c.customer_key, -1) AS customer_key,
            s.txn_type,
            s.payment_method,
            s.quantity,
            s.unit_price,
            s.discount_amount,
            s.line_amount,
            s.sold_at,
            s.source_updated_at
        FROM int.int_sales s
        JOIN shared.dim_date d
          ON d.full_date = s.sold_at::date
        JOIN mart.dim_branch b
          ON b.branch_code = s.branch_code
        JOIN mart.dim_product p
          ON p.product_code = s.product_code
         AND s.sold_at >= p.valid_from
         AND s.sold_at <  p.valid_to
        LEFT JOIN mart.dim_customer c
          ON c.customer_id = s.customer_id
        ON CONFLICT (receipt_no, line_no) DO UPDATE SET
            date_key          = EXCLUDED.date_key,
            term_key          = EXCLUDED.term_key,
            branch_key        = EXCLUDED.branch_key,
            product_key       = EXCLUDED.product_key,
            customer_key      = EXCLUDED.customer_key,
            txn_type          = EXCLUDED.txn_type,
            payment_method    = EXCLUDED.payment_method,
            quantity          = EXCLUDED.quantity,
            unit_price        = EXCLUDED.unit_price,
            discount_amount   = EXCLUDED.discount_amount,
            line_amount       = EXCLUDED.line_amount,
            sold_at           = EXCLUDED.sold_at,
            source_updated_at = EXCLUDED.source_updated_at
        WHERE (
            mart.fct_sales.date_key, mart.fct_sales.term_key, mart.fct_sales.branch_key,
            mart.fct_sales.product_key, mart.fct_sales.customer_key, mart.fct_sales.txn_type,
            mart.fct_sales.payment_method, mart.fct_sales.quantity, mart.fct_sales.unit_price,
            mart.fct_sales.discount_amount, mart.fct_sales.line_amount, mart.fct_sales.sold_at,
            mart.fct_sales.source_updated_at
        ) IS DISTINCT FROM (
            EXCLUDED.date_key, EXCLUDED.term_key, EXCLUDED.branch_key,
            EXCLUDED.product_key, EXCLUDED.customer_key, EXCLUDED.txn_type,
            EXCLUDED.payment_method, EXCLUDED.quantity, EXCLUDED.unit_price,
            EXCLUDED.discount_amount, EXCLUDED.line_amount, EXCLUDED.sold_at,
            EXCLUDED.source_updated_at
        )
        AND EXCLUDED.source_updated_at >= mart.fct_sales.source_updated_at;
    END IF;

    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    INSERT INTO audit.load_log (step_name, batch_tag, rows_read, rows_inserted, notes)
    SELECT 'load_fct_sales', 'mart_upsert', (SELECT count(*) FROM int.int_sales), v_cnt,
           'Upserted int.int_sales into mart.fct_sales with SCD2 product lookup';

    RETURN QUERY SELECT v_cnt;
END;
$$;

SELECT * FROM mart.load_fct_sales_from_int();

-- Evidence 1.4: Fact count and verification that no fact row has a missing or wrong key
SELECT count(*) AS fct_sales_rows FROM mart.fct_sales;

SELECT
    count(*) FILTER (WHERE d.date_key IS NULL) AS missing_date_key,
    count(*) FILTER (WHERE t.term_key IS NULL) AS missing_term_key,
    count(*) FILTER (WHERE b.branch_key IS NULL) AS missing_branch_key,
    count(*) FILTER (WHERE p.product_key IS NULL OR f.sold_at < p.valid_from OR f.sold_at >= p.valid_to) AS wrong_or_missing_product_key,
    count(*) FILTER (WHERE c.customer_key IS NULL) AS missing_customer_key
FROM mart.fct_sales f
LEFT JOIN shared.dim_date d     ON d.date_key = f.date_key
LEFT JOIN shared.dim_term t     ON t.term_key = f.term_key
LEFT JOIN mart.dim_branch b     ON b.branch_key = f.branch_key
LEFT JOIN mart.dim_product p    ON p.product_key = f.product_key
LEFT JOIN mart.dim_customer c   ON c.customer_key = f.customer_key;

-- Evidence 1.10: EXPLAIN (ANALYZE, BUFFERS) of the fact load lookup query
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    s.receipt_no, s.line_no, d.date_key, d.term_key, b.branch_key, p.product_key,
    COALESCE(c.customer_key, -1) AS customer_key, s.txn_type, s.payment_method,
    s.quantity, s.unit_price, s.discount_amount, s.line_amount, s.sold_at, s.source_updated_at
FROM int.int_sales s
JOIN shared.dim_date d   ON d.full_date = s.sold_at::date
JOIN mart.dim_branch b   ON b.branch_code = s.branch_code
JOIN mart.dim_product p  ON p.product_code = s.product_code
                        AND s.sold_at >= p.valid_from AND s.sold_at < p.valid_to
LEFT JOIN mart.dim_customer c ON c.customer_id = s.customer_id;
