-- SESSION 1, task 3: Surrogate key lookup and fact load        Lead: ETL Engineer
-- For each clean sales row, look up date_key, term_key, branch_key, product_key, customer_key,
-- then insert into mart.fct_sales. One row per receipt line (receipt_no + line_no).
-- Write this load so that running it twice does NOT add rows twice. You will need that in Session 2.
--
-- Evidence: count of fct_sales rows, and a query that shows no fact row has a missing key.
-- Performance Tuner: EXPLAIN (ANALYZE, BUFFERS) of the load's lookup query, with a one-line reading.

-- TODO
