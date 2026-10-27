
\set QUIET on
SELECT 'CREATE ROLE postgres SUPERUSER'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'postgres')\gexec
\set QUIET off
