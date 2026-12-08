-- SESSION 1, task 2: Cleaning rules for sales                  Lead: ETL Engineer
-- Turn stg.stg_sales into clean, typed rows in int.int_sales.
-- Rules from docs/04_source_data_dictionary.md:
--   FIX:
--     1. Trim & uppercase branch_code, product_code, customer_id, txn_type, payment_method
--     2. Empty customer_id -> NULL (walk-in)
--     3. Standardize mixed sold_at formats (YYYY-MM-DD, MM/DD/YYYY, DD-Mon-YYYY)
--     4. Strip currency labels (PHP) and thousands commas from unit_price, discount, line_total
--     5. Empty discount -> 0.00
--   DEDUPLICATE:
--     6. Exact duplicate rows -> keep 1 copy
--     7. Conflicting rows for same (receipt_no, line_no) -> keep newest updated_at
--   REJECT (into rej.rej_sales with reason):
--     - Missing/invalid receipt_no or line_no
--     - Missing/unparseable sold_at or updated_at
--     - Unknown branch_code (not in stg.stg_branches)
--     - Unknown product_code (not in stg.stg_products)
--     - Invalid txn_type (not SALE or REFUND)
--     - Invalid quantity (not positive integer > 0)
--     - Invalid/non-positive unit_price or line_total, or negative discount
--     - Arithmetic mismatch: round(quantity * unit_price - discount, 2) <> round(line_total, 2)
--     - Invalid payment_method (not CASH, GCASH, CARD)
--
-- Also defines reusable parsing helpers and int.process_sales_batch() for Session 2 CDC/backfill.
\set ON_ERROR_STOP on

-- ------------------------------------------------------------------ Helper functions
CREATE OR REPLACE FUNCTION int.parse_sold_at(val text)
RETURNS timestamp
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v text := NULLIF(trim(val), '');
BEGIN
    IF v IS NULL OR upper(v) = 'N/A' THEN
        RETURN NULL;
    END IF;

    IF v ~ '^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}$' THEN
        RETURN to_timestamp(replace(v, 'T', ' '), 'YYYY-MM-DD HH24:MI:SS')::timestamp;
    ELSIF v ~ '^\d{2}/\d{2}/\d{4} \d{2}:\d{2}:\d{2}$' THEN
        RETURN to_timestamp(v, 'MM/DD/YYYY HH24:MI:SS')::timestamp;
    ELSIF v ~ '^\d{2}-[A-Za-z]{3}-\d{4} \d{2}:\d{2}:\d{2}$' THEN
        RETURN to_timestamp(v, 'DD-Mon-YYYY HH24:MI:SS')::timestamp;
    END IF;

    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION int.parse_money(val text)
RETURNS numeric(12,2)
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v text;
BEGIN
    v := NULLIF(trim(val), '');
    IF v IS NULL THEN
        RETURN NULL;
    END IF;
    -- Strip currency prefixes (PHP, P, peso sign) and thousands commas
    v := trim(regexp_replace(v, '^(PHP|₱)\s*', '', 'i'));
    v := replace(v, ',', '');
    IF v ~ '^-?\d+(\.\d+)?$' THEN
        RETURN round(v::numeric, 2)::numeric(12,2);
    END IF;
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION int.parse_discount(val text)
RETURNS numeric(10,2)
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v text := NULLIF(trim(val), '');
BEGIN
    IF v IS NULL THEN
        RETURN 0.00;
    END IF;
    RETURN int.parse_money(v)::numeric(10,2);
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

