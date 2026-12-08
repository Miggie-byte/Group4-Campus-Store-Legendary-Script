-- Setup: Audit, Reject, and Tombstone tables for the Campus Store warehouse.
-- Run once after 02_star_schema.sql:
--   psql -d campus_store -f sql/00_setup/03_audit_and_reject_tables.sql
\set ON_ERROR_STOP on

-- ------------------------------------------------------------------ rej
CREATE TABLE IF NOT EXISTS rej.rej_sales (
    reject_id       bigserial PRIMARY KEY,
    batch_tag       text NOT NULL,
    rejected_at     timestamptz NOT NULL DEFAULT now(),
    reject_reason   text NOT NULL,
    receipt_no      text,
    line_no         text,
    sold_at         text,
    branch_code     text,
    product_code    text,
    customer_id     text,
    txn_type        text,
    quantity        text,
    unit_price      text,
    discount        text,
    line_total      text,
    payment_method  text,
    updated_at      text,
    order_channel   text
);

CREATE TABLE IF NOT EXISTS rej.rej_enrollment (
    reject_id       bigserial PRIMARY KEY,
    source_table    text NOT NULL,
    rejected_at     timestamptz NOT NULL DEFAULT now(),
    reject_reason   text NOT NULL,
    raw_record      jsonb NOT NULL
);

-- ------------------------------------------------------------------ audit
CREATE TABLE IF NOT EXISTS audit.load_watermarks (
    source_name     text PRIMARY KEY,
    watermark_ts    timestamp NOT NULL,
    last_lsn        bigint,
    updated_at      timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit.load_log (
    load_id             bigserial PRIMARY KEY,
    step_name           text NOT NULL,
    batch_tag           text,
    rows_read           integer NOT NULL DEFAULT 0,
    rows_inserted       integer NOT NULL DEFAULT 0,
    rows_updated        integer NOT NULL DEFAULT 0,
    rows_deleted        integer NOT NULL DEFAULT 0,
    rows_rejected       integer NOT NULL DEFAULT 0,
    duplicates_removed  integer NOT NULL DEFAULT 0,
    load_ts             timestamptz NOT NULL DEFAULT now(),
    notes               text
);

CREATE TABLE IF NOT EXISTS audit.cleaning_rule_stats (
    stat_id         bigserial PRIMARY KEY,
    run_ts          timestamptz NOT NULL DEFAULT now(),
    batch_tag       text NOT NULL,
    entity          text NOT NULL,
    rule_name       text NOT NULL,
    action_type     text NOT NULL CHECK (action_type IN ('FIX', 'REJECT', 'DEDUPLICATE')),
    rows_touched    integer NOT NULL,
    description     text NOT NULL
);

CREATE TABLE IF NOT EXISTS audit.test_results (
    test_id         bigserial PRIMARY KEY,
    run_ts          timestamptz NOT NULL DEFAULT now(),
    test_category   text NOT NULL CHECK (test_category IN ('completeness', 'validity', 'uniqueness', 'consistency', 'freshness')),
    test_name       text NOT NULL,
    rows_failed     integer NOT NULL,
    status          text NOT NULL CHECK (status IN ('PASS', 'FAIL')),
    details         text
);

CREATE TABLE IF NOT EXISTS audit.alerts (
    alert_id        bigserial PRIMARY KEY,
    alert_ts        timestamptz NOT NULL DEFAULT now(),
    load_date       date NOT NULL,
    branch_code     text,
    alert_type      text NOT NULL,
    severity        text NOT NULL CHECK (severity IN ('INFO', 'WARNING', 'CRITICAL')),
    message         text NOT NULL,
    resolved        boolean NOT NULL DEFAULT false
);

-- Tombstones for receipt lines deleted by the change log so reruns do not resurrect them.
CREATE TABLE IF NOT EXISTS audit.deleted_sales_keys (
    receipt_no      text NOT NULL,
    line_no         integer NOT NULL,
    deleted_lsn     bigint,
    deleted_at      timestamp NOT NULL,
    PRIMARY KEY (receipt_no, line_no)
);

-- Audit log for applied change-log LSNs to guarantee idempotency when replaying change logs.
CREATE TABLE IF NOT EXISTS audit.applied_change_log_events (
    lsn             bigint PRIMARY KEY,
    xid             bigint,
    op              text NOT NULL,
    receipt_no      text NOT NULL,
    line_no         integer NOT NULL,
    committed_at    timestamp NOT NULL,
    applied_at      timestamptz NOT NULL DEFAULT now()
);
