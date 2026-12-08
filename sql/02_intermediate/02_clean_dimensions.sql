-- SESSION 1, task 2: Cleaning rules for products, branches, customers
-- Same idea as sales: trim and fix codes, one row per real product / branch / customer.
\set ON_ERROR_STOP on

-- Ensure helper exists even if run independently before 01_clean_sales.sql
CREATE OR REPLACE FUNCTION int.parse_money(val text)
RETURNS numeric(12,2)
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v text;
BEGIN
    v := NULLIF(trim(val), '');
    IF v IS NULL THEN RETURN NULL; END IF;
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

BEGIN;

-- 1. Branches -> int.int_branches
DROP TABLE IF EXISTS int.int_branches;
CREATE TABLE int.int_branches AS
SELECT DISTINCT ON (upper(trim(branch_code)))
    upper(trim(branch_code)) AS branch_code,
    trim(branch_name)        AS branch_name,
    upper(trim(branch_type)) AS branch_type,
    trim(building)           AS building,
    trim(opened_on)::date    AS opened_on,
    now()                    AS _cleaned_at
FROM stg.stg_branches
ORDER BY upper(trim(branch_code)), trim(opened_on) DESC;

ALTER TABLE int.int_branches ADD PRIMARY KEY (branch_code);

-- 2. Products -> int.int_products
-- Fixes: trim/upper product_code, empty category -> 'Uncategorized', strip PHP/commas from unit_price, deduplicate (cn-0007)
DROP TABLE IF EXISTS int.int_products;
CREATE TABLE int.int_products AS
SELECT DISTINCT ON (upper(trim(product_code)))
    upper(trim(product_code))                           AS product_code,
    trim(product_name)                                  AS product_name,
    COALESCE(NULLIF(trim(category), ''), 'Uncategorized') AS category,
    int.parse_money(unit_price)::numeric(10,2)          AS unit_price,
    (upper(trim(is_active)) = 'Y')                      AS is_active,
    trim(updated_at)::timestamp                         AS source_updated_at,
    now()                                               AS _cleaned_at
FROM stg.stg_products
ORDER BY upper(trim(product_code)), trim(updated_at)::timestamp DESC, (product_code = upper(trim(product_code))) DESC;

ALTER TABLE int.int_products ADD PRIMARY KEY (product_code);

-- 3. Customers -> int.int_customers
-- Fixes: trim/upper customer_id, customer_type, id_number; deduplicate (C0021)
DROP TABLE IF EXISTS int.int_customers;
CREATE TABLE int.int_customers AS
SELECT DISTINCT ON (upper(trim(customer_id)))
    upper(trim(customer_id))                            AS customer_id,
    upper(trim(customer_type))                          AS customer_type,
    CASE WHEN upper(trim(customer_type)) = 'STUDENT' THEN upper(trim(id_number)) END AS student_id,
    CASE WHEN upper(trim(customer_type)) = 'STAFF'   THEN upper(trim(id_number)) END AS staff_no,
    trim(full_name)                                     AS full_name,
    trim(registered_on)::date                           AS registered_on,
    now()                                               AS _cleaned_at
FROM stg.stg_customers
ORDER BY upper(trim(customer_id)), trim(registered_on)::date DESC;

ALTER TABLE int.int_customers ADD PRIMARY KEY (customer_id);

-- 4. Academic Calendar -> int.int_academic_calendar
DROP TABLE IF EXISTS int.int_academic_calendar;
CREATE TABLE int.int_academic_calendar AS
SELECT
    replace(trim(term_code), '-', '')::integer          AS term_key,
    trim(term_code)                                     AS term_code,
    trim(academic_year)                                 AS academic_year,
    trim(term_name)                                     AS term_name,
    trim(start_date)::date                              AS start_date,
    trim(end_date)::date                                AS end_date,
    NULLIF(trim(prelim_exam_start), '')::date           AS prelim_exam_start,
    NULLIF(trim(prelim_exam_end), '')::date             AS prelim_exam_end,
    NULLIF(trim(final_exam_start), '')::date            AS final_exam_start,
    NULLIF(trim(final_exam_end), '')::date              AS final_exam_end
FROM stg.stg_academic_calendar;

ALTER TABLE int.int_academic_calendar ADD PRIMARY KEY (term_key);

-- Record dimension cleaning stats
DELETE FROM audit.cleaning_rule_stats WHERE batch_tag = 'src_dims_full' AND entity IN ('products', 'customers');

INSERT INTO audit.cleaning_rule_stats (batch_tag, entity, rule_name, action_type, rows_touched, description)
VALUES
    ('src_dims_full', 'products', 'trim_upper_product_code', 'FIX',
     (SELECT count(*) FROM stg.stg_products WHERE product_code <> upper(trim(product_code))),
     'Trimmed whitespace and uppercased product_code'),
    ('src_dims_full', 'products', 'empty_category_uncategorized', 'FIX',
     (SELECT count(*) FROM stg.stg_products WHERE NULLIF(trim(category), '') IS NULL),
     'Replaced empty product category with Uncategorized'),
    ('src_dims_full', 'products', 'strip_currency_product_price', 'FIX',
     (SELECT count(*) FROM stg.stg_products WHERE unit_price ~* '(PHP|,)'),
     'Stripped PHP prefix and commas from product unit_price'),
    ('src_dims_full', 'products', 'deduplicate_products', 'DEDUPLICATE',
     (SELECT count(*) FROM stg.stg_products) - (SELECT count(*) FROM int.int_products),
     'Deduplicated product rows by normalized product_code (e.g., cn-0007)'),
    ('src_dims_full', 'customers', 'trim_upper_customer_fields', 'FIX',
     (SELECT count(*) FROM stg.stg_customers WHERE customer_type <> upper(trim(customer_type)) OR id_number <> upper(trim(id_number))),
     'Trimmed and uppercased customer_type and id_number'),
    ('src_dims_full', 'customers', 'deduplicate_customers', 'DEDUPLICATE',
     (SELECT count(*) FROM stg.stg_customers) - (SELECT count(*) FROM int.int_customers),
     'Deduplicated customer rows by normalized customer_id (e.g., C0021)');

COMMIT;

SELECT entity, rule_name, action_type, rows_touched, description
FROM audit.cleaning_rule_stats
WHERE batch_tag = 'src_dims_full'
ORDER BY entity, rule_name;