-- ------------------------------------------------------------------ Intermediate tables
CREATE TABLE IF NOT EXISTS int.int_sales (
    receipt_no          text NOT NULL,
    line_no             integer NOT NULL,
    sold_at             timestamp NOT NULL,
    branch_code         text NOT NULL,
    product_code        text NOT NULL,
    customer_id         text,
    txn_type            text NOT NULL CHECK (txn_type IN ('SALE', 'REFUND')),
    quantity            integer NOT NULL CHECK (quantity > 0),
    unit_price          numeric(10,2) NOT NULL CHECK (unit_price > 0),
    discount_amount     numeric(10,2) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
    line_amount         numeric(12,2) NOT NULL CHECK (line_amount > 0),
    payment_method      text NOT NULL CHECK (payment_method IN ('CASH', 'GCASH', 'CARD')),
    source_updated_at   timestamp NOT NULL,
    order_channel       text,
    _batch_tag          text NOT NULL,
    _cleaned_at         timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (receipt_no, line_no)
);

-- Shared batch input buffer used by initial load, watermark CDC, change log, and backfill
CREATE TABLE IF NOT EXISTS int.sales_batch_input (
    receipt_no      text,
    line_no         text,
    sold_at         text,
    branch_code     text,
    product_code    text,
    customer_id     text,
    txn_type        text,
    quantity        text,
    unit_price      text,
    discount        text,
    line_total      text,
    payment_method  text,
    updated_at      text,
    order_channel   text
);

