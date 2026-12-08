-- SESSION 2, task 6: Analytical SQL                            Lead: Query Analyst
-- Answers Q1 to Q6 from docs/01_business_questions.md.
-- Every sales calculation reads net_sales_amount from mart.v_net_sales (single governed metric).
-- Includes subtotal checks for ROLLUP (Q1) and CUBE (Q2), and Performance Tuner
-- EXPLAIN (ANALYZE, BUFFERS) before and after adding a covering index.
\set ON_ERROR_STOP on

\echo '=== Q1: Net sales per branch type, branch, and term (ROLLUP) ==='
SELECT
    CASE WHEN GROUPING(b.branch_type) = 1 THEN 'GRAND TOTAL' ELSE b.branch_type END AS branch_type,
    CASE WHEN GROUPING(b.branch_name) = 1 THEN 'ALL BRANCHES' ELSE b.branch_name END AS branch_name,
    CASE WHEN GROUPING(t.term_code)   = 1 THEN 'ALL TERMS'    ELSE t.term_code   END AS term_code,
    sum(v.net_sales_amount) AS net_sales,
    count(*)                AS line_count
FROM mart.v_net_sales v
JOIN mart.dim_branch b ON b.branch_key = v.branch_key
JOIN shared.dim_term t ON t.term_key   = v.term_key
GROUP BY ROLLUP (b.branch_type, b.branch_name, t.term_code)
ORDER BY
    GROUPING(b.branch_type), b.branch_type,
    GROUPING(b.branch_name), b.branch_name,
    GROUPING(t.term_code), t.term_code;

\echo '--- Q1 Subtotal Verification ---'
WITH rollup_res AS (
    SELECT
        GROUPING(b.branch_type) AS g_type,
        GROUPING(b.branch_name) AS g_branch,
        GROUPING(t.term_code)   AS g_term,
        sum(v.net_sales_amount) AS net_sales
    FROM mart.v_net_sales v
    JOIN mart.dim_branch b ON b.branch_key = v.branch_key
    JOIN shared.dim_term t ON t.term_key   = v.term_key
    GROUP BY ROLLUP (b.branch_type, b.branch_name, t.term_code)
)
SELECT
    max(net_sales) FILTER (WHERE g_type = 1 AND g_branch = 1 AND g_term = 1) AS grand_total,
    sum(net_sales) FILTER (WHERE g_type = 0 AND g_branch = 1 AND g_term = 1) AS sum_branch_type_subtotals,
    sum(net_sales) FILTER (WHERE g_type = 0 AND g_branch = 0 AND g_term = 1) AS sum_branch_subtotals,
    sum(net_sales) FILTER (WHERE g_type = 0 AND g_branch = 0 AND g_term = 0) AS sum_leaf_rows,
    (max(net_sales) FILTER (WHERE g_type = 1) = sum(net_sales) FILTER (WHERE g_type = 0 AND g_branch = 1)
     AND max(net_sales) FILTER (WHERE g_type = 1) = sum(net_sales) FILTER (WHERE g_type = 0 AND g_branch = 0 AND g_term = 1)
     AND max(net_sales) FILTER (WHERE g_type = 1) = sum(net_sales) FILTER (WHERE g_type = 0 AND g_branch = 0 AND g_term = 0)) AS all_levels_match
FROM rollup_res;

\echo '=== Q2: Net sales by product category and customer type (CUBE) ==='
SELECT
    CASE WHEN GROUPING(p.category)      = 1 THEN 'ALL CATEGORIES'     ELSE p.category      END AS category,
    CASE WHEN GROUPING(c.customer_type) = 1 THEN 'ALL CUSTOMER TYPES' ELSE c.customer_type END AS customer_type,
    sum(v.net_sales_amount) AS net_sales,
    count(*)                AS line_count
FROM mart.v_net_sales v
JOIN mart.dim_product  p ON p.product_key  = v.product_key
JOIN mart.dim_customer c ON c.customer_key = v.customer_key
GROUP BY CUBE (p.category, c.customer_type)
ORDER BY
    GROUPING(p.category), p.category,
    GROUPING(c.customer_type), c.customer_type;

