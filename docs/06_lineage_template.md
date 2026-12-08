# Lineage: from source files to the dashboard

## End-to-End Data Flow

```mermaid
flowchart LR
    S01["source/01..06_*.sql<br/>(Extract & CDC SQL files)"] --> SRC["src.*<br/>(branches, products, customers,<br/>academic_calendar, sales,<br/>sales_change_log, sales_reextract_20260317,<br/>enroll_students/courses/enrollments)"]
    SRC -->|"sql/01_staging/01_stage_source.sql<br/>(unmodified text copy + watermark init)"| STG["stg.stg_*<br/>(stg_sales, stg_products,<br/>stg_branches, stg_customers,<br/>stg_sales_change_log, stg_enroll_*)"]
    STG -->|"sql/02_intermediate/01_clean_sales.sql<br/>02_clean_dimensions.sql<br/>03_clean_enrollment.sql"| INT["int.int_*<br/>(deduplicated, typed, standardized;<br/>int_sales, int_products, int_students...)"]
    INT -->|"Invalid / referential / arithmetic failures"| REJ["rej.rej_sales &amp;<br/>rej.rej_enrollment"]
    INT -->|"sql/03_marts/01_load_dimensions.sql<br/>03_shared_dimensions.sql"| DIMS["mart.dim_branch, dim_product (SCD2),<br/>dim_customer (-1)<br/>shared.dim_date, dim_term (-1),<br/>dim_college, dim_program, dim_student"]
    INT -->|"sql/03_marts/02_load_fct_sales.sql<br/>+ sql/05_cdc/01..05_*.sql"| FCT["mart.fct_sales<br/>(grain: receipt_no + line_no;<br/>RLS enabled)"]
    DIMS -->|"Surrogate key &amp; SCD2 time lookup"| FCT
    FCT -->|"sql/03_marts/04_metric_net_sales.sql<br/>(SALE line_amount - REFUND line_amount)"| METRIC["mart.v_net_sales &amp;<br/>mart.v_net_sales_kpi"]
    METRIC -->|"sql/06_analytics/business_questions.sql"| ANALYTICS["Q1–Q6 Answers &amp;<br/>mart.mv_branch_term_product_sales"]
    METRIC -->|"dashboard/export_data.py &amp;<br/>dashboard/server.py"| DASH["dashboard/index.html<br/>(5 Charts + KPI Strip)"]
```

## Column Lineage Trace: `line_total` → `line_amount` → `net_sales_amount` → `net_sales`

| Stage | Object.Column | Script | Transformation |
|---|---|---|---|
| Source | `src.sales.line_total` | `source/01..06_*.sql` | Raw text string (some values have `PHP ` prefix or commas). |
| Staging | `stg.stg_sales.line_total` | `sql/01_staging/01_stage_source.sql` | Copied verbatim as `text`; no modifications. |
| Intermediate | `int.int_sales.line_amount` | `sql/02_intermediate/01_clean_sales.sql` | `int.parse_money()` strips `PHP` / `,`, casts to `numeric(12,2)`; verified `round(quantity * unit_price - discount, 2) = line_amount` (else sent to `rej.rej_sales`). Exact duplicates removed; conflicting keys resolved by newest `updated_at`; tombstoned keys excluded. |
| Mart Fact | `mart.fct_sales.line_amount` | `sql/03_marts/02_load_fct_sales.sql` & `sql/05_cdc/*` | Stored as positive `numeric(12,2)` on both `SALE` and `REFUND` rows; `source_updated_at` guard prevents stale overwrites. |
| Governed Metric | `mart.v_net_sales.net_sales_amount` | `sql/03_marts/04_metric_net_sales.sql` | `CASE WHEN txn_type = 'SALE' THEN line_amount ELSE -line_amount END` (`security_invoker = true`). |
| Analytics & Dashboard | `net_sales` | `sql/06_analytics/business_questions.sql`, `dashboard/queries.sql`, `dashboard/index.html` | `SUM(net_sales_amount)` aggregated across dimensions (total `₱1,541,594.50` across `9,359` lines). |
