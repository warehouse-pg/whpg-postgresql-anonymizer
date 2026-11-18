--
-- This regression tests ensures that the anon.nosuperuser guc
-- is enforced in static and dynamic masking.
--
\set VERBOSITY terse

-- WHPG: the roles are created (and dropped) outside of the test transaction.
-- With the Postgres planner (optimizer=off) the segments cannot see a role
-- created earlier in the same open transaction, so SET ROLE would fail there.
CREATE ROLE user_attacker WITH LOGIN;
CREATE ROLE user_lambda WITH LOGIN;
CREATE ROLE user_superuser WITH LOGIN SUPERUSER;

BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE SCHEMA no_superuser;
GRANT USAGE, CREATE ON SCHEMA no_superuser TO user_lambda;
GRANT USAGE, CREATE ON SCHEMA no_superuser TO user_attacker;

SECURITY LABEL FOR anon ON FUNCTION pg_catalog.upper(text) IS 'TRUSTED';
SECURITY LABEL FOR anon ON ROLE user_lambda IS 'MASKED';
SECURITY LABEL FOR anon ON ROLE user_attacker IS 'MASKED';
SECURITY LABEL FOR anon ON ROLE user_superuser IS 'MASKED';

--
-- Create objects using the lambda user
--
SET ROLE user_lambda;

-- a table user_attacker doesn't have access to
-- in this tests it represents anything the attacker doesn't already have
-- access to
CREATE TABLE no_superuser.t_ko (t text);
INSERT INTO no_superuser.t_ko(t) VALUES ('a');

SECURITY LABEL FOR anon ON COLUMN no_superuser.t_ko.t
  IS 'MASKED WITH FUNCTION pg_catalog.upper(no_superuser.t_ko.t)';

--
-- Create objects using the attacker's user
--
SET ROLE user_attacker;

-- a table user_attacker has access to
CREATE TABLE no_superuser.t_ok(t text);
INSERT INTO no_superuser.t_ok(t) VALUES ('a');

SECURITY LABEL FOR anon ON COLUMN no_superuser.t_ok.t
  IS 'MASKED WITH FUNCTION pg_catalog.upper(no_superuser.t_ok.t)';

--
-- case1: unprivileged user && anon.nosuperuser IS FALSE
--
SET ROLE user_superuser;
SET anon.transparent_dynamic_masking TO false;
SET anon.nosuperuser TO false;
SET ROLE user_attacker;
SAVEPOINT case1;

--- Pass
SELECT anon.anonymize_table('no_superuser.t_ok');
ROLLBACK TO SAVEPOINT case1;
--- Fails
SELECT anon.anonymize_table('no_superuser.t_ko');
ROLLBACK TO SAVEPOINT case1;

SET ROLE user_superuser;
SET anon.transparent_dynamic_masking TO true;
SET ROLE user_attacker;
SAVEPOINT case1;

--- Pass
SELECT t = 'A' AS t FROM no_superuser.t_ok;
ROLLBACK TO SAVEPOINT case1;
--- Fails
SELECT t = 'A' AS t FROM no_superuser.t_ko;
ROLLBACK TO SAVEPOINT case1;

--
-- case2: superuser && anon.nosuperuser IS FALSE
--
SET ROLE user_superuser;
SET anon.transparent_dynamic_masking TO false;
SET anon.nosuperuser TO false;

SAVEPOINT case2;
--- Pass
SELECT anon.anonymize_table('no_superuser.t_ok');
ROLLBACK TO SAVEPOINT case2;
--- Pass
SELECT anon.anonymize_table('no_superuser.t_ko');
ROLLBACK TO SAVEPOINT case2;

SET anon.transparent_dynamic_masking TO true;
SAVEPOINT case2;

--- Pass
SELECT t = 'A' AS t FROM no_superuser.t_ok;
ROLLBACK TO SAVEPOINT case2;
--- Pass
SELECT t = 'A' AS t FROM no_superuser.t_ko;
ROLLBACK TO SAVEPOINT case2;

--
-- case3: unprivileged user && anon.nosuperuser IS TRUE
--
SET ROLE user_superuser;
SET anon.transparent_dynamic_masking TO false;
SET anon.nosuperuser TO true;
SET ROLE user_attacker;
SAVEPOINT case3;

--- Pass
SELECT anon.anonymize_table('no_superuser.t_ok');
ROLLBACK TO SAVEPOINT case3;
--- Fails
SELECT anon.anonymize_table('no_superuser.t_ko');
ROLLBACK TO SAVEPOINT case3;

SET ROLE user_superuser;
SET anon.transparent_dynamic_masking TO true;
SET ROLE user_attacker;
SAVEPOINT case3;

--- Pass
SELECT t = 'A' AS t FROM no_superuser.t_ok;
ROLLBACK TO SAVEPOINT case3;
--- Fails
SELECT t = 'A' AS t FROM no_superuser.t_ko;
ROLLBACK TO SAVEPOINT case3;

--
-- case4: superuser && anon.nosuperuser IS TRUE
--
SET ROLE user_superuser;
SET anon.transparent_dynamic_masking TO false;
SET anon.nosuperuser TO true;
SAVEPOINT case4;

--- Fails
SELECT anon.anonymize_table('no_superuser.t_ok');
ROLLBACK TO SAVEPOINT case4;
--- Fails
SELECT anon.anonymize_table('no_superuser.t_ko');
ROLLBACK TO SAVEPOINT case4;

SET anon.transparent_dynamic_masking TO true;
SAVEPOINT case4;

--- Fails
SELECT t = 'A' AS t FROM no_superuser.t_ok;
ROLLBACK TO SAVEPOINT case4;
--- Fails
SELECT t = 'A' AS t FROM no_superuser.t_ko;
ROLLBACK TO SAVEPOINT case4;

ROLLBACK;

DROP ROLE user_attacker;
DROP ROLE user_lambda;
DROP ROLE user_superuser;
