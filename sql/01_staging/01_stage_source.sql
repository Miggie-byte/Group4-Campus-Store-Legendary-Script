-- SESSION 1, task 1: Staging                                   Lead: ETL Engineer
-- Copy every src table into a stg_ table WITHOUT changing it (same columns, all text).
-- Handles both pre-upgrade (13 columns) and post-upgrade (14 columns with order_channel) src.sales.
-- Save your starting watermark here: the largest src.sales.updated_at you staged.
--
-- Evidence: row counts of src.* next to stg.* (they must be equal).
\set ON_ERROR_STOP on

BEGIN;

-- 1. Reference & Dimension staging tables (full refresh, unchanged text)
DROP TABLE IF EXISTS stg.stg_branches;
CREATE TABLE stg.stg_branches AS
SELECT branch_code, branch_name, branch_type, building, opened_on,
       now() AS _staged_at
FROM src.branches;

DROP TABLE IF EXISTS stg.stg_products;
CREATE TABLE stg.stg_products AS
SELECT product_code, product_name, category, unit_price, is_active, updated_at,
       now() AS _staged_at
FROM src.products;

DROP TABLE IF EXISTS stg.stg_customers;
CREATE TABLE stg.stg_customers AS
SELECT customer_id, customer_type, id_number, full_name, registered_on,
       now() AS _staged_at
FROM src.customers;

DROP TABLE IF EXISTS stg.stg_academic_calendar;
CREATE TABLE stg.stg_academic_calendar AS
SELECT term_code, academic_year, term_name, start_date, end_date,
       prelim_exam_start, prelim_exam_end, final_exam_start, final_exam_end,
       now() AS _staged_at
FROM src.academic_calendar;

-- 2. Sales staging table (schema-safe across POS upgrade adding order_channel)
CREATE TABLE IF NOT EXISTS stg.stg_sales (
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
    _staged_at      timestamptz NOT NULL DEFAULT now()
);

TRUNCATE TABLE stg.stg_sales;

DO $$
DECLARE
    v_has_order_channel boolean;
BEGIN
    SELECT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'src'
          AND table_name = 'sales'
          AND column_name = 'order_channel'
    ) INTO v_has_order_channel;

    IF v_has_order_channel THEN
        EXECUTE 'ALTER TABLE stg.stg_sales ADD COLUMN IF NOT EXISTS order_channel text';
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
END $$;

-- 3. Enrollment extract staging tables
DROP TABLE IF EXISTS stg.stg_enroll_students;
CREATE TABLE stg.stg_enroll_students AS
SELECT student_id, full_name, program_code, college, year_level,
       now() AS _staged_at
FROM src.enroll_students;

DROP TABLE IF EXISTS stg.stg_enroll_courses;
CREATE TABLE stg.stg_enroll_courses AS
SELECT course_code, course_title, units, college,
       now() AS _staged_at
FROM src.enroll_courses;

DROP TABLE IF EXISTS stg.stg_enroll_enrollments;
CREATE TABLE stg.stg_enroll_enrollments AS
SELECT enrollment_id, student_id, course_code, academic_term, enrollment_date, status,
       now() AS _staged_at
FROM src.enroll_enrollments;

-- 4. Save starting watermark ONLY if not already initialized
INSERT INTO audit.load_watermarks (source_name, watermark_ts)
SELECT 'src.sales', max(updated_at::timestamp)
FROM stg.stg_sales
ON CONFLICT (source_name) DO NOTHING;

INSERT INTO audit.load_log (step_name, batch_tag, rows_read, rows_inserted, notes)
SELECT '01_stage_source', 'stage_all',
       (SELECT count(*) FROM src.sales),
       (SELECT count(*) FROM stg.stg_sales),
       'Staged all 8 src tables into stg without altering values';

COMMIT;

-- Evidence 1.1: Row counts of src.* next to stg.*
SELECT tbl, src_rows, stg_rows, (src_rows = stg_rows) AS counts_match
FROM (
    SELECT 'branches' AS tbl, (SELECT count(*) FROM src.branches) AS src_rows, (SELECT count(*) FROM stg.stg_branches) AS stg_rows
    UNION ALL SELECT 'products', (SELECT count(*) FROM src.products), (SELECT count(*) FROM stg.stg_products)
    UNION ALL SELECT 'customers', (SELECT count(*) FROM src.customers), (SELECT count(*) FROM stg.stg_customers)
    UNION ALL SELECT 'academic_calendar', (SELECT count(*) FROM src.academic_calendar), (SELECT count(*) FROM stg.stg_academic_calendar)
    UNION ALL SELECT 'sales', (SELECT count(*) FROM src.sales), (SELECT count(*) FROM stg.stg_sales)
    UNION ALL SELECT 'enroll_students', (SELECT count(*) FROM src.enroll_students), (SELECT count(*) FROM stg.stg_enroll_students)
    UNION ALL SELECT 'enroll_courses', (SELECT count(*) FROM src.enroll_courses), (SELECT count(*) FROM stg.stg_enroll_courses)
    UNION ALL SELECT 'enroll_enrollments', (SELECT count(*) FROM src.enroll_enrollments), (SELECT count(*) FROM stg.stg_enroll_enrollments)
) x
ORDER BY tbl;

SELECT source_name, watermark_ts, last_lsn FROM audit.load_watermarks;
