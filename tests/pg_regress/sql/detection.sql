-- anon.detect() must report only columns of relations that can carry a
-- masking rule: ordinary tables ('r'), partitioned tables ('p'), views ('v'),
-- materialized views ('m') and foreign tables ('f').
-- Indexes ('i', 'I') and composite types ('c') cannot.
-- anon.detect() must scan every user schema. PostgreSQL reserves the
-- "pg_" prefix for system schemas, but LIKE treats "_" as "any character",
-- so an unescaped pattern also skips names such as pgsales and pg2024.

BEGIN;

CREATE EXTENSION anon;

SELECT anon.init();

CREATE SCHEMA detection;

-- ordinary table (relkind 'r'): reported
CREATE TABLE detection.customer (
  id int,
  firstname text,
  email text
);

-- btree index (relkind 'i'): not reported
CREATE INDEX customer_email_idx ON detection.customer (email);

-- composite type (relkind 'c'): not reported
CREATE TYPE detection.contact AS (
  firstname text,
  email text
);

-- view (relkind 'v'): reported
CREATE VIEW detection.customer_view AS
  SELECT id, firstname, email
  FROM detection.customer;

-- materialized view (relkind 'm'): reported
CREATE MATERIALIZED VIEW detection.customer_materialized_view AS
  SELECT id, firstname, email
  FROM detection.customer;

-- partitioned table (relkind 'p') and one partition (relkind 'r'): both reported
CREATE TABLE detection.customer_part (
  id int,
  firstname text,
  email text
) PARTITION BY RANGE (id);

CREATE TABLE detection.customer_part_p1
  PARTITION OF detection.customer_part
  FOR VALUES FROM (0) TO (100);

-- partitioned index (relkind 'I'): not reported.
-- PostgreSQL also builds an index on the partition (relkind 'i').
CREATE INDEX customer_part_email_idx ON detection.customer_part (email);

-- foreign table (relkind 'f'): reported
CREATE EXTENSION IF NOT EXISTS file_fdw;
CREATE SERVER files FOREIGN DATA WRAPPER file_fdw;
CREATE FOREIGN TABLE detection.remote_customer (
  id int,
  firstname text,
  email text)
SERVER files
OPTIONS (filename '/etc/passwd', format 'csv', delimiter ':');

SELECT table_name::text, column_name, identifiers_category
FROM anon.detect()
WHERE table_name::text LIKE 'detection.%'
ORDER BY 1, 2;
CREATE SCHEMA sales;
CREATE TABLE sales.customer (email text);

CREATE SCHEMA pgsales;
CREATE TABLE pgsales.customer (email text);

CREATE SCHEMA pg2024;
CREATE TABLE pg2024.customer (email text);

-- Temporary tables live in pg_temp_* and must stay out of the report.
CREATE TEMP TABLE customer (email text);

SELECT table_name, column_name, identifiers_category
FROM anon.detect('en_US')
ORDER BY table_name::text, column_name::text;

-- Schemas whose names really start with "pg_" are still skipped.
SELECT count(*) = 0
FROM anon.detect('en_US') AS d
JOIN pg_catalog.pg_class c ON c.oid = d.table_name
JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname LIKE 'pg\_%';

ROLLBACK;
