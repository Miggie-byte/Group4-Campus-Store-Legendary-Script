-- SESSION 1, task 5: Shared tables                             Lead: Data Architect
-- Builds shared.dim_college (5 rows), shared.dim_program, shared.dim_student,
-- and verifies shared.dim_term against class standards.
--
-- Evidence: row counts, college spelling mapping, and join from mart.dim_customer to shared.dim_student.
\set ON_ERROR_STOP on

BEGIN;

-- 1. shared.dim_college (exactly 5 colleges)
INSERT INTO shared.dim_college (college_code, college_name)
SELECT college_code, college_name
FROM int.int_colleges
ON CONFLICT (college_code) DO UPDATE SET
    college_name = EXCLUDED.college_name;

-- 2. shared.dim_program
INSERT INTO shared.dim_program (program_code, college_key)
SELECT p.program_code, c.college_key
FROM int.int_programs p
JOIN shared.dim_college c ON c.college_code = p.college_code
ON CONFLICT (program_code) DO UPDATE SET
    college_key = EXCLUDED.college_key;

-- 3. shared.dim_student (Type 2-ready, current rows)
INSERT INTO shared.dim_student (student_id, full_name, program_key, year_level, valid_from, valid_to, is_current)
SELECT
    s.student_id,
    s.full_name,
    p.program_key,
    s.year_level,
    DATE '1900-01-01',
    DATE '9999-12-31',
    true
FROM int.int_students s
LEFT JOIN shared.dim_program p ON p.program_code = s.program_code
ON CONFLICT (student_id, valid_from) DO UPDATE SET
    full_name   = EXCLUDED.full_name,
    program_key = EXCLUDED.program_key,
    year_level  = EXCLUDED.year_level,
    valid_to    = EXCLUDED.valid_to,
    is_current  = EXCLUDED.is_current;

COMMIT;

-- Evidence 1.6: Row counts, college mapping, and mart.dim_customer -> shared.dim_student join
SELECT 'shared.dim_college' AS shared_table, count(*) AS row_count FROM shared.dim_college
UNION ALL SELECT 'shared.dim_program', count(*) FROM shared.dim_program
UNION ALL SELECT 'shared.dim_student', count(*) FROM shared.dim_student
UNION ALL SELECT 'shared.dim_term', count(*) FROM shared.dim_term
ORDER BY shared_table;

SELECT * FROM shared.dim_college ORDER BY college_code;

SELECT
    count(*) FILTER (WHERE c.customer_type = 'STUDENT') AS total_student_customers,
    count(*) FILTER (WHERE c.customer_type = 'STUDENT' AND s.student_key IS NOT NULL) AS matched_in_dim_student,
    count(*) FILTER (WHERE c.customer_type = 'STUDENT' AND s.student_key IS NULL) AS unmatched_student_buyers
FROM mart.dim_customer c
LEFT JOIN shared.dim_student s
  ON s.student_id = c.student_id AND s.is_current = true;

-- Sample joined student buyers and the unmatched older-cohort student buyers (S2022xxx, S2023xxx)
SELECT c.customer_id, c.student_id, s.full_name, pr.program_code, col.college_code, s.year_level
FROM mart.dim_customer c
LEFT JOIN shared.dim_student s ON s.student_id = c.student_id AND s.is_current = true
LEFT JOIN shared.dim_program pr ON pr.program_key = s.program_key
LEFT JOIN shared.dim_college col ON col.college_key = pr.college_key
WHERE c.customer_type = 'STUDENT'
ORDER BY (s.student_key IS NULL) DESC, c.customer_id
LIMIT 10;
