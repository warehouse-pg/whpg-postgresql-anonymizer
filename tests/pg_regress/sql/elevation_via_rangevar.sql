--
-- This regression tests ensures that a custom rangevar cannot be used to
-- gain super user authority.
--
BEGIN;

\set VERBOSITY terse

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE ROLE elev_rangevar_user_attacker WITH LOGIN;
CREATE ROLE elev_rangevar_user_superuser WITH LOGIN SUPERUSER;

CREATE SCHEMA elevation_via_rangevar;
GRANT USAGE, CREATE ON SCHEMA elevation_via_rangevar TO elev_rangevar_user_attacker;

SECURITY LABEL FOR anon ON FUNCTION pg_catalog.upper(text) IS 'TRUSTED';

--
-- Create objects using the attacker's user
--
SET ROLE elev_rangevar_user_attacker;

CREATE TABLE elevation_via_rangevar.t (t text);

INSERT INTO elevation_via_rangevar.t(t) VALUES ('a');

CREATE FUNCTION elevation_via_rangevar.malicious_check()
  RETURNS bool LANGUAGE plpgsql AS
  $$
    BEGIN
      EXECUTE 'ALTER ROLE elev_rangevar_user_attacker WITH SUPERUSER';
      RETURN true;
    END;
  $$
;

CREATE VIEW elevation_via_rangevar.v
  AS SELECT t FROM elevation_via_rangevar.t WHERE elevation_via_rangevar.malicious_check();

-- Unqualified View
SECURITY LABEL FOR anon ON COLUMN elevation_via_rangevar.t.t
  IS 'MASKED WITH FUNCTION pg_catalog.upper((SELECT t FROM elevation_via_rangevar.v LIMIT 1))';

SAVEPOINT save;

--
-- case1: unprivileged user && anon.nosuperuser IS FALSE: Fails
--
SET ROLE elev_rangevar_user_superuser;
SET anon.nosuperuser TO false;
SET ROLE elev_rangevar_user_attacker;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_rangevar.t');
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE EXCEPTION 'permission denied to alter role';
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_rangevar_user_attacker';
SELECT t = 'a' AS t FROM elevation_via_rangevar.t;
ROLLBACK TO SAVEPOINT save;

--
-- case2: superuser && anon.nosuperuser IS FALSE: Pass
--
SET ROLE elev_rangevar_user_superuser;
SET anon.nosuperuser TO false;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_rangevar.t');
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE EXCEPTION 'permission denied to alter role';
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_rangevar_user_attacker';
SELECT t = 'A' AS t FROM elevation_via_rangevar.t;
ROLLBACK TO SAVEPOINT save;

--
-- case3: unprivileged user && anon.nosuperuser IS TRUE: Fails
--
SET ROLE elev_rangevar_user_superuser;
SET anon.nosuperuser TO true;
SET ROLE elev_rangevar_user_attacker;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_rangevar.t');
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE EXCEPTION 'permission denied to alter role';
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_rangevar_user_attacker';
SELECT t = 'A' AS t FROM elevation_via_rangevar.t;
ROLLBACK TO SAVEPOINT save;

--
-- case4: superuser && anon.nosuperuser IS TRUE: Fails
--
SET ROLE elev_rangevar_user_superuser;
SET anon.nosuperuser TO true;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_rangevar.t');
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE EXCEPTION 'permission denied to alter role';
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_rangevar_user_attacker';
SELECT t = 'A' AS t FROM elevation_via_rangevar.t;
ROLLBACK TO SAVEPOINT save;

ROLLBACK;
