BEGIN;

CREATE EXTENSION IF NOT EXISTS anon;
SET anon.transparent_dynamic_masking TO true;

CREATE TABLE people (id int, ssn text, phone text);
INSERT INTO people VALUES (1, '123-45-6789', '555-0100');
SECURITY LABEL FOR anon ON COLUMN people.ssn IS 'MASKED WITH VALUE $$CONFIDENTIAL$$';

CREATE ROLE reader;
SECURITY LABEL FOR anon ON ROLE reader IS 'MASKED';
CREATE ROLE other;
GRANT SELECT ON people TO reader, other;

CREATE FUNCTION people_ssn() RETURNS SETOF text
LANGUAGE plpgsql AS $$ BEGIN RETURN QUERY SELECT ssn FROM people; END $$;

-- A statement prepared by another role, executed by the masked role
PREPARE by_owner AS SELECT ssn FROM people;
EXECUTE by_owner;           -- 123-45-6789
SET ROLE reader;
EXECUTE by_owner;           -- CONFIDENTIAL
SELECT ssn FROM people;     -- CONFIDENTIAL
RESET ROLE;

-- A PL/pgSQL function called by another role first
SELECT people_ssn();        -- 123-45-6789
SET ROLE reader;
SELECT people_ssn();        -- CONFIDENTIAL
RESET ROLE;

-- A rule declared after the statement was prepared
SET ROLE reader;
PREPARE by_reader AS SELECT phone FROM people;
EXECUTE by_reader;          -- 555-0100
RESET ROLE;
SECURITY LABEL FOR anon ON COLUMN people.phone IS 'MASKED WITH VALUE $$CONFIDENTIAL$$';
SET ROLE reader;
EXECUTE by_reader;          -- CONFIDENTIAL
RESET ROLE;

-- A role masked after the statement was prepared
SET ROLE other;
PREPARE by_other AS SELECT ssn FROM people;
EXECUTE by_other;           -- 123-45-6789
RESET ROLE;
SECURITY LABEL FOR anon ON ROLE other IS 'MASKED';
SET ROLE other;
EXECUTE by_other;           -- CONFIDENTIAL

ROLLBACK;
