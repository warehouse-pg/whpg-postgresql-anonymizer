-- No wrapping transaction: with the Postgres planner (optimizer=off) a segment
-- reader gang cannot see a role created earlier in the same open transaction,
-- so SET ROLE would fail. The objects are dropped explicitly at the end.
CREATE EXTENSION anon;
SELECT anon.init();
SELECT extversion = '3.3.2' AS version_ok FROM pg_extension WHERE extname = 'anon';
CREATE ROLE whpg_anon_owner;
CREATE ROLE whpg_anon_reader;
CREATE SCHEMA whpg_anon_test AUTHORIZATION whpg_anon_owner;
SET ROLE whpg_anon_owner;
CREATE TABLE whpg_anon_test.people (id integer, secret text) DISTRIBUTED BY (id);
INSERT INTO whpg_anon_test.people SELECT n, 'original' FROM generate_series(1, 1000) n;
SECURITY LABEL FOR anon ON COLUMN whpg_anon_test.people.secret IS 'MASKED WITH VALUE $$CONFIDENTIAL$$';
GRANT USAGE ON SCHEMA whpg_anon_test TO whpg_anon_reader;
GRANT SELECT ON whpg_anon_test.people TO whpg_anon_reader;
RESET ROLE;
SECURITY LABEL FOR anon ON ROLE whpg_anon_reader IS 'MASKED';
SELECT count(DISTINCT gp_segment_id) > 1 AS spans_segments FROM whpg_anon_test.people;
SET anon.transparent_dynamic_masking TO true;
SET ROLE whpg_anon_reader;
SELECT count(*) = 1000 AND bool_and(secret = 'CONFIDENTIAL') AS dynamic_masking FROM whpg_anon_test.people;
RESET ROLE;
SELECT bool_and(secret = 'original') AS original_preserved FROM whpg_anon_test.people;
SET ROLE whpg_anon_owner;
SELECT anon.anonymize_table('whpg_anon_test.people');
SELECT count(*) = 1000 AND bool_and(secret = 'CONFIDENTIAL') AS static_masking FROM whpg_anon_test.people;
RESET ROLE;
DROP SCHEMA whpg_anon_test CASCADE;
DROP ROLE whpg_anon_owner;
DROP ROLE whpg_anon_reader;
DROP EXTENSION anon CASCADE;
