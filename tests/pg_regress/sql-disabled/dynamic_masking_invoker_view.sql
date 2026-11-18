--
-- This test does not work on PG14
--
BEGIN;

CREATE EXTENSION anon;
SET anon.transparent_dynamic_masking TO true;

CREATE TABLE people (id int, ssn text);
INSERT INTO people VALUES (1, '123-45-6789');
SECURITY LABEL FOR anon ON COLUMN people.ssn IS 'MASKED WITH VALUE $$CONFIDENTIAL$$';

CREATE VIEW people_invoker WITH (security_invoker = true)
  AS SELECT id, ssn FROM people;

CREATE ROLE reader;
SECURITY LABEL FOR anon ON ROLE reader IS 'MASKED';
GRANT SELECT ON people, people_invoker TO reader;

SET ROLE reader;

SAVEPOINT init;

-- Accessing the table directly is ok
SELECT ssn = 'CONFIDENTIAL' FROM people WHERE id=1;

-- Fail
SELECT id, ssn FROM people_invoker;
ROLLBACK TO init;

RESET ROLE;

-- Normal users can still use invoker views
SELECT ssn = '123-45-6789' FROM people_invoker WHERE id=1;

ROLLBACK;
