BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE ROLE the_analyzer;
GRANT USAGE, CREATE ON SCHEMA public TO the_analyzer;

SET ROLE the_analyzer;

CREATE TABLE test (t text);
ALTER TABLE test SET (autovacuum_enabled = off);
INSERT INTO test SELECT x%3 FROM generate_series(1,100) AS F(x);
ANALYZE test;

SELECT most_common_vals
 FROM pg_stats
WHERE schemaname = 'public'
 AND  tablename = 'test'
 AND  attname = 't' \gx

SECURITY LABEL FOR ANON ON COLUMN test.t
 IS 'MASKED WITH VALUE 999';

SELECT anon.anonymize_table('public.test');

SELECT most_common_vals
 FROM pg_stats
WHERE schemaname = 'public'
 AND  tablename = 'test'
 AND  attname = 't' \gx

ROLLBACK;
