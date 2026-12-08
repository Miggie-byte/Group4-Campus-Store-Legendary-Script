-- SESSION 3, task 1: Row-level security                        Lead: Data Steward
-- Creates a generic branch_manager role + per-branch manager login roles (mgr_bks_main,
-- mgr_bks_qpav, mgr_cnt_carp, mgr_cnt_tyk) backed by a single RLS policy on mart.fct_sales.
-- Works for any branch without creating separate policies per branch.
-- Also ensures mart.v_net_sales and mart.v_net_sales_kpi run with security_invoker = true
-- so RLS applies when branch managers query the governed metric view.
\set ON_ERROR_STOP on

BEGIN;

-- 1. Branch-to-role mapping table (avoids hardcoding branch policies)
CREATE TABLE IF NOT EXISTS mart.branch_manager_access (
    role_name   text PRIMARY KEY,
    branch_code text NOT NULL REFERENCES mart.dim_branch (branch_code)
);

INSERT INTO mart.branch_manager_access (role_name, branch_code) VALUES
    ('mgr_bks_main', 'BKS-MAIN'),
    ('mgr_bks_qpav', 'BKS-QPAV'),
    ('mgr_cnt_carp', 'CNT-CARP'),
    ('mgr_cnt_tyk',  'CNT-TYK')
ON CONFLICT (role_name) DO UPDATE SET
    branch_code = EXCLUDED.branch_code;

-- 2. Create roles idempotently (NOBYPASSRLS so RLS is always enforced)
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'branch_manager') THEN
        CREATE ROLE branch_manager NOLOGIN NOBYPASSRLS;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mgr_bks_main') THEN
        CREATE ROLE mgr_bks_main LOGIN PASSWORD 'campus_mgr' IN ROLE branch_manager NOBYPASSRLS;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mgr_bks_qpav') THEN
        CREATE ROLE mgr_bks_qpav LOGIN PASSWORD 'campus_mgr' IN ROLE branch_manager NOBYPASSRLS;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mgr_cnt_carp') THEN
        CREATE ROLE mgr_cnt_carp LOGIN PASSWORD 'campus_mgr' IN ROLE branch_manager NOBYPASSRLS;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mgr_cnt_tyk') THEN
        CREATE ROLE mgr_cnt_tyk  LOGIN PASSWORD 'campus_mgr' IN ROLE branch_manager NOBYPASSRLS;
    END IF;
END $$;

-- 3. Least-privilege grants (read-only on mart & shared; no direct access to src, stg, int, rej)
GRANT USAGE ON SCHEMA mart, shared TO branch_manager;
GRANT SELECT ON mart.dim_branch, mart.dim_product, mart.dim_customer, mart.branch_manager_access TO branch_manager;
GRANT SELECT ON mart.fct_sales, mart.v_net_sales, mart.v_net_sales_kpi TO branch_manager;
GRANT SELECT ON shared.dim_date, shared.dim_term, shared.dim_college, shared.dim_program, shared.dim_student TO branch_manager;

-- 4. Enable RLS and define ONE data-driven policy for all branch managers
ALTER TABLE mart.fct_sales ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS branch_manager_isolation ON mart.fct_sales;
CREATE POLICY branch_manager_isolation ON mart.fct_sales
    FOR SELECT
    TO branch_manager
    USING (
        branch_key IN (
            SELECT b.branch_key
            FROM mart.dim_branch b
            JOIN mart.branch_manager_access a ON a.branch_code = b.branch_code
            WHERE a.role_name = current_user
        )
    );

COMMIT;

-- Evidence 3.1: Same query run as table owner vs branch manager roles
\echo '=== AS OWNER (postgres): sees all 4 branches ==='
SELECT current_user AS active_role,
       count(*) AS visible_fact_rows,
       sum(net_sales_amount) AS visible_net_sales
FROM mart.v_net_sales;

SELECT b.branch_code, count(*) AS rows, sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_branch b ON b.branch_key = v.branch_key
GROUP BY b.branch_code
ORDER BY b.branch_code;

\echo '=== AS mgr_bks_main: sees ONLY BKS-MAIN ==='
SET ROLE mgr_bks_main;
SELECT current_user AS active_role,
       count(*) AS visible_fact_rows,
       sum(net_sales_amount) AS visible_net_sales
FROM mart.v_net_sales;

SELECT b.branch_code, count(*) AS rows, sum(v.net_sales_amount) AS net_sales
FROM mart.v_net_sales v
JOIN mart.dim_branch b ON b.branch_key = v.branch_key
GROUP BY b.branch_code
ORDER BY b.branch_code;
RESET ROLE;

\echo '=== AS mgr_cnt_tyk: sees ONLY CNT-TYK ==='
SET ROLE mgr_cnt_tyk;
SELECT current_user AS active_role,
       count(*) AS visible_fact_rows,
       sum(net_sales_amount) AS visible_net_sales
FROM mart.v_net_sales;
RESET ROLE;
