# Dashboard (Session 2, task 7)

Lead: Query Analyst.

A self-contained interactive analytics dashboard powered directly by the governed metric view `mart.v_net_sales` (and `mart.v_net_sales_kpi`). Every sales chart and KPI uses `net_sales_amount` from `mart.v_net_sales` so all figures match `sql/06_analytics/business_questions.sql` to the centavo.

## Files
- `queries.sql` — All dashboard SQL queries reading from `mart.v_net_sales` (compatible with Metabase, Superset, or Evidence)
- `export_data.py` — Exports live PostgreSQL query results into `dashboard/data.json`
- `server.py` — Zero-dependency Python HTTP server (`http://localhost:8765`) serving `index.html` and live `/api/dashboard`
- `index.html` — Interactive 5-chart dashboard covering Q1, Q2, Q4, Q5, and Q6
- `data.json` — Latest snapshot exported from `campus_store`

## Run Live Against PostgreSQL
```powershell
python dashboard/export_data.py
python dashboard/server.py
```
Then open `http://localhost:8765` in your browser.