\echo '--- Q2 Subtotal Verification ---'
WITH cube_res AS (
    SELECT
        GROUPING(p.category)      AS g_cat,
        GROUPING(c.customer_type) AS g_cust,
        sum(v.net_sales_amount)   AS net_sales
    FROM mart.v_net_sales v
    JOIN mart.dim_product  p ON p.product_key  = v.product_key
    JOIN mart.dim_customer c ON c.customer_key = v.customer_key
    GROUP BY CUBE (p.category, c.customer_type)
)
SELECT
    max(net_sales) FILTER (WHERE g_cat = 1 AND g_cust = 1) AS grand_total,
    sum(net_sales) FILTER (WHERE g_cat = 0 AND g_cust = 1) AS sum_category_subtotals,
    sum(net_sales) FILTER (WHERE g_cat = 1 AND g_cust = 0) AS sum_customer_type_subtotals,
    sum(net_sales) FILTER (WHERE g_cat = 0 AND g_cust = 0) AS sum_detail_cells,
    (max(net_sales) FILTER (WHERE g_cat = 1 AND g_cust = 1) = sum(net_sales) FILTER (WHERE g_cat = 0 AND g_cust = 1)
     AND max(net_sales) FILTER (WHERE g_cat = 1 AND g_cust = 1) = sum(net_sales) FILTER (WHERE g_cat = 1 AND g_cust = 0)
     AND max(net_sales) FILTER (WHERE g_cat = 1 AND g_cust = 1) = sum(net_sales) FILTER (WHERE g_cat = 0 AND g_cust = 0)) AS all_cube_slices_match
FROM cube_res;

\echo '=== Q3: Top 5 products per branch per term by net sales ==='
WITH prod_sales AS (
    SELECT
        b.branch_code,
        t.term_code,
        p.product_code,
        p.product_name,
        sum(v.net_sales_amount) AS net_sales,
        sum(v.net_units)        AS net_units
    FROM mart.v_net_sales v
    JOIN mart.dim_branch  b ON b.branch_key  = v.branch_key
    JOIN shared.dim_term  t ON t.term_key    = v.term_key
    JOIN mart.dim_product p ON p.product_key = v.product_key
    GROUP BY b.branch_code, t.term_code, p.product_code, p.product_name
),
ranked AS (
    SELECT *,
           dense_rank() OVER (PARTITION BY branch_code, term_code ORDER BY net_sales DESC) AS sales_rank
    FROM prod_sales
)
SELECT branch_code, term_code, sales_rank, product_code, product_name, net_units, net_sales
FROM ranked
WHERE sales_rank <= 5
ORDER BY branch_code, term_code, sales_rank, product_code;

