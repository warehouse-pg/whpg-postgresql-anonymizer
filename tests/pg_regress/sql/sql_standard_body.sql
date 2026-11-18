BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

-- Functions with text body
CREATE FUNCTION md5_with_text_body(text)
  RETURNS text LANGUAGE sql AS 'SELECT pg_catalog.md5($1)';
CREATE FUNCTION md5_with_function_standard_body(text)
  RETURNS text BEGIN ATOMIC SELECT pg_catalog.md5($1); END;

-- Functions with sql standard body
CREATE FUNCTION md5_with_text_body_sd(text)
  RETURNS text LANGUAGE sql SECURITY DEFINER
  AS 'SELECT pg_catalog.md5($1)';
CREATE FUNCTION md5_with_function_standard_body_sd(text)
  RETURNS text SECURITY DEFINER
  BEGIN ATOMIC SELECT pg_catalog.md5($1); END;

-- idem but in pg_temp
CREATE FUNCTION pg_temp.phone() RETURNS text
  RETURN (SELECT '0600000000');

-- text body with RESTRICTED function
CREATE FUNCTION owner_hash(text)
  RETURNS text LANGUAGE sql
  AS 'SELECT anon.hash($1)';

CREATE ROLE muser WITH LOGIN;
GRANT EXECUTE ON FUNCTION md5_with_text_body(text) TO muser;
GRANT EXECUTE ON FUNCTION md5_with_function_standard_body(text) TO muser;
GRANT EXECUTE ON FUNCTION pg_temp.phone() TO muser;
GRANT EXECUTE ON FUNCTION owner_hash(text) TO muser;

SET client_min_messages = NOTICE;
SET ROLE muser;

-- ---------------------------------------------------------------------------
-- Unmasked user (everything works)
-- ---------------------------------------------------------------------------
SELECT pg_catalog.round(1.222);
SELECT owner_hash('0609110911');
SELECT md5_with_text_body('1');
SELECT md5_with_text_body_sd('1');
SELECT md5_with_function_standard_body('1');
SELECT md5_with_function_standard_body_sd('1');
SELECT pg_temp.phone();

-- ---------------------------------------------------------------------------
-- Masked user, no transparent dynamic masking (everything works)
-- ---------------------------------------------------------------------------
RESET ROLE;
SET anon.transparent_dynamic_masking TO off;
SECURITY LABEL FOR anon ON ROLE muser IS 'MASKED';
SET ROLE muser;

SELECT pg_catalog.round(1.222);
SELECT owner_hash('0609110911');
SELECT md5_with_text_body('1');
SELECT md5_with_text_body_sd('1');
SELECT md5_with_function_standard_body('1');
SELECT md5_with_function_standard_body_sd('1');
SELECT pg_temp.phone();

-- ---------------------------------------------------------------------------
-- Masked user with transparent data masking (sql standard body fails)
-- ---------------------------------------------------------------------------
RESET ROLE;
SET anon.transparent_dynamic_masking TO on;
SET ROLE muser;

SAVEPOINT crash_prot;
SELECT pg_catalog.round(1.222);                -- works
SELECT md5_with_text_body('1');                -- works
SELECT md5_with_text_body_sd('1');             -- works
ROLLBACK TO crash_prot;
SELECT md5_with_function_standard_body('1');   -- fails
ROLLBACK TO crash_prot;
SELECT md5_with_function_standard_body_sd('1');-- fails
ROLLBACK TO crash_prot;
SELECT pg_temp.phone();                        -- fails
ROLLBACK TO crash_prot;
DO $$
  BEGIN
    SELECT owner_hash('0609110911');           -- fails because the inner function is resticted
  EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'Error: "%" (sqlstate: "%")', SQLERRM, SQLSTATE;
  END;
$$;
ROLLBACK TO crash_prot;

ROLLBACK;