-- ------------------------------------------------------------------ Reusable batch processor
CREATE OR REPLACE PROCEDURE int.process_sales_batch(
    p_batch_tag     text,
    p_replace_int   boolean DEFAULT false
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_rows_read         integer := 0;
    v_exact_dups        integer := 0;
    v_conflict_dups     integer := 0;
    v_tombstoned        integer := 0;
    v_rejected          integer := 0;
    v_valid             integer := 0;
    v_fix_branch        integer := 0;
    v_fix_product       integer := 0;
    v_fix_customer      integer := 0;
    v_fix_txn           integer := 0;
    v_fix_sold_at       integer := 0;
    v_fix_currency      integer := 0;
    v_fix_discount      integer := 0;
BEGIN
    SELECT count(*) INTO v_rows_read FROM int.sales_batch_input;

    IF p_replace_int THEN
        TRUNCATE TABLE int.int_sales;
        DELETE FROM rej.rej_sales WHERE batch_tag LIKE 'src_sales%' OR batch_tag = p_batch_tag;
    ELSE
        DELETE FROM rej.rej_sales WHERE batch_tag = p_batch_tag;
    END IF;

    -- Step 1: Exact duplicate removal (all 14 raw columns identical)
    CREATE TEMP TABLE _tmp_dedup_exact ON COMMIT DROP AS
    WITH numbered AS (
        SELECT ctid AS src_ctid,
               *,
               row_number() OVER (
                   PARTITION BY receipt_no, line_no, sold_at, branch_code, product_code,
                                customer_id, txn_type, quantity, unit_price, discount,
                                line_total, payment_method, updated_at, order_channel
                   ORDER BY ctid
               ) AS rn
        FROM int.sales_batch_input
    )
    SELECT * FROM numbered;

    SELECT count(*) INTO v_exact_dups FROM _tmp_dedup_exact WHERE rn > 1;

    -- Step 2: Conflicting duplicate resolution (keep newest updated_at for same receipt_no + line_no)
    CREATE TEMP TABLE _tmp_dedup_key ON COMMIT DROP AS
    WITH after_exact AS (
        SELECT * FROM _tmp_dedup_exact WHERE rn = 1
    ),
    keyed AS (
        SELECT *,
               row_number() OVER (
                   PARTITION BY coalesce(trim(receipt_no), ''), coalesce(trim(line_no), '')
                   ORDER BY int.parse_sold_at(updated_at) DESC NULLS LAST, src_ctid DESC
               ) AS key_rn
        FROM after_exact
    )
    SELECT * FROM keyed;

    SELECT count(*) INTO v_conflict_dups FROM _tmp_dedup_key WHERE key_rn > 1;

    -- Step 3: Filter out rows deleted by change log (tombstones) unless source_updated_at is newer
    CREATE TEMP TABLE _tmp_candidates ON COMMIT DROP AS
    SELECT d.*
    FROM _tmp_dedup_key d
    WHERE d.key_rn = 1
      AND NOT EXISTS (
          SELECT 1 FROM audit.deleted_sales_keys del
          WHERE del.receipt_no = trim(d.receipt_no)
            AND trim(d.line_no) ~ '^[1-9][0-9]*$'
            AND del.line_no = trim(d.line_no)::integer
            AND del.deleted_at >= coalesce(int.parse_sold_at(d.updated_at), TIMESTAMP '1900-01-01')
      );

    SELECT count(*) INTO v_tombstoned
    FROM _tmp_dedup_key d
    WHERE d.key_rn = 1
      AND EXISTS (
          SELECT 1 FROM audit.deleted_sales_keys del
          WHERE del.receipt_no = trim(d.receipt_no)
            AND trim(d.line_no) ~ '^[1-9][0-9]*$'
            AND del.line_no = trim(d.line_no)::integer
            AND del.deleted_at >= coalesce(int.parse_sold_at(d.updated_at), TIMESTAMP '1900-01-01')
      );

    -- Step 4: Parse & classify every candidate row
    CREATE TEMP TABLE _tmp_parsed ON COMMIT DROP AS
    SELECT
        c.*,
        NULLIF(trim(c.receipt_no), '') AS c_receipt_no,
        CASE WHEN trim(c.line_no) ~ '^[1-9][0-9]*$' THEN trim(c.line_no)::integer END AS c_line_no,
        int.parse_sold_at(c.sold_at) AS c_sold_at,
        upper(trim(c.branch_code)) AS c_branch_code,
        upper(trim(c.product_code)) AS c_product_code,
        NULLIF(upper(trim(c.customer_id)), '') AS c_customer_id,
        upper(trim(c.txn_type)) AS c_txn_type,
        CASE WHEN trim(c.quantity) ~ '^[1-9][0-9]*$' THEN trim(c.quantity)::integer END AS c_quantity,
        int.parse_money(c.unit_price)::numeric(10,2) AS c_unit_price,
        int.parse_discount(c.discount) AS c_discount,
        int.parse_money(c.line_total) AS c_line_amount,
        upper(trim(c.payment_method)) AS c_payment_method,
        int.parse_sold_at(c.updated_at) AS c_updated_at,
        NULLIF(upper(trim(c.order_channel)), '') AS c_order_channel
    FROM _tmp_candidates c;

    CREATE TEMP TABLE _tmp_validated ON COMMIT DROP AS
    SELECT
        p.*,
        NULLIF(concat_ws('; ',
            CASE WHEN p.c_receipt_no IS NULL OR p.c_line_no IS NULL THEN 'INVALID_KEY' END,
            CASE WHEN p.c_sold_at IS NULL THEN 'INVALID_SOLD_AT' END,
            CASE WHEN p.c_updated_at IS NULL THEN 'INVALID_UPDATED_AT' END,
            CASE WHEN p.c_branch_code IS NULL OR NOT EXISTS (
                     SELECT 1 FROM stg.stg_branches b WHERE upper(trim(b.branch_code)) = p.c_branch_code
                 ) THEN 'UNKNOWN_BRANCH' END,
            CASE WHEN p.c_product_code IS NULL OR NOT EXISTS (
                     SELECT 1 FROM stg.stg_products pr WHERE upper(trim(pr.product_code)) = p.c_product_code
                 ) THEN 'UNKNOWN_PRODUCT' END,
            CASE WHEN p.c_txn_type IS NULL OR p.c_txn_type NOT IN ('SALE', 'REFUND') THEN 'INVALID_TXN_TYPE' END,
            CASE WHEN p.c_quantity IS NULL THEN 'INVALID_QUANTITY' END,
            CASE WHEN p.c_unit_price IS NULL OR p.c_unit_price <= 0
                   OR p.c_discount IS NULL OR p.c_discount < 0
                   OR p.c_line_amount IS NULL OR p.c_line_amount <= 0 THEN 'INVALID_AMOUNT' END,
            CASE WHEN p.c_quantity IS NOT NULL AND p.c_unit_price IS NOT NULL
                  AND p.c_discount IS NOT NULL AND p.c_line_amount IS NOT NULL
                  AND round(p.c_quantity * p.c_unit_price - p.c_discount, 2) <> round(p.c_line_amount, 2)
                 THEN 'LINE_TOTAL_MISMATCH' END,
            CASE WHEN p.c_payment_method IS NULL OR p.c_payment_method NOT IN ('CASH', 'GCASH', 'CARD')
                 THEN 'INVALID_PAYMENT_METHOD' END
        ), '') AS reject_reason
    FROM _tmp_parsed p;

    -- Step 5: Remove stale reject for any receipt line that is now valid or re-rejected, then insert rejects
    DELETE FROM rej.rej_sales r
    USING _tmp_validated v
    WHERE r.receipt_no = v.c_receipt_no
      AND r.line_no = v.c_line_no::text;

    INSERT INTO rej.rej_sales (
        batch_tag, reject_reason, receipt_no, line_no, sold_at, branch_code, product_code,
        customer_id, txn_type, quantity, unit_price, discount, line_total, payment_method,
        updated_at, order_channel
    )
    SELECT p_batch_tag, reject_reason, receipt_no, line_no, sold_at, branch_code, product_code,
           customer_id, txn_type, quantity, unit_price, discount, line_total, payment_method,
           updated_at, order_channel
    FROM _tmp_validated
    WHERE reject_reason IS NOT NULL;

    GET DIAGNOSTICS v_rejected = ROW_COUNT;

    -- Step 6: Upsert valid rows into int.int_sales
    INSERT INTO int.int_sales (
        receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
        txn_type, quantity, unit_price, discount_amount, line_amount, payment_method,
        source_updated_at, order_channel, _batch_tag, _cleaned_at
    )
    SELECT
        c_receipt_no, c_line_no, c_sold_at, c_branch_code, c_product_code, c_customer_id,
        c_txn_type, c_quantity, c_unit_price, c_discount, c_line_amount, c_payment_method,
        c_updated_at, c_order_channel, p_batch_tag, now()
    FROM _tmp_validated
    WHERE reject_reason IS NULL
    ON CONFLICT (receipt_no, line_no) DO UPDATE SET
        sold_at           = EXCLUDED.sold_at,
        branch_code       = EXCLUDED.branch_code,
        product_code      = EXCLUDED.product_code,
        customer_id       = EXCLUDED.customer_id,
        txn_type          = EXCLUDED.txn_type,
        quantity          = EXCLUDED.quantity,
        unit_price        = EXCLUDED.unit_price,
        discount_amount   = EXCLUDED.discount_amount,
        line_amount       = EXCLUDED.line_amount,
        payment_method    = EXCLUDED.payment_method,
        source_updated_at = EXCLUDED.source_updated_at,
        order_channel     = COALESCE(EXCLUDED.order_channel, int.int_sales.order_channel),
        _batch_tag        = EXCLUDED._batch_tag,
        _cleaned_at       = now()
    WHERE EXCLUDED.source_updated_at > int.int_sales.source_updated_at;

    GET DIAGNOSTICS v_valid = ROW_COUNT;

    -- Step 7: Count how many rows each FIX rule touched among valid rows
    SELECT
        count(*) FILTER (WHERE branch_code IS DISTINCT FROM c_branch_code),
        count(*) FILTER (WHERE product_code IS DISTINCT FROM c_product_code),
        count(*) FILTER (WHERE NULLIF(customer_id, '') IS DISTINCT FROM c_customer_id),
        count(*) FILTER (WHERE txn_type IS DISTINCT FROM c_txn_type),
        count(*) FILTER (WHERE sold_at !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'),
        count(*) FILTER (WHERE unit_price ~* '(PHP|₱|,)' OR line_total ~* '(PHP|₱|,)' OR coalesce(discount,'') ~* '(PHP|₱|,)'),
        count(*) FILTER (WHERE NULLIF(trim(discount), '') IS NULL)
    INTO v_fix_branch, v_fix_product, v_fix_customer, v_fix_txn, v_fix_sold_at, v_fix_currency, v_fix_discount
    FROM _tmp_validated
    WHERE reject_reason IS NULL;

    DELETE FROM audit.cleaning_rule_stats WHERE batch_tag = p_batch_tag AND entity = 'sales';

    INSERT INTO audit.cleaning_rule_stats (batch_tag, entity, rule_name, action_type, rows_touched, description) VALUES
        (p_batch_tag, 'sales', 'exact_duplicate_removed', 'DEDUPLICATE', v_exact_dups, 'Identical duplicate rows removed (kept 1 copy)'),
        (p_batch_tag, 'sales', 'conflicting_duplicate_superseded', 'DEDUPLICATE', v_conflict_dups, 'Conflicting duplicate (receipt_no, line_no) superseded by newest updated_at'),
        (p_batch_tag, 'sales', 'trim_upper_branch_code', 'FIX', v_fix_branch, 'Trimmed whitespace and uppercased branch_code'),
        (p_batch_tag, 'sales', 'trim_upper_product_code', 'FIX', v_fix_product, 'Trimmed whitespace and uppercased product_code'),
        (p_batch_tag, 'sales', 'trim_upper_customer_id', 'FIX', v_fix_customer, 'Trimmed/uppercased customer_id; empty converted to NULL'),
        (p_batch_tag, 'sales', 'trim_upper_txn_type', 'FIX', v_fix_txn, 'Standardized txn_type to uppercase SALE/REFUND'),
        (p_batch_tag, 'sales', 'standardize_sold_at', 'FIX', v_fix_sold_at, 'Parsed MM/DD/YYYY and DD-Mon-YYYY timestamps to standard timestamp'),
        (p_batch_tag, 'sales', 'strip_currency_and_commas', 'FIX', v_fix_currency, 'Removed PHP/currency prefix and thousands commas from amounts'),
        (p_batch_tag, 'sales', 'empty_discount_to_zero', 'FIX', v_fix_discount, 'Converted blank discount to 0.00'),
        (p_batch_tag, 'sales', 'rejected_invalid_sales', 'REJECT', v_rejected, 'Rows failing validity/referential/arithmetic rules sent to rej.rej_sales');

    INSERT INTO audit.load_log (step_name, batch_tag, rows_read, rows_inserted, rows_rejected, duplicates_removed, notes)
    VALUES ('process_sales_batch', p_batch_tag, v_rows_read, v_valid, v_rejected, v_exact_dups + v_conflict_dups,
            format('tombstoned_skipped=%s', v_tombstoned));
END;
$$;

-- ------------------------------------------------------------------ Execute Session 1 cleaning
TRUNCATE TABLE int.sales_batch_input;

DO $$
DECLARE
    v_has_oc boolean;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'stg' AND table_name = 'stg_sales' AND column_name = 'order_channel'
    ) INTO v_has_oc;

    IF v_has_oc THEN
        EXECUTE '
            INSERT INTO int.sales_batch_input (
                receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
                txn_type, quantity, unit_price, discount, line_total, payment_method,
                updated_at, order_channel
            )
            SELECT receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
                   txn_type, quantity, unit_price, discount, line_total, payment_method,
                   updated_at, order_channel
            FROM stg.stg_sales';
    ELSE
        INSERT INTO int.sales_batch_input (
            receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
            txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
        )
        SELECT receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
               txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
        FROM stg.stg_sales;
    END IF;
END $$;

CALL int.process_sales_batch('src_sales_full', false);

-- Evidence 1.2: Cleaning rules summary & reject breakdown
SELECT entity, rule_name, action_type, rows_touched, description
FROM audit.cleaning_rule_stats
WHERE batch_tag = 'src_sales_full'
ORDER BY action_type, rule_name;

SELECT reject_reason, count(*) AS rejected_rows
FROM rej.rej_sales
GROUP BY reject_reason
ORDER BY rejected_rows DESC, reject_reason;
