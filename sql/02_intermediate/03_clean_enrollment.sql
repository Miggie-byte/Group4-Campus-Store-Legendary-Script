-- SESSION 1, task 5: Clean the enrollment extracts             Lead: Data Architect
-- Sources: stg.stg_enroll_students, stg.stg_enroll_courses, stg.stg_enroll_enrollments.
-- Follows class standards in docs/02_grain_and_star_schema.md:
--   student_id = trimmed, upper case, S + 7 digits
--   term_code  = 2025-1, 2025-2, 2025-3
--   5 colleges = CCS, CoE, CBA, CAL, CoS
\set ON_ERROR_STOP on

-- College standardization function
CREATE OR REPLACE FUNCTION int.standardize_college_code(val text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v text := upper(regexp_replace(trim(coalesce(val, '')), '\s+', ' ', 'g'));
BEGIN
    IF v = '' THEN
        RETURN NULL;
    ELSIF v IN ('CCS', 'COLL. OF COMPUTER STUDIES', 'COLLEGE OF COMPUTER STUDIES') THEN
        RETURN 'CCS';
    ELSIF v IN ('COE', 'COLL. OF ENGINEERING', 'COLLEGE OF ENGINEERING') THEN
        RETURN 'CoE';
    ELSIF v IN ('CBA', 'COLLEGE OF BUSINESS ADMIN.', 'COLLEGE OF BUSINESS ADMINISTRATION') THEN
        RETURN 'CBA';
    ELSIF v IN ('CAL', 'COLL. OF ARTS & LETTERS', 'COLLEGE OF ARTS & LETTERS', 'COLLEGE OF ARTS AND LETTERS') THEN
        RETURN 'CAL';
    ELSIF v IN ('COS', 'COLL. OF SCIENCE', 'COLLEGE OF SCIENCE') THEN
        RETURN 'CoS';
    ELSE
        RETURN NULL;
    END IF;
END;
$$;

-- Helper: derive college from program_code when college is missing
CREATE OR REPLACE FUNCTION int.program_to_college_code(prog text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    p text := upper(trim(coalesce(prog, '')));
BEGIN
    IF p IN ('BSCS', 'BSIT', 'BSIS') THEN RETURN 'CCS';
    ELSIF p IN ('BSCE', 'BSEE', 'BSME') THEN RETURN 'CoE';
    ELSIF p IN ('BSA', 'BSBA') THEN RETURN 'CBA';
    ELSIF p IN ('ABELS', 'ABCOMM') THEN RETURN 'CAL';
    ELSIF p IN ('BSMATH', 'BSBIO') THEN RETURN 'CoS';
    ELSE RETURN NULL;
    END IF;
END;
$$;

-- Helper: clean year_level ('1st' -> 1, 'Two' -> 2, valid range 1..5)
CREATE OR REPLACE FUNCTION int.parse_year_level(val text)
RETURNS smallint
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v text := upper(trim(coalesce(val, '')));
BEGIN
    IF v = '' THEN RETURN NULL;
    ELSIF v IN ('1', '1ST', 'FIRST', 'ONE') THEN RETURN 1;
    ELSIF v IN ('2', '2ND', 'SECOND', 'TWO') THEN RETURN 2;
    ELSIF v IN ('3', '3RD', 'THIRD', 'THREE') THEN RETURN 3;
    ELSIF v IN ('4', '4TH', 'FOURTH', 'FOUR') THEN RETURN 4;
    ELSIF v IN ('5', '5TH', 'FIFTH', 'FIVE') THEN RETURN 5;
    ELSE RETURN NULL; -- e.g. '0', '7' are out of valid 1-5 undergraduate range
    END IF;
END;
$$;

-- Helper: clean enrollment date (YYYY-MM-DD, MM/DD/YYYY, DD-Mon-YYYY)
CREATE OR REPLACE FUNCTION int.parse_enroll_date(val text)
RETURNS date
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v text := NULLIF(trim(val), '');
BEGIN
    IF v IS NULL OR upper(v) = 'N/A' THEN RETURN NULL; END IF;
    IF v ~ '^\d{4}-\d{2}-\d{2}$' THEN
        RETURN to_date(v, 'YYYY-MM-DD');
    ELSIF v ~ '^\d{2}/\d{2}/\d{4}$' THEN
        RETURN to_date(v, 'MM/DD/YYYY');
    ELSIF v ~ '^\d{2}-[A-Za-z]{3}-\d{4}$' THEN
        RETURN to_date(v, 'DD-Mon-YYYY');
    END IF;
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

-- Helper: standardize term code
CREATE OR REPLACE FUNCTION int.standardize_term_code(val text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v text := upper(trim(coalesce(val, '')));
BEGIN
    IF v IN ('2025-1', '1ST SEMESTER 2025-2026', '2025-2026 1ST SEM', 'AY2025-26 S1') THEN
        RETURN '2025-1';
    ELSIF v IN ('2025-2', '2ND SEMESTER 2025-2026', '2025-2026 2ND SEM', 'AY2025-26 S2') THEN
        RETURN '2025-2';
    ELSIF v IN ('2025-3', 'SPECIAL TERM 2025-2026', 'AY2025-26 S3') THEN
        RETURN '2025-3';
    ELSE
        RETURN NULL;
    END IF;
END;
$$;

BEGIN;

DELETE FROM rej.rej_enrollment;

-- 1. Standard 5 Colleges
DROP TABLE IF EXISTS int.int_colleges;
CREATE TABLE int.int_colleges (
    college_code    text PRIMARY KEY,
    college_name    text NOT NULL
);

INSERT INTO int.int_colleges (college_code, college_name) VALUES
    ('CCS', 'College of Computer Studies'),
    ('CoE', 'College of Engineering'),
    ('CBA', 'College of Business Administration'),
    ('CAL', 'College of Arts and Letters'),
    ('CoS', 'College of Science');

-- Audit of every distinct raw college spelling found in enrollment extracts -> standard 5
DROP TABLE IF EXISTS int.int_college_spelling_map;
CREATE TABLE int.int_college_spelling_map AS
SELECT DISTINCT
    raw_college,
    int.standardize_college_code(raw_college) AS mapped_college_code
FROM (
    SELECT college AS raw_college FROM stg.stg_enroll_students
    UNION
    SELECT college AS raw_college FROM stg.stg_enroll_courses
) u
WHERE NULLIF(trim(raw_college), '') IS NOT NULL
ORDER BY mapped_college_code, raw_college;

-- 2. Clean Students (deduplicate & resolve conflicting student_id by highest year_level then latest row)
DROP TABLE IF EXISTS int.int_students;
CREATE TABLE int.int_students (
    student_id      text PRIMARY KEY,
    full_name       text NOT NULL,
    program_code    text,
    college_code    text,
    year_level      smallint,
    _cleaned_at     timestamptz NOT NULL DEFAULT now()
);

WITH cleaned_raw AS (
    SELECT
        ctid AS raw_ctid,
        upper(trim(student_id)) AS c_student_id,
        trim(full_name)         AS c_full_name,
        NULLIF(upper(trim(program_code)), '') AS c_program_code,
        COALESCE(
            int.standardize_college_code(college),
            int.program_to_college_code(program_code)
        ) AS c_college_code,
        int.parse_year_level(year_level) AS c_year_level,
        student_id AS orig_student_id,
        full_name  AS orig_full_name,
        program_code AS orig_program_code,
        college    AS orig_college,
        year_level AS orig_year_level
    FROM stg.stg_enroll_students
),
dedup_exact AS (
    SELECT *,
           row_number() OVER (
               PARTITION BY c_student_id, c_full_name, c_program_code, c_college_code, c_year_level
               ORDER BY raw_ctid
           ) AS exact_rn
    FROM cleaned_raw
),
ranked AS (
    SELECT *,
           row_number() OVER (
               PARTITION BY c_student_id
               ORDER BY c_year_level DESC NULLS LAST, (c_program_code IS NOT NULL) DESC, raw_ctid DESC
           ) AS conflict_rn
    FROM dedup_exact
    WHERE exact_rn = 1
),
log_conflicts AS (
    INSERT INTO rej.rej_enrollment (source_table, reject_reason, raw_record)
    SELECT 'stg_enroll_students', 'CONFLICTING_STUDENT_SUPERSEDED',
           jsonb_build_object(
               'student_id', orig_student_id, 'full_name', orig_full_name,
               'program_code', orig_program_code, 'college', orig_college, 'year_level', orig_year_level
           )
    FROM ranked
    WHERE conflict_rn > 1
)
INSERT INTO int.int_students (student_id, full_name, program_code, college_code, year_level)
SELECT c_student_id, c_full_name, c_program_code, c_college_code, c_year_level
FROM ranked
WHERE conflict_rn = 1
  AND c_student_id ~ '^S[0-9]{7}$';

-- 3. Programs derived from cleaned students (plus any standard programs)
DROP TABLE IF EXISTS int.int_programs;
CREATE TABLE int.int_programs (
    program_code    text PRIMARY KEY,
    college_code    text NOT NULL REFERENCES int.int_colleges (college_code)
);

INSERT INTO int.int_programs (program_code, college_code)
SELECT DISTINCT program_code, college_code
FROM int.int_students
WHERE program_code IS NOT NULL
  AND college_code IS NOT NULL
ON CONFLICT (program_code) DO NOTHING;

-- 4. Clean Courses (resolve CS102 and ENGR102 conflicts by keeping latest extract record with valid college)
DROP TABLE IF EXISTS int.int_courses;
CREATE TABLE int.int_courses (
    course_code     text PRIMARY KEY,
    course_title    text,
    units           numeric(3,1),
    college_code    text
);

WITH raw_courses AS (
    SELECT
        ctid AS raw_ctid,
        upper(trim(course_code)) AS c_course_code,
        NULLIF(trim(course_title), '') AS c_course_title,
        CASE
            WHEN trim(units) ~ '^\d+(\.\d+)?$' AND trim(units)::numeric > 0 THEN trim(units)::numeric(3,1)
            WHEN upper(trim(units)) = 'THREE' THEN 3.0
            ELSE NULL
        END AS c_units,
        COALESCE(
            int.standardize_college_code(college),
            CASE
                WHEN upper(trim(course_code)) LIKE 'BIO%' OR upper(trim(course_code)) LIKE 'CHM%' OR upper(trim(course_code)) LIKE 'MATH%' THEN 'CoS'
                WHEN upper(trim(course_code)) LIKE 'CS%' OR upper(trim(course_code)) LIKE 'IT%' THEN 'CCS'
                WHEN upper(trim(course_code)) LIKE 'ENGR%' OR upper(trim(course_code)) LIKE 'EE%' OR upper(trim(course_code)) LIKE 'CE%' THEN 'CoE'
                WHEN upper(trim(course_code)) LIKE 'BA%' OR upper(trim(course_code)) LIKE 'ACC%' OR upper(trim(course_code)) LIKE 'ECO%' OR upper(trim(course_code)) LIKE 'MKT%' THEN 'CBA'
                WHEN upper(trim(course_code)) LIKE 'ENG%' OR upper(trim(course_code)) LIKE 'COM%' OR upper(trim(course_code)) LIKE 'PHL%' OR upper(trim(course_code)) LIKE 'LIT%' OR upper(trim(course_code)) LIKE 'HIS%' THEN 'CAL'
            END
        ) AS c_college_code,
        course_code AS orig_cc, course_title AS orig_ct, units AS orig_u, college AS orig_col
    FROM stg.stg_enroll_courses
),
dedup_c AS (
    SELECT *,
           row_number() OVER (
               PARTITION BY c_course_code
               ORDER BY raw_ctid DESC
           ) AS rn
    FROM raw_courses
),
log_c AS (
    INSERT INTO rej.rej_enrollment (source_table, reject_reason, raw_record)
    SELECT 'stg_enroll_courses', 'DUPLICATE_OR_CONFLICTING_COURSE_SUPERSEDED',
           jsonb_build_object('course_code', orig_cc, 'course_title', orig_ct, 'units', orig_u, 'college', orig_col)
    FROM dedup_c WHERE rn > 1
)
INSERT INTO int.int_courses (course_code, course_title, units, college_code)
SELECT c_course_code, c_course_title, c_units, c_college_code
FROM dedup_c WHERE rn = 1;

-- 5. Clean Enrollments (deduplicate, standardize term/status/dates, reject invalid rows)
DROP TABLE IF EXISTS int.int_enrollments;
CREATE TABLE int.int_enrollments (
    enrollment_id   text PRIMARY KEY,
    student_id      text NOT NULL,
    course_code     text NOT NULL,
    term_code       text NOT NULL,
    enrollment_date date,
    status          text NOT NULL CHECK (status IN ('ENROLLED', 'COMPLETED', 'DROPPED'))
);

WITH raw_e AS (
    SELECT
        ctid AS raw_ctid,
        upper(trim(enrollment_id)) AS c_enrollment_id,
        CASE
            WHEN upper(trim(student_id)) ~ '^STU-\d{7}$' THEN 'S' || substring(upper(trim(student_id)) from 5)
            ELSE upper(trim(student_id))
        END AS c_student_id,
        NULLIF(upper(trim(course_code)), '') AS c_course_code,
        int.standardize_term_code(academic_term) AS c_term_code,
        int.parse_enroll_date(enrollment_date) AS c_enroll_date,
        CASE
            WHEN upper(trim(status)) IN ('ENROLLED') THEN 'ENROLLED'
            WHEN upper(trim(status)) IN ('COMPLETED', 'COMPLEATED') THEN 'COMPLETED'
            WHEN upper(trim(status)) IN ('DROPPED', 'DRP') THEN 'DROPPED'
            ELSE NULL
        END AS c_status,
        enrollment_id AS o_eid, student_id AS o_sid, course_code AS o_cc,
        academic_term AS o_term, enrollment_date AS o_dt, status AS o_st
    FROM stg.stg_enroll_enrollments
),
dedup_e AS (
    SELECT *,
           row_number() OVER (
               PARTITION BY c_enrollment_id
               ORDER BY (c_status = 'DROPPED') DESC, raw_ctid DESC
           ) AS rn
    FROM raw_e
),
validated_e AS (
    SELECT *,
           NULLIF(concat_ws('; ',
               CASE WHEN c_student_id IS NULL OR NOT EXISTS (SELECT 1 FROM int.int_students s WHERE s.student_id = c_student_id)
                    THEN 'UNKNOWN_OR_MISSING_STUDENT' END,
               CASE WHEN c_course_code IS NULL OR NOT EXISTS (SELECT 1 FROM int.int_courses c WHERE c.course_code = c_course_code)
                    THEN 'UNKNOWN_OR_MISSING_COURSE' END,
               CASE WHEN c_term_code IS NULL THEN 'INVALID_TERM' END,
               CASE WHEN NULLIF(trim(o_dt), '') IS NOT NULL AND upper(trim(o_dt)) <> 'N/A' AND c_enroll_date IS NULL
                    THEN 'INVALID_DATE' END,
               CASE WHEN c_status IS NULL THEN 'MISSING_OR_INVALID_STATUS' END
           ), '') AS reject_reason
    FROM dedup_e
    WHERE rn = 1
),
log_rej_e AS (
    INSERT INTO rej.rej_enrollment (source_table, reject_reason, raw_record)
    SELECT 'stg_enroll_enrollments', reject_reason,
           jsonb_build_object('enrollment_id', o_eid, 'student_id', o_sid, 'course_code', o_cc,
                              'academic_term', o_term, 'enrollment_date', o_dt, 'status', o_st)
    FROM validated_e
    WHERE reject_reason IS NOT NULL
)
INSERT INTO int.int_enrollments (enrollment_id, student_id, course_code, term_code, enrollment_date, status)
SELECT c_enrollment_id, c_student_id, c_course_code, c_term_code, c_enroll_date, c_status
FROM validated_e
WHERE reject_reason IS NULL;

COMMIT;

-- Summary of college spellings mapped to the 5 standard colleges
SELECT mapped_college_code, raw_college
FROM int.int_college_spelling_map
ORDER BY mapped_college_code, raw_college;

SELECT 'int_colleges' AS tbl, count(*) FROM int.int_colleges
UNION ALL SELECT 'int_programs', count(*) FROM int.int_programs
UNION ALL SELECT 'int_students', count(*) FROM int.int_students
UNION ALL SELECT 'int_courses', count(*) FROM int.int_courses
UNION ALL SELECT 'int_enrollments', count(*) FROM int.int_enrollments
UNION ALL SELECT 'rej_enrollment', count(*) FROM rej.rej_enrollment;
