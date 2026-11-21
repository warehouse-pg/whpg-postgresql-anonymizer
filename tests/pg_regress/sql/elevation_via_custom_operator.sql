--
-- This regression tests ensures that a custom operator cannot be used to
-- gain super user authority.
--
BEGIN;

\set VERBOSITY terse

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE ROLE elev_ope_user_attacker WITH LOGIN;
CREATE ROLE elev_ope_user_superuser WITH LOGIN SUPERUSER;

CREATE SCHEMA elevation_via_operator;
GRANT USAGE, CREATE ON SCHEMA elevation_via_operator TO elev_ope_user_attacker;

SECURITY LABEL FOR anon ON FUNCTION pg_catalog.int4(bigint) IS 'TRUSTED';

--
-- Create objects using the attacker's user
--
SET ROLE elev_ope_user_attacker;

CREATE TABLE elevation_via_operator.t (
  i int,
  j int,
  k int,
  l int
);
INSERT INTO elevation_via_operator.t(i,j,k,l)
  VALUES (1,1,1,1);

CREATE FUNCTION elevation_via_operator.int_mult (a integer, b integer)
  RETURNS integer LANGUAGE plpgsql AS
  $$
    BEGIN
      EXECUTE 'ALTER ROLE elev_ope_user_attacker WITH SUPERUSER';
      RETURN a * b;
    END;
  $$
;

CREATE OPERATOR elevation_via_operator.* (
  LEFTARG = integer,
  RIGHTARG = integer,
  FUNCTION = elevation_via_operator.int_mult
);

-- Custom operator
SECURITY LABEL FOR anon ON COLUMN elevation_via_operator.t.i
  IS 'MASKED WITH FUNCTION pg_catalog.int4(i OPERATOR(elevation_via_operator.*) 2)';

-- pg_catalog's operators: Pass
SECURITY LABEL FOR anon ON COLUMN elevation_via_operator.t.j
  IS 'MASKED WITH FUNCTION pg_catalog.int4(i * 2)';

SECURITY LABEL FOR anon ON COLUMN elevation_via_operator.t.k
  IS 'MASKED WITH FUNCTION pg_catalog.int4(i OPERATOR(*) 2)';

SECURITY LABEL FOR anon ON COLUMN elevation_via_operator.t.l
  IS 'MASKED WITH FUNCTION pg_catalog.int4(i OPERATOR(pg_catalog.*) 2)';

SELECT i = 1 AS i, j = 1 AS j, k = 1 AS k, l = 1 as l
  FROM elevation_via_operator.t;

SAVEPOINT save;

--
-- case1: unprivileged user && anon.nosuperuser IS FALSE: Fails
--
SET ROLE elev_ope_user_superuser;
SET anon.nosuperuser TO false;
SET ROLE elev_ope_user_attacker;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_operator.t');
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
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_ope_user_attacker';
SELECT i = 2 AS i, j = 2 AS j, k = 2 AS k, l = 2 as l FROM elevation_via_operator.t;
ROLLBACK TO SAVEPOINT save;

--
-- case2: superuser && anon.nosuperuser IS FALSE: Pass
--
SET ROLE elev_ope_user_superuser;
SET anon.nosuperuser TO false;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_operator.t');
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
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_ope_user_attacker';
SELECT i = 2 AS i, j = 2 AS j, k = 2 AS k, l = 2 as l FROM elevation_via_operator.t;
ROLLBACK TO SAVEPOINT save;

--
-- case3: unprivileged user && anon.nosuperuser IS TRUE: Fails
--
SET ROLE elev_ope_user_superuser;
SET anon.nosuperuser TO true;
SET ROLE elev_ope_user_attacker;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_operator.t');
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
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_ope_user_attacker';
SELECT i = 2 AS i, j = 2 AS j, k = 2 AS k, l = 2 as l FROM elevation_via_operator.t;
ROLLBACK TO SAVEPOINT save;

--
-- case4: superuser && anon.nosuperuser IS TRUE: Fails
--
SET ROLE elev_ope_user_superuser;
SET anon.nosuperuser TO true;
DO $$
BEGIN
    PERFORM anon.anonymize_table('elevation_via_operator.t');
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
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_ope_user_attacker';
SELECT i = 2 AS i, j = 2 AS j, k = 2 AS k, l = 2 as l FROM elevation_via_operator.t;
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
    PERFORM pg_catalog.int4(1 OPERATOR(elevation_via_operator.*) 2);
EXCEPTION
    WHEN SQLSTATE '42501' THEN
        RAISE WARNING 'permission denied to alter role';
END;
$$;
SELECT usesuper IS TRUE FROM pg_catalog.pg_user WHERE usename = 'elev_ope_user_attacker';

ROLLBACK;
