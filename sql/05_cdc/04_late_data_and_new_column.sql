-- SESSION 2, task 3: Late and changed data                     Lead: ETL Engineer
-- Prerequisite: run source/05_late_sales_and_new_column_may19.sql.
--   a) Evolve warehouse tables safely to add order_channel (degenerate dimension on mart.fct_sales),
--      keeping all pre-upgrade rows valid (default 'UNKNOWN').
--   b) Load May 18-19 sales + late sales from 2026-05-13 & 2026-05-14 via watermark CDC.
--      Verify late sales join to the historical (pre-May-15) dim_product price row.
\set ON_ERROR_STOP on

BEGIN;

ALTER TABLE stg.stg_sales ADD COLUMN IF NOT EXISTS order_channel text;
ALTER TABLE rej.rej_sales ADD COLUMN IF NOT EXISTS order_channel text;
ALTER TABLE int.int_sales ADD COLUMN IF NOT EXISTS order_channel text;
ALTER TABLE mart.fct_sales ADD COLUMN IF NOT EXISTS order_channel text NOT NULL DEFAULT 'UNKNOWN';

COMMIT;

-- Load May 18-19 and late sales via watermark CDC
\i sql/05_cdc/01_watermark_load.sql

-- Evidence 2.5: New column order_channel in staging and mart (old rows remain valid)
SELECT COALESCE(order_channel, '(NULL - pre-upgrade)') AS stg_order_channel, count(*) AS stg_rows
FROM stg.stg_sales
GROUP BY 1
ORDER BY stg_rows DESC;

SELECT order_channel AS mart_order_channel, count(*) AS fact_rows,
       sum(CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END) AS net_sales
FROM mart.fct_sales
GROUP BY 1
ORDER BY fact_rows DESC;

-- Evidence 2.4: Late sales joined to dim_product carrying the price true on the day of sale
SELECT
    f.receipt_no,
    f.line_no,
    f.sold_at,
    f.source_updated_at AS arrived_at,
    f.order_channel,
    p.product_key,
    p.product_code,
    p.product_name,
    f.unit_price AS sale_unit_price,
    p.unit_price AS dim_product_price_at_sale,
    p.valid_from,
    p.valid_to,
    p.is_current
FROM mart.fct_sales f
JOIN mart.dim_product p ON p.product_key = f.product_key
WHERE f.receipt_no IN ('CNT-TYK-20260513-9001', 'CNT-TYK-20260514-9002')
ORDER BY f.sold_at;
