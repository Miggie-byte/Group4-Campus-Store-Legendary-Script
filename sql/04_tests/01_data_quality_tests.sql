-- SESSION 1, task 6: Data-quality tests                        Lead: Data Steward
-- Tests all 5 categories: completeness, validity, uniqueness, consistency, freshness.
-- Zero failing rows = PASS. Results saved to audit.test_results.
--
-- Evidence: test results table, reject table grouped by reason, and 3 sample reject rows.
\set ON_ERROR_STOP on

BEGIN;

-- Clear prior run's test results for a clean snapshot of the current warehouse state
TRUNCATE TABLE audit.test_results RESTART IDENTITY;

-- 1. COMPLETENESS: required columns in mart.fct_sales are non-null and non-blank
INSERT INTO audit.test_results (test_category, test_name, rows_failed, status, details)
SELECT
    'completeness',
    'fct_sales_required_fields_not_null',
    count(*),
    CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'Checks receipt_no, line_no, date_key, branch_key, product_key, customer_key, txn_type, sold_at, line_amount are non-null'
FROM mart.fct_sales
WHERE receipt_no IS NULL OR trim(receipt_no) = ''
   OR line_no IS NULL
   OR date_key IS NULL OR term_key IS NULL OR branch_key IS NULL
   OR product_key IS NULL OR customer_key IS NULL
   OR txn_type IS NULL OR sold_at IS NULL OR line_amount IS NULL;

-- 2. COMPLETENESS: special -1 unknown rows exist in dim_term and dim_customer
INSERT INTO audit.test_results (test_category, test_name, rows_failed, status, details)
SELECT
    'completeness',
    'special_unknown_dimension_rows_exist',
    (CASE WHEN EXISTS (SELECT 1 FROM shared.dim_term WHERE term_key = -1) THEN 0 ELSE 1 END)
  + (CASE WHEN EXISTS (SELECT 1 FROM mart.dim_customer WHERE customer_key = -1) THEN 0 ELSE 1 END),
    CASE WHEN (EXISTS (SELECT 1 FROM shared.dim_term WHERE term_key = -1)
           AND EXISTS (SELECT 1 FROM mart.dim_customer WHERE customer_key = -1))
         THEN 'PASS' ELSE 'FAIL' END,
    'Verifies term_key = -1 and customer_key = -1 exist';

-- 3. VALIDITY: positive quantities/prices/amounts and valid txn_type/payment_method
INSERT INTO audit.test_results (test_category, test_name, rows_failed, status, details)
SELECT
    'validity',
    'fct_sales_amounts_and_codes_valid',
    count(*),
    CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'Checks quantity > 0, unit_price > 0, discount_amount >= 0, line_amount > 0, valid txn_type & payment_method'
FROM mart.fct_sales
WHERE quantity <= 0
   OR unit_price <= 0
   OR discount_amount < 0
   OR line_amount <= 0
   OR txn_type NOT IN ('SALE', 'REFUND')
   OR payment_method NOT IN ('CASH', 'GCASH', 'CARD');

-- 4. VALIDITY: shared.dim_college has exactly 5 standard colleges and student_ids match S + 7 digits
INSERT INTO audit.test_results (test_category, test_name, rows_failed, status, details)
SELECT
    'validity',
    'shared_standards_colleges_and_students',
    (SELECT abs(count(*) - 5) FROM shared.dim_college)
  + (SELECT count(*) FROM shared.dim_student WHERE student_id !~ '^S[0-9]{7}$'),
    CASE WHEN (SELECT count(*) FROM shared.dim_college) = 5
          AND NOT EXISTS (SELECT 1 FROM shared.dim_student WHERE student_id !~ '^S[0-9]{7}$')
         THEN 'PASS' ELSE 'FAIL' END,
    'Verifies exactly 5 standard colleges and S+7 digits student_id format';

-- 5. UNIQUENESS: grain (receipt_no, line_no) is unique in mart.fct_sales and SCD2 current rows are unique
INSERT INTO audit.test_results (test_category, test_name, rows_failed, status, details)
SELECT
    'uniqueness',
    'fct_sales_grain_and_dim_product_current_unique',
    (SELECT count(*) FROM (SELECT receipt_no, line_no FROM mart.fct_sales GROUP BY 1,2 HAVING count(*) > 1) d1)
  + (SELECT count(*) FROM (SELECT product_code FROM mart.dim_product WHERE is_current GROUP BY 1 HAVING count(*) > 1) d2),
    CASE WHEN NOT EXISTS (SELECT 1 FROM mart.fct_sales GROUP BY receipt_no, line_no HAVING count(*) > 1)
          AND NOT EXISTS (SELECT 1 FROM mart.dim_product WHERE is_current GROUP BY product_code HAVING count(*) > 1)
         THEN 'PASS' ELSE 'FAIL' END,
    'Checks no duplicate (receipt_no, line_no) in fct_sales and at most 1 is_current row per product_code';

-- 6. CONSISTENCY: line_amount = quantity * unit_price - discount_amount
INSERT INTO audit.test_results (test_category, test_name, rows_failed, status, details)
SELECT
    'consistency',
    'fct_sales_line_amount_arithmetic',
    count(*),
    CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'Checks round(quantity * unit_price - discount_amount, 2) = line_amount'
FROM mart.fct_sales
WHERE round(quantity * unit_price - discount_amount, 2) <> round(line_amount, 2);

-- 7. CONSISTENCY: all foreign keys and SCD2 valid_from <= sold_at < valid_to hold
INSERT INTO audit.test_results (test_category, test_name, rows_failed, status, details)
SELECT
    'consistency',
    'fct_sales_referential_and_scd2_integrity',
    count(*),
    CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'Checks every fact row joins to valid dim_date, dim_term, dim_branch, dim_customer, and time-valid dim_product'
FROM mart.fct_sales f
LEFT JOIN shared.dim_date d   ON d.date_key = f.date_key
LEFT JOIN shared.dim_term t   ON t.term_key = f.term_key
LEFT JOIN mart.dim_branch b   ON b.branch_key = f.branch_key
LEFT JOIN mart.dim_product p  ON p.product_key = f.product_key
LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key
WHERE d.date_key IS NULL
   OR t.term_key IS NULL
   OR b.branch_key IS NULL
   OR c.customer_key IS NULL
   OR p.product_key IS NULL
   OR f.sold_at < p.valid_from
   OR f.sold_at >= p.valid_to;

-- 8. FRESHNESS: check if any branch has unresolved STALE alert from latest freshness run (placeholder; updated by 03_freshness_alert.sql)
INSERT INTO audit.test_results (test_category, test_name, rows_failed, status, details)
SELECT
    'freshness',
    'branch_feed_freshness_check',
    count(*),
    CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'Checks audit.alerts for unresolved STALE_BRANCH alerts (run 03_freshness_alert.sql to evaluate against load_date)'
FROM audit.alerts
WHERE alert_type = 'STALE_BRANCH' AND resolved = false;

COMMIT;

-- Evidence 1.7: Test results table
SELECT test_id, test_category, test_name, rows_failed, status, details
FROM audit.test_results
ORDER BY test_id;

-- Evidence 1.8: Reject table grouped by reason + 3 sample rows
SELECT reject_reason, count(*) AS rejected_rows
FROM rej.rej_sales
GROUP BY reject_reason
ORDER BY rejected_rows DESC, reject_reason;

SELECT reject_id, batch_tag, reject_reason, receipt_no, line_no, sold_at, branch_code, product_code, quantity, line_total
FROM rej.rej_sales
ORDER BY reject_id
LIMIT 3;
