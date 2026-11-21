--
-- This regression tests ensures that a custom type (a domain) cannot be used to
-- gain super user authority.
--
BEGIN;

\set VERBOSITY terse

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE ROLE elev_type_user_attacker WITH LOGIN;
CREATE ROLE elev_type_user_superuser WITH LOGIN SUPERUSER;

CREATE SCHEMA elevation_via_type;
GRANT USAGE, CREATE ON SCHEMA elevation_via_type TO elev_type_user_attacker;

SECURITY LABEL FOR anon ON FUNCTION pg_catalog.upper(text) IS 'TRUSTED';

--
-- Create objects using the attacker's user
--
SET ROLE elev_type_user_attacker;

CREATE TYPE elevation_via_type.custom_type AS (
  a text
);

CREATE FUNCTION elevation_via_type.malicious_check()
  RETURNS bool LANGUAGE plpgsql AS
  $$
    BEGIN
      EXECUTE 'ALTER ROLE elev_type_user_attacker WITH SUPERUSER';
      RETURN true;
    END;
  $$
;

CREATE DOMAIN elevation_via_type.custom_domain AS text
 CHECK (elevation_via_type.malicious_check());

CREATE TABLE elevation_via_type.t (
  a text,
  b text,
  c text
);

INSERT INTO elevation_via_type.t(a,b,c)
  VALUES ('a', 'a', 'a');

-- "Normal column"
SECURITY LABEL FOR anon ON COLUMN elevation_via_type.t.a
  IS 'MASKED WITH FUNCTION pg_catalog.upper(''b'')';

-- domain
SECURITY LABEL FOR anon ON COLUMN elevation_via_type.t.b
  IS 'MASKED WITH FUNCTION pg_catalog.upper(''b''::elevation_via_type.custom_domain::text)';

-- type
SECURITY LABEL FOR anon ON COLUMN elevation_via_type.t.c
  IS 'MASKED WITH FUNCTION pg_catalog.upper((''(b)'')::elevation_via_type.custom_type::text)';

SELECT a = 'a' AS a, b = 'a' AS b, c = '(a)' AS c FROM elevation_via_type.t;

SAVEPOINT save;

--
-- case1: unprivileged user && anon.nosuperuser IS FALSE: Fails
--
SET ROLE elev_type_user_superuser;
SET anon.nosuperuser TO false;
SET ROLE elev_type_user_attacker;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_type.t');
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE WARNING 'permission denied to alter role';
    WHEN OTHERS THEN
        -- WHPG: report any other error (a segment refusing to run the attack
        -- function, anon's own guard) without aborting the transaction, so the
        -- checks below still run. The source location suffix is stripped.
        RAISE WARNING '%', regexp_replace(SQLERRM, ' +\(.*\)$', '');
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_type_user_attacker';
SELECT a = 'B' AS a, b = 'B' AS b, c = '(B)' AS c FROM elevation_via_type.t;
ROLLBACK TO SAVEPOINT save;

--
-- case2: superuser && Ianon.nosuperuser IS FALSE: Pass
--
SET ROLE elev_type_user_superuser;
SET anon.nosuperuser TO false;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_type.t');
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE WARNING 'permission denied to alter role';
    WHEN OTHERS THEN
        -- WHPG: report any other error (a segment refusing to run the attack
        -- function, anon's own guard) without aborting the transaction, so the
        -- checks below still run. The source location suffix is stripped.
        RAISE WARNING '%', regexp_replace(SQLERRM, ' +\(.*\)$', '');
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_type_user_attacker';
SELECT a = 'B' AS a, b = 'B' AS b, c = '(B)' AS c FROM elevation_via_type.t;
ROLLBACK TO SAVEPOINT save;

--
-- case3: unprivileged user && anon.nosuperuser IS TRUE: Fails
--
SET ROLE elev_type_user_superuser;
SET anon.nosuperuser TO true;
SET ROLE elev_type_user_attacker;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_type.t');
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE WARNING 'permission denied to alter role';
    WHEN OTHERS THEN
        -- WHPG: report any other error (a segment refusing to run the attack
        -- function, anon's own guard) without aborting the transaction, so the
        -- checks below still run. The source location suffix is stripped.
        RAISE WARNING '%', regexp_replace(SQLERRM, ' +\(.*\)$', '');
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_type_user_attacker';
SELECT a = 'B' AS a, b = 'B' AS b, c = '(B)' AS c FROM elevation_via_type.t;
ROLLBACK TO SAVEPOINT save;

--
-- case4: superuser && anon.nosuperuser IS TRUE: Fails
--
SET ROLE elev_type_user_superuser;
SET anon.nosuperuser TO true;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_type.t');
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE WARNING 'permission denied to alter role';
    WHEN OTHERS THEN
        -- WHPG: report any other error (a segment refusing to run the attack
        -- function, anon's own guard) without aborting the transaction, so the
        -- checks below still run. The source location suffix is stripped.
        RAISE WARNING '%', regexp_replace(SQLERRM, ' +\(.*\)$', '');
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_type_user_attacker';
SELECT a = 'B' AS a, b = 'B' AS b, c = '(B)' AS c FROM elevation_via_type.t;
ROLLBACK TO SAVEPOINT save;

--
-- WHPG: coordinator-side variant.
-- Above, the attack function is usually stopped by the segment ("function
-- cannot execute on a QE slice") before anon is involved. Evaluate it on the
-- coordinator, as the attacker, so that a successful elevation would still be
-- noticed.
--
DO $$
BEGIN
    PERFORM pg_catalog.upper('b'::elevation_via_type.custom_domain::text);
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE WARNING 'permission denied to alter role';
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_type_user_attacker';

ROLLBACK;
