-- SESSION 2, task 1b: CDC with a change log                    Lead: ETL Engineer
-- Prerequisite: run source/03_change_log_may08_to_14.sql.
-- Stages src.sales_change_log, deduplicates at-least-once LSNs, processes events > last_lsn
-- in LSN ascending order (I, U, D), records deleted keys as tombstones so reruns do not
-- resurrect them, and saves last_lsn. Safe to run a second time (0 events applied).
\set ON_ERROR_STOP on

-- Stage change log unchanged
DROP TABLE IF EXISTS stg.stg_sales_change_log;
CREATE TABLE stg.stg_sales_change_log AS
SELECT lsn, xid, op, committed_at, receipt_no, line_no, sold_at, branch_code,
       product_code, customer_id, txn_type, quantity, unit_price, discount,
       line_total, payment_method, now() AS _staged_at
FROM src.sales_change_log;

CREATE TEMP TABLE _cl_run_summary (
    last_lsn_before     bigint,
    last_lsn_after      bigint,
    events_read         integer,
    duplicate_lsns_skipped integer,
    inserts_applied     integer,
    updates_applied     integer,
    deletes_applied     integer,
    rows_rejected       integer
);

DO $$
DECLARE
    v_last_lsn      bigint := 0;
    v_new_lsn       bigint := 0;
    v_events_read   integer := 0;
    v_dedup_events  integer := 0;
    v_dup_lsns      integer := 0;
    v_ins           integer := 0;
    v_upd           integer := 0;
    v_del           integer := 0;
    v_rej           integer := 0;
    r               record;
    v_sold_at       timestamp;
    v_branch        text;
    v_product       text;
    v_customer      text;
    v_txn           text;
    v_qty           integer;
    v_up            numeric(10,2);
    v_disc          numeric(10,2);
    v_amt           numeric(12,2);
    v_pm            text;
    v_comm_at       timestamp;
    v_reason        text;
