-- SESSION 2, task 2: SCD Type 2 on product price               Lead: Data Architect + ETL Engineer
-- Prerequisite: run source/04_price_change_may15.sql.
-- 1. Re-stage and clean src.products.
-- 2. Apply SCD Type 2 to mart.dim_product (close old price period, insert new price period)
--    and insert brand-new products.
-- 3. Load May 15-16 sales via watermark CDC (calls 01_watermark_load logic).
--
-- Evidence: both rows of changed products in mart.dim_product, and sales before/after
-- pointing to old vs new product_key.
\set ON_ERROR_STOP on

-- 1. Re-stage src.products -> stg.stg_products and clean -> int.int_products
DROP TABLE IF EXISTS stg.stg_products;
CREATE TABLE stg.stg_products AS
SELECT product_code, product_name, category, unit_price, is_active, updated_at, now() AS _staged_at
FROM src.products;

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

-- 2. SCD Type 2 update on mart.dim_product
BEGIN;

-- Type 1 attributes: update name/category across versions if changed
UPDATE mart.dim_product d
SET product_name = p.product_name,
    category     = p.category
FROM int.int_products p
WHERE d.product_code = p.product_code
  AND (d.product_name IS DISTINCT FROM p.product_name OR d.category IS DISTINCT FROM p.category);

-- Type 2 close old current version where unit_price changed
UPDATE mart.dim_product d
SET valid_to   = p.source_updated_at,
    is_current = false
FROM int.int_products p
WHERE d.product_code = p.product_code
  AND d.is_current = true
  AND d.unit_price <> p.unit_price
  AND d.valid_from < p.source_updated_at;

-- Insert new price version for changed products OR brand-new products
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
    WHERE d.product_code = p.product_code AND d.is_current = true
);

COMMIT;

-- 3. Load May 15-16 sales using the watermark loader
\i sql/05_cdc/01_watermark_load.sql

-- Evidence 2.3: Both SCD2 versions of changed products and fact rows before vs after May 15
SELECT product_key, product_code, product_name, unit_price, valid_from, valid_to, is_current
FROM mart.dim_product
WHERE product_code IN (
    SELECT product_code FROM mart.dim_product GROUP BY product_code HAVING count(*) > 1
)
ORDER BY product_code, valid_from;

SELECT
    p.product_code,
    p.product_key,
    p.unit_price AS dim_unit_price,
    p.valid_from,
    p.valid_to,
    p.is_current,
    count(f.sales_key) AS fact_rows,
    min(f.sold_at) AS first_sale_at,
    max(f.sold_at) AS last_sale_at
FROM mart.dim_product p
JOIN mart.fct_sales f ON f.product_key = p.product_key
WHERE p.product_code IN ('BK-0003', 'CN-0001', 'CN-0012')
GROUP BY p.product_key, p.product_code, p.unit_price, p.valid_from, p.valid_to, p.is_current
ORDER BY p.product_code, p.valid_from;
