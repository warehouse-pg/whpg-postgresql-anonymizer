BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

--
-- CREATE an owner and objects with it
--
CREATE ROLE the_creator;
GRANT USAGE, CREATE ON SCHEMA public TO the_creator;
SET ROLE the_creator;

CREATE TABLE hundred AS
SELECT generate_series(1,100) AS h;

RESET ROLE;

--
-- Set SECURITY LABELS
--
SAVEPOINT before_error_invalid_label;
  SECURITY LABEL FOR anon ON TABLE hundred IS 'INVALID LABEL';
ROLLBACK TO before_error_invalid_label;

SAVEPOINT before_error_invalid_label2;
  SECURITY LABEL FOR anon ON DATABASE contrib_regression IS 'INVALID LABEL';
ROLLBACK TO before_error_invalid_label2;

SAVEPOINT before_sql_injection;
  SECURITY LABEL FOR anon ON TABLE hundred
  IS 'TABLESAMPLE BERNOULLI (33); CREATE ROLE bob SUPERUSER;';
ROLLBACK TO before_sql_injection;

SECURITY LABEL FOR anon ON TABLE hundred
IS 'TABLESAMPLE SYSTEM(33)';

SECURITY LABEL FOR anon ON TABLE hundred IS NULL;

SECURITY LABEL FOR anon ON DATABASE contrib_regression
IS 'TABLESAMPLE BERNOULLI(50)';


SECURITY LABEL FOR anon ON COLUMN hundred.h
IS 'MASKED WITH VALUE 0';

SELECT count(*) = 100 FROM hundred;

--
-- Transparent Dynamic Masking
--
CREATE ROLE jimmy LOGIN;
SECURITY LABEL FOR anon ON ROLE jimmy IS 'MASKED';

GRANT USAGE ON SCHEMA public TO jimmy;
GRANT ALL ON ALL TABLES IN SCHEMA public TO jimmy;

SET ROLE jimmy;
SELECT count(*) = 100 FROM hundred;
RESET ROLE;

SET anon.transparent_dynamic_masking TO true;

SET ROLE jimmy;
SELECT count(*) < 100 FROM hundred;
RESET ROLE;

SET anon.transparent_dynamic_masking TO false;

--
-- Static Masking
--

-- Use the_creator since the owner can ANALYZE without warnings
SET ROLE the_creator;
SET LOCAL client_min_messages = notice;

-- This should raise a notice
SELECT anon.anonymize_column('hundred','h');

SET client_min_messages = error;
SET ROLE jimmy;
-- The sampling rule is ignored, the table is NOT sampled
SELECT count(*) = 100 FROM hundred;

SAVEPOINT before_anonymize_database;
SELECT anon.anonymize_database();
SELECT count(*) < 100 FROM hundred;
ROLLBACK TO before_anonymize_database;

SAVEPOINT before_anonymize_table;
SELECT anon.anonymize_table('hundred');
SELECT count(*) < 100 FROM hundred;
ROLLBACK TO before_anonymize_table;

RESET ROLE;
SECURITY LABEL FOR anon ON DATABASE contrib_regression IS NULL;

ROLLBACK;
