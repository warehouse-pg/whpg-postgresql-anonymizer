-- anon.anonymize_schema_parallel() masks only the tables of the given schema,
-- even when a masked foreign key links them to tables in another schema.
-- It masks them from background workers, which are separate backends and do not
-- see objects created in an uncommitted transaction, so it cannot run inside a
-- transaction.

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE SCHEMA sch_a;
CREATE SCHEMA sch_b;

-- anon.nosuperuser is on by default, so the masking must run as a plain user
CREATE ROLE anonschema WITH LOGIN;
GRANT USAGE, CREATE ON SCHEMA sch_a TO anonschema;
GRANT USAGE, CREATE ON SCHEMA sch_b TO anonschema;

SET ROLE anonschema;

-- A masked table in another schema, referenced by a masked foreign key from
-- sch_a. get_related_tables() links the two, but the schema-bounded run must
-- still leave sch_b untouched.
CREATE TABLE sch_b.customer (id int PRIMARY KEY, name text);
INSERT INTO sch_b.customer SELECT g, 'name' || g FROM generate_series(1, 20) g;
SECURITY LABEL FOR anon ON COLUMN sch_b.customer.id   IS 'MASKED WITH VALUE 0';
SECURITY LABEL FOR anon ON COLUMN sch_b.customer.name IS 'MASKED WITH VALUE ''x''';

-- Two masked tables in sch_a, so both worker groups get one; orders carries a
-- foreign key to sch_b.customer (its referenced PK is masked above).
CREATE TABLE sch_a.customer (id int, name text);
INSERT INTO sch_a.customer SELECT g, 'name' || g FROM generate_series(1, 20) g;
SECURITY LABEL FOR anon ON COLUMN sch_a.customer.name IS 'MASKED WITH VALUE ''x''';

CREATE TABLE sch_a.orders (id int, customer_id int REFERENCES sch_b.customer(id), label text);
INSERT INTO sch_a.orders SELECT g, g, 'label' || g FROM generate_series(1, 20) g;
SECURITY LABEL FOR anon ON COLUMN sch_a.orders.label IS 'MASKED WITH VALUE ''y''';

SELECT anon.anonymize_schema_parallel('sch_a', 2);

SELECT count(*) FILTER (WHERE name = 'x') AS masked_a_customer FROM sch_a.customer;
SELECT count(*) FILTER (WHERE label = 'y') AS masked_a_orders FROM sch_a.orders;
-- sch_b is out of scope: neither its name nor its id must have been masked
SELECT count(*) FILTER (WHERE name = 'x') AS masked_b_customer FROM sch_b.customer;
SELECT count(*) FILTER (WHERE id = 0) AS masked_b_id FROM sch_b.customer;

RESET ROLE;

DROP SCHEMA sch_a CASCADE;
DROP SCHEMA sch_b CASCADE;
DROP ROLE anonschema;
DROP EXTENSION anon CASCADE;
