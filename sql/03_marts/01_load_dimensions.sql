-- SESSION 1, task 3: Load the dimensions FIRST                 Lead: ETL Engineer
-- Loads shared.dim_term, shared.dim_date, mart.dim_branch, mart.dim_product, mart.dim_customer.
-- Idempotent and SCD2-safe on mart.dim_product.
--
-- Evidence: row count per dimension, -1 rows, and 5 sample rows of each.
\set ON_ERROR_STOP on

BEGIN;

-- 1. shared.dim_term (-1 = outside term + terms from academic calendar)
INSERT INTO shared.dim_term (term_key, term_code, academic_year, term_name, start_date, end_date)
VALUES (-1, 'NO-TERM', 'N/A', 'Outside Term', NULL, NULL)
ON CONFLICT (term_key) DO UPDATE SET
    term_code     = EXCLUDED.term_code,
    academic_year = EXCLUDED.academic_year,
    term_name     = EXCLUDED.term_name;

INSERT INTO shared.dim_term (term_key, term_code, academic_year, term_name, start_date, end_date)
SELECT term_key, term_code, academic_year, term_name, start_date, end_date
FROM int.int_academic_calendar
ON CONFLICT (term_key) DO UPDATE SET
    term_code     = EXCLUDED.term_code,
    academic_year = EXCLUDED.academic_year,
    term_name     = EXCLUDED.term_name,
    start_date    = EXCLUDED.start_date,
    end_date      = EXCLUDED.end_date;

-- 2. shared.dim_date (every calendar day from 2025-08-01 to 2026-07-31)
INSERT INTO shared.dim_date (
    date_key, full_date, day_name, day_of_week, week_of_year,
    month_no, month_name, year_month, quarter_no, year_no,
    is_weekend, is_exam_week, term_key
)
SELECT
    to_char(d, 'YYYYMMDD')::integer                      AS date_key,
    d                                                    AS full_date,
    trim(to_char(d, 'FMDay'))                            AS day_name,
    EXTRACT(ISODOW FROM d)::smallint                     AS day_of_week,
    EXTRACT(WEEK FROM d)::smallint                       AS week_of_year,
    EXTRACT(MONTH FROM d)::smallint                      AS month_no,
    trim(to_char(d, 'FMMonth'))                          AS month_name,
    to_char(d, 'YYYY-MM')                                AS year_month,
    EXTRACT(QUARTER FROM d)::smallint                    AS quarter_no,
    EXTRACT(YEAR FROM d)::smallint                       AS year_no,
    (EXTRACT(ISODOW FROM d) IN (6, 7))                   AS is_weekend,
    COALESCE(
        (d BETWEEN cal.prelim_exam_start AND cal.prelim_exam_end)
        OR (d BETWEEN cal.final_exam_start AND cal.final_exam_end),
        false
    )                                                    AS is_exam_week,
    COALESCE(cal.term_key, -1)                           AS term_key
FROM generate_series(DATE '2025-08-01', DATE '2026-07-31', INTERVAL '1 day') AS gs(d)
LEFT JOIN int.int_academic_calendar cal
  ON d BETWEEN cal.start_date AND cal.end_date
ON CONFLICT (date_key) DO UPDATE SET
    is_exam_week = EXCLUDED.is_exam_week,
    term_key     = EXCLUDED.term_key;

-- 3. mart.dim_branch (Type 1)
INSERT INTO mart.dim_branch (branch_code, branch_name, branch_type, building)
SELECT branch_code, branch_name, branch_type, building
FROM int.int_branches
ON CONFLICT (branch_code) DO UPDATE SET
    branch_name = EXCLUDED.branch_name,
    branch_type = EXCLUDED.branch_type,
    building    = EXCLUDED.building;

-- 4. mart.dim_product (Type 2 on unit_price, Type 1 on product_name & category)
-- 4a. Type 1 overwrite on product_name & category across existing rows
UPDATE mart.dim_product d
SET product_name = p.product_name,
    category     = p.category
FROM int.int_products p
WHERE d.product_code = p.product_code
  AND (d.product_name IS DISTINCT FROM p.product_name OR d.category IS DISTINCT FROM p.category);

-- 4b. Type 2 close old current version if unit_price changed
UPDATE mart.dim_product d
SET valid_to   = p.source_updated_at,
    is_current = false
FROM int.int_products p
WHERE d.product_code = p.product_code
  AND d.is_current = true
  AND d.unit_price <> p.unit_price
  AND d.valid_from < p.source_updated_at;

-- 4c. Insert brand-new products (valid from 1900-01-01) OR new price versions (valid from source_updated_at)
INSERT INTO mart.dim_product (product_code, product_name, category, unit_price, valid_from, valid_to, is_current)
SELECT
    p.product_code,
    p.product_name,
    p.category,
    p.unit_price,
    CASE
        WHEN EXISTS (SELECT 1 FROM mart.dim_product d0 WHERE d0.product_code = p.product_code)
            THEN p.source_updated_at
        ELSE TIMESTAMP '1900-01-01'
    END AS valid_from,
    TIMESTAMP '9999-12-31' AS valid_to,
    true AS is_current
FROM int.int_products p
WHERE NOT EXISTS (
    SELECT 1 FROM mart.dim_product d
    WHERE d.product_code = p.product_code
      AND d.is_current = true
);

-- 5. mart.dim_customer (-1 = unknown buyer + registered buyers)
INSERT INTO mart.dim_customer (customer_key, customer_id, customer_type, student_id, staff_no)
OVERRIDING SYSTEM VALUE
VALUES (-1, 'UNKNOWN', 'UNKNOWN', NULL, NULL)
ON CONFLICT (customer_key) DO UPDATE SET
    customer_id   = EXCLUDED.customer_id,
    customer_type = EXCLUDED.customer_type;

INSERT INTO mart.dim_customer (customer_id, customer_type, student_id, staff_no)
SELECT customer_id, customer_type, student_id, staff_no
FROM int.int_customers
ON CONFLICT (customer_id) DO UPDATE SET
    customer_type = EXCLUDED.customer_type,
    student_id    = EXCLUDED.student_id,
    staff_no      = EXCLUDED.staff_no;

SELECT setval(
    pg_get_serial_sequence('mart.dim_customer', 'customer_key'),
    GREATEST((SELECT max(customer_key) FROM mart.dim_customer), 1)
);

COMMIT;

-- Evidence 1.3: Dimension counts and special -1 rows
SELECT 'shared.dim_term' AS dimension_table, count(*) AS row_count FROM shared.dim_term
UNION ALL SELECT 'shared.dim_date', count(*) FROM shared.dim_date
UNION ALL SELECT 'mart.dim_branch', count(*) FROM mart.dim_branch
UNION ALL SELECT 'mart.dim_product', count(*) FROM mart.dim_product
UNION ALL SELECT 'mart.dim_customer', count(*) FROM mart.dim_customer
ORDER BY dimension_table;

SELECT * FROM shared.dim_term ORDER BY term_key;
SELECT * FROM mart.dim_customer WHERE customer_key = -1;
SELECT * FROM mart.dim_branch ORDER BY branch_key;
SELECT * FROM mart.dim_product ORDER BY product_key LIMIT 5;
SELECT * FROM shared.dim_date ORDER BY date_key LIMIT 5;
