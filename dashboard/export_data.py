"""Exports live dashboard data from PostgreSQL (mart.v_net_sales) into dashboard/data.json."""
import json
import os
import subprocess

DB_NAME = os.environ.get("PGDATABASE", "campus_store")
DB_USER = os.environ.get("PGUSER", "postgres")

SQL = """
SELECT json_build_object(
    'kpi', (SELECT row_to_json(k) FROM mart.v_net_sales_kpi k),
    'branch_term', (
        SELECT json_agg(t ORDER BY t.branch_code, t.term_code)
        FROM (
            SELECT b.branch_code, b.branch_name, b.branch_type, tm.term_code,
                   sum(v.net_sales_amount)::numeric(12,2) AS net_sales
            FROM mart.v_net_sales v
            JOIN mart.dim_branch b ON b.branch_key = v.branch_key
            JOIN shared.dim_term tm ON tm.term_key = v.term_key
            GROUP BY b.branch_code, b.branch_name, b.branch_type, tm.term_code
        ) t
    ),
    'monthly_trend', (
        SELECT json_agg(t ORDER BY t.year_month, t.branch_code)
        FROM (
            SELECT d.year_month, b.branch_code,
                   sum(v.net_sales_amount)::numeric(12,2) AS net_sales
            FROM mart.v_net_sales v
            JOIN mart.dim_branch b ON b.branch_key = v.branch_key
            JOIN shared.dim_date d ON d.date_key = v.date_key
            GROUP BY d.year_month, b.branch_code
        ) t
    ),
    'category_customer', (
        SELECT json_agg(t ORDER BY t.total_cat DESC, t.customer_type)
        FROM (
            SELECT p.category, c.customer_type,
                   sum(v.net_sales_amount)::numeric(12,2) AS net_sales,
                   sum(sum(v.net_sales_amount)) OVER (PARTITION BY p.category) AS total_cat
            FROM mart.v_net_sales v
            JOIN mart.dim_product p ON p.product_key = v.product_key
            JOIN mart.dim_customer c ON c.customer_key = v.customer_key
            GROUP BY p.category, c.customer_type
        ) t
    ),
    'exam_lift', (
        SELECT json_agg(t ORDER BY t.is_exam_week DESC)
        FROM (
            WITH canteen_daily AS (
                SELECT d.full_date, d.is_exam_week, sum(v.net_sales_amount) AS daily_sales
                FROM mart.v_net_sales v
                JOIN mart.dim_branch b ON b.branch_key = v.branch_key
                JOIN shared.dim_date d ON d.date_key = v.date_key
                WHERE b.branch_type = 'CANTEEN'
                GROUP BY d.full_date, d.is_exam_week
            )
            SELECT is_exam_week,
                   CASE WHEN is_exam_week THEN 'Exam Weeks' ELSE 'Regular Weeks' END AS label,
                   count(*) AS days,
                   round(avg(daily_sales), 2)::numeric(12,2) AS avg_daily_net_sales
            FROM canteen_daily
            GROUP BY is_exam_week
        ) t
    ),
    'college_spend', (
        SELECT json_agg(t ORDER BY t.avg_spend_per_buyer DESC)
        FROM (
            SELECT col.college_code, col.college_name,
                   count(DISTINCT c.customer_key) AS buyers,
                   sum(v.net_sales_amount)::numeric(12,2) AS net_sales,
                   round(sum(v.net_sales_amount) / count(DISTINCT c.customer_key), 2)::numeric(12,2) AS avg_spend_per_buyer
            FROM mart.v_net_sales v
            JOIN mart.dim_customer c ON c.customer_key = v.customer_key
            JOIN shared.dim_student s ON s.student_id = c.student_id AND s.is_current = true
            JOIN shared.dim_program pr ON pr.program_key = s.program_key
            JOIN shared.dim_college col ON col.college_key = pr.college_key
            GROUP BY col.college_code, col.college_name
        ) t
    ),
    'scd2_price_change', (
        SELECT json_agg(t ORDER BY t.product_code, t.valid_from)
        FROM (
            SELECT p.product_code, p.product_name, p.valid_from,
                   CASE WHEN p.is_current THEN 'New Price' ELSE 'Old Price' END AS period,
                   p.unit_price::numeric(10,2) AS unit_price,
                   coalesce(sum(v.net_units), 0) AS units,
                   coalesce(sum(v.net_sales_amount), 0)::numeric(12,2) AS net_sales
            FROM mart.dim_product p
            LEFT JOIN mart.v_net_sales v ON v.product_key = p.product_key
            WHERE p.product_code IN ('BK-0003', 'CN-0001', 'CN-0012')
            GROUP BY p.product_code, p.product_name, p.is_current, p.unit_price, p.valid_from
        ) t
    )
)::text;
"""


def fetch_dashboard_json() -> dict:
    raw = subprocess.check_output(
        ["psql", "-U", DB_USER, "-d", DB_NAME, "-t", "-A", "-c", SQL],
        text=True,
    ).strip()
    return json.loads(raw)


if __name__ == "__main__":
    data = fetch_dashboard_json()
    out_path = os.path.join(os.path.dirname(__file__), "data.json")
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
    print(f"Exported dashboard data to {out_path} (net_sales={data['kpi']['net_sales']})")
