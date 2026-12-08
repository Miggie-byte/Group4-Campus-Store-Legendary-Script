-- SESSION 1, task 6: Freshness test and a simple alert         Lead: Data Steward
-- Rule: every branch sells Monday to Saturday. A branch is STALE when its newest sale
-- is more than 2 days older than the load date.
-- Session 1 load date: 2026-05-01.
-- Can be overridden via psql -v load_date="'2026-05-20'" if needed; defaults to 2026-05-01 when
-- max(sold_at) <= 2026-05-01, else (max(sold_at)::date + 1) per docs/04_source_data_dictionary.md.
\set ON_ERROR_STOP on

DO $$
DECLARE
    v_max_sale_date date;
    v_load_date     date;
    v_stale_cnt     integer := 0;
    r               record;
BEGIN
    SELECT max(sold_at)::date INTO v_max_sale_date FROM mart.fct_sales;

    IF v_max_sale_date <= DATE '2026-04-30' THEN
        v_load_date := DATE '2026-05-01';
    ELSE
        v_load_date := v_max_sale_date + 1;
    END IF;

    -- Resolve previous alerts for this evaluation before logging current status
    DELETE FROM audit.alerts WHERE alert_type = 'STALE_BRANCH' AND load_date = v_load_date;

    FOR r IN
        SELECT
            b.branch_code,
            b.branch_name,
            max(f.sold_at)::date AS newest_sale_date,
            (v_load_date - max(f.sold_at)::date) AS days_behind
        FROM mart.dim_branch b
        LEFT JOIN mart.fct_sales f ON f.branch_key = b.branch_key
        GROUP BY b.branch_code, b.branch_name
        ORDER BY b.branch_code
    LOOP
        IF r.newest_sale_date IS NULL OR r.days_behind > 2 THEN
            v_stale_cnt := v_stale_cnt + 1;
            INSERT INTO audit.alerts (load_date, branch_code, alert_type, severity, message, resolved)
            VALUES (
                v_load_date,
                r.branch_code,
                'STALE_BRANCH',
                'WARNING',
                format('Branch %s (%s) is STALE as of %s: newest sale is %s (%s days behind, threshold > 2 days)',
                       r.branch_code, r.branch_name, v_load_date, r.newest_sale_date, r.days_behind),
                false
            );
            RAISE WARNING 'FRESHNESS ALERT: Branch % (%) is STALE as of % — newest sale % (% days old, threshold > 2 days)!',
                r.branch_code, r.branch_name, v_load_date, r.newest_sale_date, r.days_behind;
        ELSE
            UPDATE audit.alerts
            SET resolved = true
            WHERE alert_type = 'STALE_BRANCH'
              AND branch_code = r.branch_code
              AND resolved = false
              AND load_date < v_load_date;
        END IF;
    END LOOP;

    -- Update the freshness test row in audit.test_results
    DELETE FROM audit.test_results WHERE test_category = 'freshness' AND test_name = 'branch_feed_freshness_check';
    INSERT INTO audit.test_results (test_category, test_name, rows_failed, status, details)
    VALUES (
        'freshness',
        'branch_feed_freshness_check',
        v_stale_cnt,
        CASE WHEN v_stale_cnt = 0 THEN 'PASS' ELSE 'FAIL' END,
        format('Evaluated on load_date=%s; stale branches=%s', v_load_date, v_stale_cnt)
    );
END $$;

-- Evidence 1.9: Branch freshness status & fired alerts
SELECT
    b.branch_code,
    b.branch_name,
    max(f.sold_at)::date AS newest_sale_date,
    CASE WHEN max(f.sold_at)::date <= DATE '2026-04-30' THEN DATE '2026-05-01' ELSE (max(f.sold_at)::date + 1) END AS load_date,
    (CASE WHEN max(f.sold_at)::date <= DATE '2026-04-30' THEN DATE '2026-05-01' ELSE (max(f.sold_at)::date + 1) END
     - max(f.sold_at)::date) AS days_old,
    CASE
        WHEN (CASE WHEN max(f.sold_at)::date <= DATE '2026-04-30' THEN DATE '2026-05-01' ELSE (max(f.sold_at)::date + 1) END
              - max(f.sold_at)::date) > 2 THEN 'STALE'
        ELSE 'OK'
    END AS freshness_status
FROM mart.dim_branch b
LEFT JOIN mart.fct_sales f ON f.branch_key = b.branch_key
GROUP BY b.branch_code, b.branch_name
ORDER BY b.branch_code;

SELECT alert_id, load_date, branch_code, alert_type, severity, message, resolved
FROM audit.alerts
ORDER BY alert_id DESC;
