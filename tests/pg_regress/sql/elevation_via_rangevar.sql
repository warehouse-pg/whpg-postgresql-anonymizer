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

ROLLBACK;
