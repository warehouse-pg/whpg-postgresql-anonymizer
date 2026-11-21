BEGIN;

CREATE EXTENSION anon CASCADE;

SELECT anon.init();

CREATE ROLE ternary WITH LOGIN;
GRANT USAGE, CREATE ON SCHEMA public TO ternary;
GRANT SELECT ON TABLE anon.first_name TO ternary;

SET ROLE ternary;

SELECT anon.ternary(true,'a'::TEXT,'b'::TEXT) = 'a';
SELECT anon.ternary(true,0,100) = 0;
SELECT anon.ternary(false,0,100) = 100;
SELECT anon.ternary(NULL,0,100) = 100;

CREATE TABLE account (
  id SERIAL,
  login TEXT,
  password TEXT,
  name TEXT
);

INSERT INTO account
VALUES
  ( 1, 'admin', 'not_a_real_password', NULL),
  ( 26879, 'alice', 'alice123', 'Alice')
;

--
-- For practical reason, the admin user should be able to log in the
-- test database. Given that application users laways have an higher id, we
-- can limit the anonymization of the password to a certain category of users.
--
SECURITY LABEL FOR anon ON COLUMN account.password
  IS 'MASKED WITH FUNCTION anon.ternary( id > 1000, NULL::TEXT, password)';

SECURITY LABEL FOR anon ON COLUMN account.name
  IS 'MASKED WITH FUNCTION anon.ternary(name IS NULL, name, anon.fake_first_name())';

-- WHPG: anon.fake_first_name() reads a table, which a segment cannot do, so this
-- fails here. Keep the failure as recorded behaviour and run the same logic
-- again with a generator that reads no table.
SAVEPOINT fake;

SELECT anon.anonymize_database();

ROLLBACK TO SAVEPOINT fake;

SECURITY LABEL FOR anon ON COLUMN account.name
  IS 'MASKED WITH FUNCTION anon.ternary(name IS NULL, name, anon.dummy_first_name())';

SELECT anon.anonymize_database();

SELECT password = 'not_a_real_password' FROM account WHERE id = 1;

SELECT name IS NULL FROM account WHERE id = 1;

SELECT password IS NULL FROM account WHERE id = 26879;

SELECT name != 'Alice' FROM account WHERE id = 26879;

ROLLBACK;
