--
-- Benchmark: static masking with and without dropping the indexes
--
-- This is the `customer` table from static_masking.sql, scaled up and given a
-- few secondary indexes, masked with anon.static_masking.drop_indexes off then
-- on. Run with:
--
--   psql -f examples/static_masking_drop_indexes.sql
--

BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;
SELECT anon.init();

DROP TABLE IF EXISTS customer;
CREATE TABLE customer(
	id SERIAL PRIMARY KEY,
	full_name TEXT,
	birth DATE,
	employer TEXT,
	zipcode TEXT,
	fk_shop INTEGER
);

INSERT INTO customer(full_name, birth, employer, zipcode, fk_shop)
SELECT 'X Y', '1970-01-01', 'ACME', (i % 100000)::TEXT, i % 500
FROM generate_series(1, 1000000) AS i;

CREATE INDEX customer_full_name_idx ON customer(full_name);
CREATE INDEX customer_employer_idx  ON customer(employer);
CREATE INDEX customer_zipcode_idx   ON customer(zipcode);
CREATE INDEX customer_fk_shop_idx   ON customer(fk_shop);

SECURITY LABEL FOR anon ON COLUMN customer.full_name
IS 'MASKED WITH FUNCTION anon.dummy_name()';

SECURITY LABEL FOR anon ON COLUMN customer.employer
IS 'MASKED WITH FUNCTION anon.dummy_company_name()';

SECURITY LABEL FOR anon ON COLUMN customer.zipcode
IS 'MASKED WITH FUNCTION anon.dummy_zip_code()';

SECURITY LABEL FOR anon ON COLUMN customer.fk_shop
IS 'MASKED WITH VALUE 0';

SAVEPOINT before_masking;

\timing on

\echo 'Without dropping indexes:'
SET anon.static_masking.drop_indexes = off;
SELECT anon.anonymize_table('customer');
ROLLBACK TO before_masking;

\echo 'Dropping and rebuilding indexes:'
SET anon.static_masking.drop_indexes = on;
SELECT anon.anonymize_table('customer');
ROLLBACK TO before_masking;

\timing off

ROLLBACK;
