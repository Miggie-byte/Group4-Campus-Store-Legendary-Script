-- SESSION 2, task 7: One governed metric                       Lead: Query Analyst
-- Defines the single source of truth for "net sales" in mart.v_net_sales.
-- Business rule (docs/01_business_questions.md):
--   Net sales = sum(line_amount) for SALE lines minus sum(line_amount) for REFUND lines.
--   Voided/deleted lines are already excluded from mart.fct_sales.
--   Rejected rows are in rej.rej_sales and excluded from mart.fct_sales.
--
-- security_invoker = true ensures PostgreSQL Row-Level Security on mart.fct_sales
-- is enforced for whoever queries this view (e.g., branch managers).
\set ON_ERROR_STOP on

CREATE OR REPLACE VIEW mart.v_net_sales
WITH (security_invoker = true) AS
SELECT
    f.sales_key,
    f.receipt_no,
    f.line_no,
    f.date_key,
    f.term_key,
    f.branch_key,
    f.product_key,
    f.customer_key,
    f.txn_type,
    f.payment_method,
    f.order_channel,
    f.quantity,
    f.unit_price,
    f.discount_amount,
    f.line_amount,
    CASE WHEN f.txn_type = 'SALE' THEN f.line_amount ELSE -f.line_amount END AS net_sales_amount,
    CASE WHEN f.txn_type = 'SALE' THEN f.quantity    ELSE -f.quantity    END AS net_units,
    f.sold_at,
    f.source_updated_at
FROM mart.fct_sales f;

CREATE OR REPLACE VIEW mart.v_net_sales_kpi
WITH (security_invoker = true) AS
SELECT
    count(*)                                                                 AS total_fact_lines,
    count(DISTINCT receipt_no)                                               AS total_receipts,
    coalesce(sum(line_amount) FILTER (WHERE txn_type = 'SALE'), 0.00)        AS gross_sales,
    coalesce(sum(line_amount) FILTER (WHERE txn_type = 'REFUND'), 0.00)      AS refund_amount,
    coalesce(sum(discount_amount), 0.00)                                     AS total_discounts,
    coalesce(sum(net_sales_amount), 0.00)                                    AS net_sales
FROM mart.v_net_sales;

-- Evidence 2.10: Governed metric summary
SELECT * FROM mart.v_net_sales_kpi;
