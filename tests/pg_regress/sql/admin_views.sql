BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE ROLE user_test_admin_views WITH LOGIN;

CREATE SCHEMA test_admin_views;
GRANT USAGE, CREATE ON SCHEMA test_admin_views TO user_test_admin_views;

CREATE TABLE test_admin_views.t (
  i int,
  j int,
  k int,
  l int,
  m int NOT NULL
);

-- Provider anon
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.floor(numeric) IS 'TRUSTED';

SECURITY LABEL FOR anon ON COLUMN test_admin_views.t.i
  IS 'MASKED WITH VALUE 22';

SECURITY LABEL FOR anon ON COLUMN test_admin_views.t.j
  IS 'MASKED WITH FUNCTION pg_catalog.floor(i/3)';

SECURITY LABEL FOR anon ON COLUMN test_admin_views.t.k
  IS 'NOT MASKED';

SECURITY LABEL FOR anon ON SCHEMA test_admin_views IS 'TRUSTED';

SECURITY LABEL FOR anon ON ROLE user_test_admin_views IS 'MASKED';

-- Provider impexp
SECURITY LABEL FOR impexp ON COLUMN test_admin_views.t.i
  IS 'MASKED WITH VALUE 44';

SECURITY LABEL FOR impexp ON COLUMN test_admin_views.t.j
  IS 'MASKED WITH FUNCTION pg_catalog.floor(i/2)';

SECURITY LABEL FOR impexp ON COLUMN test_admin_views.t.l
  IS 'NOT MASKED';

-- Liste des objets utilisateurs
SELECT * FROM anon.user_rules ORDER BY 1,2,3;

-- Liste des objets utilisateurs when using privacu by default
SET anon.privacy_by_default TO true;
SELECT *
  FROM anon.user_rules
 WHERE provider IN ('anon', 'impexp')
 ORDER BY 1,2,3;

ROLLBACK;
