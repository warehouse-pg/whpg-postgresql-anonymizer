-- This test cannot be run in a single transaction: anon.anonymize_database_parallel()
-- masks the tables from background workers, which are separate backends and do
-- not see objects created in an uncommitted transaction.
--
-- A materialized view cannot be masked in place. anon.anonymize_database_parallel()
-- must reject it up front and name it, rather than launch a worker that would
-- abort and leave the data in cleartext behind a successful-looking result (#668).

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

\set VERBOSITY terse

-- A masked materialized view is refused before any worker is launched, so the
-- plain table is left untouched (nothing ran).
CREATE TABLE pmm_plain (id int, val text);
INSERT INTO pmm_plain SELECT g, 'p' || g FROM generate_series(1, 20) g;
SECURITY LABEL FOR anon ON COLUMN pmm_plain.val IS 'MASKED WITH VALUE ''x''';

CREATE MATERIALIZED VIEW pmm_matview AS SELECT 1 AS id, 'secret'::text AS val;
SECURITY LABEL FOR anon ON COLUMN pmm_matview.val IS 'MASKED WITH VALUE ''x''';

SELECT anon.anonymize_database_parallel(2);
SELECT count(*) FILTER (WHERE val = 'x') AS masked_plain FROM pmm_plain;

DROP MATERIALIZED VIEW pmm_matview;

-- With only plain tables the parallel masking runs and returns true.
CREATE TABLE pmm_other (id int, val text);
INSERT INTO pmm_other SELECT g, 'o' || g FROM generate_series(1, 20) g;
SECURITY LABEL FOR anon ON COLUMN pmm_other.val IS 'MASKED WITH VALUE ''x''';

SELECT anon.anonymize_database_parallel(2);
SELECT count(*) FILTER (WHERE val = 'x') AS masked_plain FROM pmm_plain;
SELECT count(*) FILTER (WHERE val = 'x') AS masked_other FROM pmm_other;

DROP TABLE pmm_plain;
DROP TABLE pmm_other;
DROP EXTENSION anon CASCADE;