BEGIN
    SELECT COALESCE(last_lsn, 0) INTO v_last_lsn
    FROM audit.load_watermarks WHERE source_name = 'src.sales';

    SELECT count(*) INTO v_events_read FROM stg.stg_sales_change_log;

    CREATE TEMP TABLE _cl_pending ON COMMIT DROP AS
    WITH parsed AS (
        SELECT DISTINCT ON (lsn::bigint)
            lsn::bigint AS lsn_num,
            xid::bigint AS xid_num,
            upper(trim(op)) AS op_code,
            int.parse_sold_at(committed_at) AS comm_ts,
            trim(receipt_no) AS rec_no,
            trim(line_no)::integer AS ln_no,
            sold_at, branch_code, product_code, customer_id, txn_type,
            quantity, unit_price, discount, line_total, payment_method
        FROM stg.stg_sales_change_log
        ORDER BY lsn::bigint, ctid
    )
    SELECT p.*
    FROM parsed p
    WHERE p.lsn_num > v_last_lsn
      AND NOT EXISTS (
          SELECT 1 FROM audit.applied_change_log_events a WHERE a.lsn = p.lsn_num
      )
    ORDER BY p.lsn_num ASC;

    SELECT count(*) INTO v_dedup_events FROM _cl_pending;

    -- Count duplicate LSNs present in the raw log (only when processing new events)
    IF v_dedup_events > 0 THEN
        SELECT count(*) - count(DISTINCT lsn::bigint) INTO v_dup_lsns
        FROM stg.stg_sales_change_log
        WHERE lsn::bigint > v_last_lsn;
    END IF;

    v_new_lsn := v_last_lsn;

    FOR r IN SELECT * FROM _cl_pending ORDER BY lsn_num ASC LOOP
        IF r.op_code IN ('I', 'U') THEN
            v_sold_at  := int.parse_sold_at(r.sold_at);
            v_branch   := upper(trim(r.branch_code));
            v_product  := upper(trim(r.product_code));
            v_customer := NULLIF(upper(trim(r.customer_id)), '');
            v_txn      := upper(trim(r.txn_type));
            v_qty      := CASE WHEN trim(r.quantity) ~ '^[1-9][0-9]*$' THEN trim(r.quantity)::integer END;
            v_up       := int.parse_money(r.unit_price)::numeric(10,2);
            v_disc     := int.parse_discount(r.discount);
            v_amt      := int.parse_money(r.line_total);
            v_pm       := upper(trim(r.payment_method));
            v_comm_at  := r.comm_ts;

            v_reason := NULLIF(concat_ws('; ',
                CASE WHEN v_sold_at IS NULL THEN 'INVALID_SOLD_AT' END,
                CASE WHEN v_comm_at IS NULL THEN 'INVALID_COMMITTED_AT' END,
                CASE WHEN NOT EXISTS (SELECT 1 FROM mart.dim_branch b WHERE b.branch_code = v_branch) THEN 'UNKNOWN_BRANCH' END,
                CASE WHEN NOT EXISTS (SELECT 1 FROM mart.dim_product p WHERE p.product_code = v_product) THEN 'UNKNOWN_PRODUCT' END,
                CASE WHEN v_txn NOT IN ('SALE', 'REFUND') THEN 'INVALID_TXN_TYPE' END,
                CASE WHEN v_qty IS NULL THEN 'INVALID_QUANTITY' END,
                CASE WHEN v_up IS NULL OR v_up <= 0 OR v_disc IS NULL OR v_disc < 0 OR v_amt IS NULL OR v_amt <= 0 THEN 'INVALID_AMOUNT' END,
                CASE WHEN v_qty IS NOT NULL AND v_up IS NOT NULL AND v_disc IS NOT NULL AND v_amt IS NOT NULL
                      AND round(v_qty * v_up - v_disc, 2) <> round(v_amt, 2) THEN 'LINE_TOTAL_MISMATCH' END,
                CASE WHEN v_pm NOT IN ('CASH', 'GCASH', 'CARD') THEN 'INVALID_PAYMENT_METHOD' END
            ), '');

            IF v_reason IS NOT NULL THEN
                INSERT INTO rej.rej_sales (
                    batch_tag, reject_reason, receipt_no, line_no, sold_at, branch_code, product_code,
                    customer_id, txn_type, quantity, unit_price, discount, line_total, payment_method, updated_at
                ) VALUES (
                    'cdc_changelog', v_reason, r.rec_no, r.ln_no::text, r.sold_at, r.branch_code, r.product_code,
                    r.customer_id, r.txn_type, r.quantity, r.unit_price, r.discount, r.line_total, r.payment_method,
                    to_char(r.comm_ts, 'YYYY-MM-DD HH24:MI:SS')
                );
                v_rej := v_rej + 1;
            ELSE
                -- Clear any prior tombstone if re-inserted/updated at a higher LSN
                DELETE FROM audit.deleted_sales_keys
                WHERE receipt_no = r.rec_no AND line_no = r.ln_no;

                INSERT INTO int.int_sales (
                    receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
                    txn_type, quantity, unit_price, discount_amount, line_amount, payment_method,
                    source_updated_at, _batch_tag, _cleaned_at
                ) VALUES (
                    r.rec_no, r.ln_no, v_sold_at, v_branch, v_product, v_customer,
                    v_txn, v_qty, v_up, v_disc, v_amt, v_pm,
                    v_comm_at, 'cdc_changelog', now()
                )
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
                    _batch_tag        = 'cdc_changelog',
                    _cleaned_at       = now();

                IF r.op_code = 'I' THEN v_ins := v_ins + 1; ELSE v_upd := v_upd + 1; END IF;
            END IF;

        ELSIF r.op_code = 'D' THEN
            DELETE FROM mart.fct_sales WHERE receipt_no = r.rec_no AND line_no = r.ln_no;
            DELETE FROM int.int_sales  WHERE receipt_no = r.rec_no AND line_no = r.ln_no;
            INSERT INTO audit.deleted_sales_keys (receipt_no, line_no, deleted_lsn, deleted_at)
            VALUES (r.rec_no, r.ln_no, r.lsn_num, r.comm_ts)
            ON CONFLICT (receipt_no, line_no) DO UPDATE SET
                deleted_lsn = EXCLUDED.deleted_lsn,
                deleted_at  = EXCLUDED.deleted_at;
            v_del := v_del + 1;
        END IF;

        INSERT INTO audit.applied_change_log_events (lsn, xid, op, receipt_no, line_no, committed_at)
        VALUES (r.lsn_num, r.xid_num, r.op_code, r.rec_no, r.ln_no, r.comm_ts);

        IF r.lsn_num > v_new_lsn THEN
            v_new_lsn := r.lsn_num;
        END IF;
    END LOOP;

    IF v_dedup_events > 0 THEN
        PERFORM mart.load_fct_sales_from_int();
        UPDATE audit.load_watermarks
        SET last_lsn   = v_new_lsn,
            updated_at = now()
        WHERE source_name = 'src.sales';

        INSERT INTO audit.load_log (step_name, batch_tag, rows_read, rows_inserted, rows_updated, rows_deleted, rows_rejected, duplicates_removed, notes)
        VALUES ('02_change_log_load', 'cdc_changelog', v_events_read, v_ins, v_upd, v_del, v_rej, v_dup_lsns,
                format('last_lsn %s -> %s', v_last_lsn, v_new_lsn));
    END IF;

    INSERT INTO _cl_run_summary VALUES (v_last_lsn, v_new_lsn, v_events_read, v_dup_lsns, v_ins, v_upd, v_del, v_rej);
END $$;

-- Evidence 2.2: Change log summary & deleted rows verified gone
SELECT * FROM _cl_run_summary;

SELECT op, count(*) AS events_applied
FROM audit.applied_change_log_events
GROUP BY op
ORDER BY op;

-- Verify deleted rows are gone from mart.fct_sales and recorded in tombstones
SELECT d.receipt_no, d.line_no, d.deleted_lsn, d.deleted_at,
       EXISTS (SELECT 1 FROM mart.fct_sales f WHERE f.receipt_no = d.receipt_no AND f.line_no = d.line_no) AS still_in_fct_sales
FROM audit.deleted_sales_keys d
ORDER BY d.deleted_lsn;
