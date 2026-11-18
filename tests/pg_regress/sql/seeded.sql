BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

SELECT anon.init();

INSERT INTO anon.first_name(val, locale)
VALUES
	('Jacques', 'fr_FR'),
	('Giacomo', 'it_IT'),
	('Jakob'  , 'de_DE');

SAVEPOINT start;

-- First Name
SELECT  anon.seeded_first_name(NULL::JSONB) IS NULL;

SELECT  anon.seeded_first_name('bob'::TEXT)
      = anon.seeded_first_name('bob'::VARCHAR);

SELECT  anon.seeded_first_name('bob'::TEXT,'en_US','123salt*!')
      = anon.seeded_first_name('bob'::VARCHAR,'en_US','123salt*!');

SELECT anon.seeded_first_name('42'::TEXT)
     = anon.seeded_first_name(42);

SELECT pg_typeof(anon.seeded_first_name(NULL::UUID)) = 'TEXT'::REGTYPE;


SELECT anon.seeded_first_name('x', 'fr_FR', 'a salt')           = 'Jacques';
SELECT anon.seeded_first_name('x', 'fr_FR', 'another salt')     = 'Jacques';
SELECT anon.seeded_first_name('x', 'it_IT', 'xifdjif')          = 'Giacomo';
SELECT anon.seeded_first_name('x', 'de_DE', 'z')                = 'Jakob';

SELECT anon.seeded_first_name('x', 'does_not_exist', 'z');
ROLLBACK TO start;

-- Last Name
SELECT  anon.seeded_last_name('bob'::TEXT,'en_US','x')
      = anon.seeded_last_name('bob'::TEXT,'en_US','x');

-- Email
SELECT  anon.seeded_email(NULL::INT) IS NULL;
SELECT  anon.seeded_email('bob'::TEXT,'en_US','x')
      = anon.seeded_email('bob'::TEXT,'en_US','x');

-- Address
SELECT  anon.seeded_address(NULL::BYTEA) IS NULL;
SELECT  anon.seeded_address('bob'::TEXT)
      = anon.seeded_address('bob'::TEXT);

-- City
SELECT  anon.seeded_city(NULL::INT) IS NULL;
SELECT  anon.seeded_city('bob'::TEXT)
      = anon.seeded_city('bob'::TEXT);

-- Country
SELECT  anon.seeded_country(NULL::CHAR) IS NULL;
SELECT  anon.seeded_country('bob'::TEXT)
      = anon.seeded_country('bob'::TEXT);

-- Company
SELECT  anon.seeded_company(NULL::POINT) IS NULL;
SELECT  anon.seeded_company('bob'::TEXT)
      = anon.seeded_company('bob'::TEXT);

-- IBAN
SELECT  anon.seeded_iban(NULL::XML) IS NULL;
SELECT  anon.seeded_iban('bob'::TEXT)
      = anon.seeded_iban('bob'::TEXT);

-- Postcode
SELECT  anon.seeded_postcode('bob'::TEXT)
      = anon.seeded_postcode('bob'::TEXT);

-- SIRET
SELECT  anon.seeded_siret('bob'::TEXT)
      = anon.seeded_siret('bob'::TEXT);

-- STREET NAME
SELECT  anon.seeded_street_name('bob'::TEXT)
      = anon.seeded_street_name('bob'::TEXT);

-- Use a predefined secret salt
SET anon.salt TO 'a_VeRy_SeCReT_SaLT';

SELECT anon.seeded_last_name('bob'::TEXT,'en_US') = anon.seeded_last_name('bob'::TEXT,'en_US','a_VeRy_SeCReT_SaLT');

ROLLBACK;
