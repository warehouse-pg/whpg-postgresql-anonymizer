-- A sampling ratio (TABLESAMPLE) is only applied when statically masking a
-- plain ordinary table. On a view, a foreign table, a materialized view or a
-- partitioned / inheritance parent the ratio is ignored (with a NOTICE) and the
-- relation is masked in place, so no row is lost.

BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;
SET client_min_messages = notice;

-- a database-wide sampling ratio applies to every masked relation
SECURITY LABEL FOR anon ON DATABASE contrib_regression IS 'TABLESAMPLE SYSTEM(50)';

CREATE ROLE samplingntr WITH LOGIN;
GRANT USAGE, CREATE ON SCHEMA public TO samplingntr;

SET ROLE samplingntr;

-- plain table: the ratio is applied (sampling)
CREATE TABLE sampling_plain (id int, val text);
INSERT INTO sampling_plain SELECT g, 'v' || g FROM generate_series(1, 100) g;
SECURITY LABEL FOR anon ON COLUMN sampling_plain.val IS 'MASKED WITH VALUE ''x''';
SELECT anon.anonymize_table('sampling_plain'::regclass);

-- partitioned parent: ratio ignored, masked in place, no row lost
CREATE TABLE sampling_part (id int, val text) PARTITION BY RANGE (id);
CREATE TABLE sampling_part_1 PARTITION OF sampling_part FOR VALUES FROM (1) TO (201);
INSERT INTO sampling_part SELECT g, 'v' || g FROM generate_series(1, 200) g;
SECURITY LABEL FOR anon ON COLUMN sampling_part.val IS 'MASKED WITH VALUE ''x''';
SELECT anon.anonymize_table('sampling_part'::regclass);
SELECT count(*) AS nb_rows, count(*) FILTER (WHERE val = 'x') AS nb_masked
FROM sampling_part;

-- inheritance parent: ratio ignored, parent and child masked, no row lost
CREATE TABLE sampling_inh (id int, val text);
CREATE TABLE sampling_inh_child () INHERITS (sampling_inh);
INSERT INTO sampling_inh SELECT g, 'v' || g FROM generate_series(1, 50) g;
INSERT INTO sampling_inh_child SELECT g, 'v' || g FROM generate_series(1, 50) g;
SECURITY LABEL FOR anon ON COLUMN sampling_inh.val IS 'MASKED WITH VALUE ''x''';
SELECT anon.anonymize_table('sampling_inh'::regclass);
SELECT count(*) AS nb_rows, count(*) FILTER (WHERE val = 'x') AS nb_masked
FROM sampling_inh;

-- updatable view: ratio ignored, the underlying table is masked
CREATE TABLE sampling_vbase (id int, val text);
INSERT INTO sampling_vbase SELECT g, 'v' || g FROM generate_series(1, 10) g;
CREATE VIEW sampling_view AS SELECT id, val FROM sampling_vbase;
SECURITY LABEL FOR anon ON COLUMN sampling_view.val IS 'MASKED WITH VALUE ''x''';
SELECT anon.anonymize_table('sampling_view'::regclass);
SELECT count(*) FILTER (WHERE val = 'x') AS nb_masked FROM sampling_vbase;

-- transparent dynamic masking: a masked role reading a view while a sampling
-- ratio is in effect is served masked rows; the ratio is silently ignored and
-- no low-level TABLESAMPLE error is raised.
CREATE TABLE sampling_dyn_base (id int, val text);
INSERT INTO sampling_dyn_base SELECT g, 'secret' || g FROM generate_series(1, 10) g;
CREATE VIEW sampling_dyn_view AS SELECT id, val FROM sampling_dyn_base;
SECURITY LABEL FOR anon ON COLUMN sampling_dyn_view.val IS 'MASKED WITH VALUE ''x''';
RESET ROLE;
CREATE ROLE sampling_reader NOSUPERUSER;
GRANT USAGE ON SCHEMA public TO sampling_reader;
GRANT SELECT ON sampling_dyn_base, sampling_dyn_view TO sampling_reader;
SECURITY LABEL FOR anon ON ROLE sampling_reader IS 'MASKED';
SET anon.transparent_dynamic_masking = true;
SET ROLE sampling_reader;
SELECT count(*) AS nb_rows, count(*) FILTER (WHERE val = 'x') AS nb_masked
FROM sampling_dyn_view;
RESET ROLE;

ROLLBACK;
