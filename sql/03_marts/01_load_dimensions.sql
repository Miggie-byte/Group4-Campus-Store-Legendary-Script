-- SESSION 1, task 3: Load the dimensions FIRST                 Lead: ETL Engineer
-- Load shared.dim_term, shared.dim_date, mart.dim_branch, mart.dim_product, mart.dim_customer.
-- The tables already exist (sql/00_setup/02_star_schema.sql). Surrogate keys are made by the
-- warehouse, never copied from the source.
-- Remember the special rows: term_key -1 (no term) and customer_key -1 (unknown buyer).
-- dim_date must cover every day from 2025-08-01 to 2026-07-31.
--
-- Evidence: row count per dimension, and 5 sample rows of each.

-- TODO
