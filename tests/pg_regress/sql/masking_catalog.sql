BEGIN;

SET client_min_messages TO info;

CREATE EXTENSION IF NOT EXISTS anon;

SET anon.salt TO 'secret';

SET anon.transparent_dynamic_masking TO true;

CREATE ROLE jimmy LOGIN;
SECURITY LABEL FOR anon ON ROLE jimmy IS 'MASKED';

SET ROLE jimmy;

SAVEPOINT start;

-- FAIL : ERROR:  42501
\set VERBOSITY sqlstate
SHOW anon.salt;
\set VERBOSITY default
ROLLBACK TO start;

SELECT setconfig::TEXT LIKE '%anon\.%' IS FALSE
FROM pg_catalog.pg_db_role_setting
WHERE setdatabase = (
  SELECT oid
  FROM pg_database
  WHERE datname = current_database()
);

RESET ROLE;

-- even a superuser cannot modify the mask on the setconfig column
SECURITY LABEL FOR anon on column pg_catalog.pg_db_role_setting.setconfig
  IS 'MASKED WITH VALUE setconfig';

ROLLBACK;
