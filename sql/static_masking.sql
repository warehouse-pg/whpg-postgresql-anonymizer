
--
-- Wait for PGRX 0.12 rc to remove this function
--

SET search_path='';

-- Walk through all tables with a masked column and execute anonymize_table on them
CREATE OR REPLACE FUNCTION anon.anonymize_database(policy TEXT DEFAULT 'anon')
RETURNS BOOLEAN AS
$$
  SELECT pg_catalog.bool_or(anon.anonymize_table(t.regclass,policy))
  FROM (
      SELECT DISTINCT objoid as regclass
      FROM pg_catalog.pg_seclabel sl
      JOIN pg_catalog.pg_class c ON c.oid = sl.objoid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
      WHERE sl.provider = quote_ident(policy)
      AND sl.classoid='pg_class'::REGCLASS::OID
      -- restrict to tables, partitions, fdw
      AND c.relkind IN ('r', 'p', 'f')
      AND n.nspname NOT IN ('pg_catalog', 'information_schema')
      AND n.nspname NOT LIKE 'pg\_toast%'
      AND n.nspname NOT LIKE 'pg\_temp\_%'
  ) as t;
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL UNSAFE -- because of UPDATE
  SECURITY INVOKER
;

SECURITY LABEL FOR anon ON FUNCTION anon.anonymize_database IS 'UNTRUSTED';

-- Same as anonymize_database(), but restricted to the tables of one schema
CREATE OR REPLACE FUNCTION anon.anonymize_schema(schemaname TEXT, policy TEXT DEFAULT 'anon')
RETURNS BOOLEAN AS
$$
  SELECT pg_catalog.bool_or(anon.anonymize_table(t.regclass,policy))
  FROM (
      SELECT DISTINCT s.objoid as regclass
      FROM pg_catalog.pg_seclabel s
      JOIN pg_catalog.pg_class c ON c.oid = s.objoid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
      WHERE s.provider = quote_ident(policy)
      AND s.classoid='pg_class'::REGCLASS::OID
      AND n.nspname = schemaname
      -- restrict to tables, partitions, fdw
      AND c.relkind IN ('r', 'p', 'f')
  ) as t;
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL UNSAFE -- because of UPDATE
  SECURITY INVOKER
;

SECURITY LABEL FOR anon ON FUNCTION anon.anonymize_schema IS 'UNTRUSTED';

RESET search_path;
