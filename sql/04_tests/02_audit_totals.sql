-- SESSION 1, task 4: Audit totals                              Lead: Data Steward
-- Proves nothing was lost or fabricated between the source and the warehouse:
--   1) Row reconciliation:
--      source rows = loaded rows + rejected rows + duplicates removed (+ tombstoned deletes)
--   2) Peso reconciliation:
--      source gross line_total vs warehouse gross/net line_amount, explaining every peso of difference
--      (duplicates removed, conflicting rows superseded, rejected rows, change-log adjustments, backfill).
--
-- Safe to run after Session 1 and after every step in Session 2.
\set ON_ERROR_STOP on

WITH
-- Source: src.sales (table extract)
src_sales_exact_dups AS (
    SELECT ctid AS src_ctid, *,
           row_number() OVER (
               PARTITION BY receipt_no, line_no, sold_at, branch_code, product_code,
                            customer_id, txn_type, quantity, unit_price, discount,
                            line_total, payment_method, updated_at
               ORDER BY ctid
           ) AS rn
    FROM src.sales
),
src_sales_keyed AS (
    SELECT *,
           row_number() OVER (
               PARTITION BY coalesce(trim(receipt_no), ''), coalesce(trim(line_no), '')
               ORDER BY int.parse_sold_at(updated_at) DESC NULLS LAST, src_ctid DESC
           ) AS key_rn
    FROM src_sales_exact_dups
    WHERE rn = 1
),
src_sales_summary AS (
    SELECT
        (SELECT count(*) FROM src.sales)                                             AS src_total_rows,
        (SELECT count(*) FROM src_sales_exact_dups WHERE rn > 1)                     AS exact_dups_removed,
        (SELECT count(*) FROM src_sales_keyed WHERE key_rn > 1)                      AS conflict_dups_superseded,
        (SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src.sales)        AS src_raw_pesos,
        (SELECT coalesce(sum(int.parse_money(line_total)), 0)
         FROM src_sales_exact_dups WHERE rn > 1)                                     AS pesos_exact_dups,
        (SELECT coalesce(sum(int.parse_money(line_total)), 0)
         FROM src_sales_keyed WHERE key_rn > 1)                                      AS pesos_conflict_superseded
),
-- Change log events applied (if table exists in audit.applied_change_log_events)
chg_summary AS (
    SELECT
        count(*) FILTER (WHERE op = 'I') AS cl_inserts,
        count(*) FILTER (WHERE op = 'U') AS cl_updates,
        count(*) FILTER (WHERE op = 'D') AS cl_deletes
    FROM audit.applied_change_log_events
),
-- Rejected rows in rej.rej_sales
rej_summary AS (
    SELECT
        count(*) AS rej_rows,
        coalesce(sum(int.parse_money(line_total)), 0) AS rej_pesos
    FROM rej.rej_sales
),
-- Tombstoned rows (deleted by change log; may still exist in src.sales)
del_summary AS (
    SELECT count(*) AS tombstoned_rows
    FROM audit.deleted_sales_keys
),
-- Warehouse fact table
mart_summary AS (
    SELECT
        count(*) AS fct_rows,
        coalesce(sum(line_amount), 0) AS fct_gross_line_amount,
        coalesce(sum(CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END), 0) AS fct_net_sales,
        coalesce(sum(CASE WHEN txn_type = 'REFUND' THEN line_amount ELSE 0 END), 0) AS fct_refund_amount
    FROM mart.fct_sales
),
-- Expected net rows & pesos from cleaned int.int_sales + applied change log - tombstones
-- Note: Compare mart.fct_sales directly against int.int_sales (post-cleaning/CDC/backfill)
-- and trace src.sales -> int.int_sales -> mart.fct_sales.
int_summary AS (
    SELECT
        count(*) AS int_rows,
        coalesce(sum(line_amount), 0) AS int_gross_line_amount,
        coalesce(sum(CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END), 0) AS int_net_sales
    FROM int.int_sales
)
SELECT
    s.src_total_rows                                                 AS "1_src_sales_rows",
    s.exact_dups_removed                                             AS "2_exact_dups_removed",
    s.conflict_dups_superseded                                       AS "3_conflict_dups_superseded",
    r.rej_rows                                                       AS "4_rejected_rows",
    c.cl_inserts                                                     AS "5_changelog_inserts",
    c.cl_deletes                                                     AS "6_changelog_deletes",
    (SELECT count(*) FROM int.int_sales WHERE _batch_tag = 'backfill_20260317') AS "7_backfill_new_rows",
    m.fct_rows                                                       AS "8_mart_fct_sales_rows",
    i.int_rows - m.fct_rows                                          AS "9_int_vs_mart_row_diff",
    s.src_raw_pesos                                                  AS "10_src_raw_gross_pesos",
    s.pesos_exact_dups                                               AS "11_pesos_exact_dups",
    s.pesos_conflict_superseded                                      AS "12_pesos_conflict_superseded",
    r.rej_pesos                                                      AS "13_pesos_rejected",
    m.fct_gross_line_amount                                          AS "14_mart_gross_line_amount",
    m.fct_refund_amount                                              AS "15_mart_refund_amount",
    m.fct_net_sales                                                  AS "16_mart_net_sales_pesos",
    round(i.int_gross_line_amount - m.fct_gross_line_amount, 2)      AS "17_int_vs_mart_peso_diff"
