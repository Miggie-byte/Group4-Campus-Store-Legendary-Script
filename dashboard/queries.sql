-- Dashboard Queries (Session 2, task 7)
-- All sales metrics come exclusively from mart.v_net_sales / mart.v_net_sales_kpi.

-- 1. KPI Summary
SELECT total_fact_lines, total_receipts, gross_sales, refund_amount, total_discounts, net_sales
FROM mart.v_net_sales_kpi;

-- 2. Chart 1: Net Sales by Branch and Term
SELECT b.branch_code, b.branch_name, b.branch_type, t.term_code,
       sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_branch b ON b.branch_key = v.branch_key
JOIN shared.dim_term t ON t.term_key = v.term_key
GROUP BY b.branch_code, b.branch_name, b.branch_type, t.term_code
ORDER BY b.branch_code, t.term_code;

-- 3. Chart 2: Monthly Net Sales Trend by Branch
SELECT d.year_month, b.branch_code, sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_branch b ON b.branch_key = v.branch_key
JOIN shared.dim_date d ON d.date_key = v.date_key
GROUP BY d.year_month, b.branch_code
ORDER BY d.year_month, b.branch_code;

-- 4. Chart 3: Net Sales by Category and Customer Type
SELECT p.category, c.customer_type, sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_product p ON p.product_key = v.product_key
JOIN mart.dim_customer c ON c.customer_key = v.customer_key
GROUP BY p.category, c.customer_type
ORDER BY p.category, c.customer_type;

-- 5. Chart 4: Canteen Exam Week Lift & Student Spend by College
WITH canteen_daily AS (
    SELECT d.full_date, d.is_exam_week, sum(v.net_sales_amount) AS daily_net_sales
    FROM mart.v_net_sales v
    JOIN mart.dim_branch b ON b.branch_key = v.branch_key
    JOIN shared.dim_date d ON d.date_key = v.date_key
    WHERE b.branch_type = 'CANTEEN'
    GROUP BY d.full_date, d.is_exam_week
)
SELECT CASE WHEN is_exam_week THEN 'Exam Week' ELSE 'Regular Week' END AS week_type,
       count(*) AS days, round(avg(daily_net_sales), 2) AS avg_daily_net_sales
FROM canteen_daily
GROUP BY is_exam_week
ORDER BY is_exam_week DESC;

SELECT col.college_code, col.college_name,
       count(DISTINCT c.customer_key) AS buyers,
       sum(v.net_sales_amount) AS net_sales,
       round(sum(v.net_sales_amount) / count(DISTINCT c.customer_key), 2) AS avg_spend_per_buyer
FROM mart.v_net_sales v
JOIN mart.dim_customer c ON c.customer_key = v.customer_key
JOIN shared.dim_student s ON s.student_id = c.student_id AND s.is_current = true
JOIN shared.dim_program pr ON pr.program_key = s.program_key
JOIN shared.dim_college col ON col.college_key = pr.college_key
GROUP BY col.college_code, col.college_name
ORDER BY avg_spend_per_buyer DESC;

-- 6. Chart 5: May 15 Price Change Impact (SCD Type 2)
SELECT p.product_code, p.product_name,
       CASE WHEN p.is_current THEN 'New Price' ELSE 'Old Price' END AS period,
       p.unit_price, coalesce(sum(v.net_units), 0) AS units,
       coalesce(sum(v.net_sales_amount), 0) AS net_sales
FROM mart.dim_product p
LEFT JOIN mart.v_net_sales v ON v.product_key = p.product_key
WHERE p.product_code IN ('BK-0003', 'CN-0001', 'CN-0012')
GROUP BY p.product_code, p.product_name, p.is_current, p.unit_price, p.valid_from
ORDER BY p.product_code, p.valid_from;