\echo '=== Q4a: Monthly net sales per branch, MoM change, and running total within term ==='
WITH monthly AS (
    SELECT
        b.branch_code,
        t.term_code,
        d.year_month,
        sum(v.net_sales_amount) AS monthly_net_sales
    FROM mart.v_net_sales v
    JOIN mart.dim_branch b ON b.branch_key = v.branch_key
    JOIN shared.dim_date d ON d.date_key   = v.date_key
    JOIN shared.dim_term t ON t.term_key   = v.term_key
    GROUP BY b.branch_code, t.term_code, d.year_month
)
SELECT
    branch_code,
    term_code,
    year_month,
    monthly_net_sales,
    lag(monthly_net_sales) OVER (PARTITION BY branch_code ORDER BY year_month) AS prev_month_net_sales,
    monthly_net_sales - lag(monthly_net_sales) OVER (PARTITION BY branch_code ORDER BY year_month) AS mom_change,
    sum(monthly_net_sales) OVER (
        PARTITION BY branch_code, term_code
        ORDER BY year_month
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS term_running_total
FROM monthly
ORDER BY branch_code, year_month;

\echo '=== Q4b: Canteens 7-day moving average of daily net sales (last 14 operating days shown) ==='
WITH canteen_daily AS (
    SELECT
        b.branch_code,
        d.full_date,
        sum(v.net_sales_amount) AS daily_net_sales
    FROM mart.v_net_sales v
    JOIN mart.dim_branch b ON b.branch_key = v.branch_key
    JOIN shared.dim_date d ON d.date_key   = v.date_key
    WHERE b.branch_type = 'CANTEEN'
    GROUP BY b.branch_code, d.full_date
),
with_ma AS (
    SELECT
        branch_code,
        full_date,
        daily_net_sales,
        round(avg(daily_net_sales) OVER (
            PARTITION BY branch_code
            ORDER BY full_date::timestamp
            RANGE BETWEEN INTERVAL '6 days' PRECEDING AND CURRENT ROW
        ), 2) AS ma_7day_net_sales
    FROM canteen_daily
)
SELECT * FROM with_ma
WHERE full_date >= DATE '2026-05-01'
ORDER BY branch_code, full_date;

\echo '=== Q5a: Canteen daily net sales — exam weeks vs non-exam weeks ==='
WITH canteen_daily AS (
    SELECT
        d.full_date,
        d.is_exam_week,
        sum(v.net_sales_amount) AS daily_canteen_net_sales
    FROM mart.v_net_sales v
    JOIN mart.dim_branch b ON b.branch_key = v.branch_key
    JOIN shared.dim_date d ON d.date_key   = v.date_key
    WHERE b.branch_type = 'CANTEEN'
    GROUP BY d.full_date, d.is_exam_week
)
SELECT
    CASE WHEN is_exam_week THEN 'Exam Week' ELSE 'Regular Week' END AS week_type,
    count(*)                                 AS operating_days,
    sum(daily_canteen_net_sales)             AS total_net_sales,
    round(avg(daily_canteen_net_sales), 2)   AS avg_daily_net_sales
FROM canteen_daily
GROUP BY is_exam_week
ORDER BY is_exam_week DESC;

\echo '=== Q5b: Student spend per buyer by college ==='
SELECT
    col.college_code,
    col.college_name,
    count(DISTINCT c.customer_key)                             AS active_student_buyers,
    count(*)                                                   AS line_items,
    sum(v.net_sales_amount)                                    AS total_net_sales,
    round(sum(v.net_sales_amount) / count(DISTINCT c.customer_key), 2) AS avg_spend_per_buyer
FROM mart.v_net_sales v
JOIN mart.dim_customer c   ON c.customer_key = v.customer_key
JOIN shared.dim_student s  ON s.student_id   = c.student_id AND s.is_current = true
JOIN shared.dim_program pr ON pr.program_key = s.program_key
JOIN shared.dim_college col ON col.college_key = pr.college_key
GROUP BY col.college_code, col.college_name
ORDER BY avg_spend_per_buyer DESC;

\echo '=== Q6: Price-changed products (May 15, 2026) — units sold & net sales at old vs new price ==='
WITH changed_products AS (
    SELECT product_code
    FROM mart.dim_product
    GROUP BY product_code
    HAVING count(*) > 1
)
SELECT
    p.product_code,
    p.product_name,
    CASE WHEN p.is_current THEN 'NEW PRICE' ELSE 'OLD PRICE' END AS price_period,
    p.unit_price       AS catalog_unit_price,
    p.valid_from,
    p.valid_to,
    coalesce(sum(v.net_units), 0)        AS net_units_sold,
    coalesce(sum(v.net_sales_amount), 0) AS net_sales
FROM mart.dim_product p
JOIN changed_products cp ON cp.product_code = p.product_code
LEFT JOIN mart.v_net_sales v ON v.product_key = p.product_key
GROUP BY p.product_code, p.product_name, p.is_current, p.unit_price, p.valid_from, p.valid_to
ORDER BY p.product_code, p.valid_from;

-- ================================================================ Performance Tuner: Before & After Plan
\echo '=== PERFORMANCE TUNER: Q3 Plan BEFORE index + summary table ==='
DROP MATERIALIZED VIEW IF EXISTS mart.mv_branch_term_product_sales;
DROP INDEX IF EXISTS mart.idx_fct_sales_branch_term_product_cov;
ANALYZE mart.fct_sales;

EXPLAIN (ANALYZE, BUFFERS)
SELECT b.branch_code, t.term_code, p.product_code, p.product_name,
       sum(v.net_units) AS net_units, sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_branch  b ON b.branch_key  = v.branch_key
JOIN shared.dim_term  t ON t.term_key    = v.term_key
JOIN mart.dim_product p ON p.product_key = v.product_key
GROUP BY b.branch_code, t.term_code, p.product_code, p.product_name;

\echo '=== PERFORMANCE TUNER: Create covering index + materialized summary table ==='
CREATE INDEX idx_fct_sales_branch_term_product_cov
    ON mart.fct_sales (branch_key, term_key, product_key)
    INCLUDE (txn_type, line_amount, quantity);

CREATE MATERIALIZED VIEW mart.mv_branch_term_product_sales AS
SELECT b.branch_code, t.term_code, p.product_code, p.product_name,
       sum(v.net_units) AS net_units, sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_branch  b ON b.branch_key  = v.branch_key
JOIN shared.dim_term  t ON t.term_key    = v.term_key
JOIN mart.dim_product p ON p.product_key = v.product_key
GROUP BY b.branch_code, t.term_code, p.product_code, p.product_name;

ANALYZE mart.fct_sales;
ANALYZE mart.mv_branch_term_product_sales;

\echo '=== PERFORMANCE TUNER: Q3 Plan AFTER summary table ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT branch_code, term_code, product_code, product_name, net_units, net_sales
FROM mart.mv_branch_term_product_sales;