FROM src_sales_summary s, chg_summary c, rej_summary r, del_summary d, mart_summary m, int_summary i;

-- Detailed per-bucket row & peso breakdown
WITH
src_sales_exact_dups AS (
    SELECT ctid AS src_ctid, *, row_number() OVER (
        PARTITION BY receipt_no, line_no, sold_at, branch_code, product_code,
                     customer_id, txn_type, quantity, unit_price, discount,
                     line_total, payment_method, updated_at
        ORDER BY ctid
    ) AS rn FROM src.sales
),
src_sales_keyed AS (
    SELECT *, row_number() OVER (
        PARTITION BY coalesce(trim(receipt_no), ''), coalesce(trim(line_no), '')
        ORDER BY int.parse_sold_at(updated_at) DESC NULLS LAST, src_ctid DESC
    ) AS key_rn FROM src_sales_exact_dups WHERE rn = 1
),
-- Identify exact origin of active int_sales rows vs src.sales
src_sales_active_keys AS (
    SELECT trim(receipt_no) AS rec_no,
           trim(line_no)::integer AS ln_no,
           int.parse_money(line_total) AS src_line_amount
    FROM src_sales_keyed
    WHERE key_rn = 1
      AND trim(line_no) ~ '^[1-9][0-9]*$'
),
active_breakdown AS (
    SELECT
        count(*) FILTER (WHERE i._batch_tag LIKE 'cdc_changelog%' AND s.rec_no IS NULL) AS new_from_changelog,
        coalesce(sum(i.line_amount) FILTER (WHERE i._batch_tag LIKE 'cdc_changelog%' AND s.rec_no IS NULL), 0) AS pesos_new_from_changelog,
        coalesce(sum(i.line_amount - s.src_line_amount) FILTER (WHERE i._batch_tag LIKE 'cdc_changelog%' AND s.rec_no IS NOT NULL), 0) AS pesos_changelog_update_delta,
        count(*) FILTER (WHERE i._batch_tag = 'backfill_20260317') AS active_from_backfill,
        coalesce(sum(i.line_amount) FILTER (WHERE i._batch_tag = 'backfill_20260317'), 0) AS pesos_from_backfill
    FROM int.int_sales i
    LEFT JOIN src_sales_active_keys s
      ON s.rec_no = i.receipt_no AND s.ln_no = i.line_no
),
src_tombstones AS (
    SELECT count(*) AS cnt, coalesce(sum(int.parse_money(s.line_total)), 0) AS pesos
    FROM src_sales_keyed s
    JOIN audit.deleted_sales_keys d
      ON d.receipt_no = trim(s.receipt_no)
     AND trim(s.line_no) ~ '^[1-9][0-9]*$'
     AND d.line_no = trim(s.line_no)::integer
    WHERE s.key_rn = 1
)
SELECT bucket, row_count, gross_pesos
FROM (
    SELECT 1 AS ord, 'src.sales (raw extract)' AS bucket,
           (SELECT count(*) FROM src.sales) AS row_count,
           (SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src.sales) AS gross_pesos
    UNION ALL
    SELECT 2, '  (-) exact duplicates removed',
           -(SELECT count(*) FROM src_sales_exact_dups WHERE rn > 1),
           -(SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src_sales_exact_dups WHERE rn > 1)
    UNION ALL
    SELECT 3, '  (-) conflicting duplicates superseded',
           -(SELECT count(*) FROM src_sales_keyed WHERE key_rn > 1),
           -(SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src_sales_keyed WHERE key_rn > 1)
    UNION ALL
    SELECT 4, '  (-) rejected bad rows (rej.rej_sales)',
           -(SELECT count(*) FROM rej.rej_sales),
           -(SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM rej.rej_sales)
    UNION ALL
    SELECT 5, '  (-) deleted via change log (tombstoned from src.sales)',
           -(SELECT cnt FROM src_tombstones),
           -(SELECT pesos FROM src_tombstones)
    UNION ALL
    SELECT 6, '  (+) net new rows inserted via change log',
           (SELECT new_from_changelog FROM active_breakdown),
           (SELECT pesos_new_from_changelog FROM active_breakdown)
    UNION ALL
    SELECT 7, '  (+) change-log update delta on src.sales rows',
           0,
           (SELECT pesos_changelog_update_delta FROM active_breakdown)
    UNION ALL
    SELECT 8, '  (+) new rows from 2026-03-17 backfill',
           (SELECT active_from_backfill FROM active_breakdown),
           (SELECT pesos_from_backfill FROM active_breakdown)
    UNION ALL
    SELECT 9, '= Expected mart.fct_sales total',
           (SELECT count(*) FROM src.sales)
           - (SELECT count(*) FROM src_sales_exact_dups WHERE rn > 1)
           - (SELECT count(*) FROM src_sales_keyed WHERE key_rn > 1)
           - (SELECT count(*) FROM rej.rej_sales)
           - (SELECT cnt FROM src_tombstones)
           + (SELECT new_from_changelog FROM active_breakdown)
           + (SELECT active_from_backfill FROM active_breakdown),
           (SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src.sales)
           - (SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src_sales_exact_dups WHERE rn > 1)
           - (SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src_sales_keyed WHERE key_rn > 1)
           - (SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM rej.rej_sales)
           - (SELECT pesos FROM src_tombstones)
           + (SELECT pesos_new_from_changelog FROM active_breakdown)
           + (SELECT pesos_changelog_update_delta FROM active_breakdown)
           + (SELECT pesos_from_backfill FROM active_breakdown)
    UNION ALL
    SELECT 10, 'Actual mart.fct_sales total',
           (SELECT count(*) FROM mart.fct_sales),
           (SELECT coalesce(sum(line_amount), 0) FROM mart.fct_sales)
    UNION ALL
    SELECT 11, 'Unexplained difference (Expected - Actual)',
           ((SELECT count(*) FROM src.sales)
            - (SELECT count(*) FROM src_sales_exact_dups WHERE rn > 1)
            - (SELECT count(*) FROM src_sales_keyed WHERE key_rn > 1)
            - (SELECT count(*) FROM rej.rej_sales)
            - (SELECT cnt FROM src_tombstones)
            + (SELECT new_from_changelog FROM active_breakdown)
            + (SELECT active_from_backfill FROM active_breakdown))
           - (SELECT count(*) FROM mart.fct_sales),
           ((SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src.sales)
            - (SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src_sales_exact_dups WHERE rn > 1)
            - (SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM src_sales_keyed WHERE key_rn > 1)
            - (SELECT coalesce(sum(int.parse_money(line_total)), 0) FROM rej.rej_sales)
            - (SELECT pesos FROM src_tombstones)
            + (SELECT pesos_new_from_changelog FROM active_breakdown)
            + (SELECT pesos_changelog_update_delta FROM active_breakdown)
            + (SELECT pesos_from_backfill FROM active_breakdown))
           - (SELECT coalesce(sum(line_amount), 0) FROM mart.fct_sales)
) report
ORDER BY ord;
