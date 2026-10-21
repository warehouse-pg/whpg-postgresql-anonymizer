-- anon.detect() must report only columns of relations that can carry a
-- masking rule: ordinary tables ('r'), partitioned tables ('p'), views ('v'),
-- materialized views ('m') and foreign tables ('f').
-- Indexes ('i', 'I') and composite types ('c') cannot.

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

ROLLBACK;
