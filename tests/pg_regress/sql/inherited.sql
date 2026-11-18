BEGIN;

CREATE EXTENSION anon;
SET anon.transparent_dynamic_masking TO true;

-- Partitioning: the rules are declared on each partition, as documented
CREATE TABLE people (id int, ssn text) PARTITION BY RANGE (id);
CREATE TABLE people_1 PARTITION OF people FOR VALUES FROM (1) TO (100);
CREATE TABLE people_2 PARTITION OF people FOR VALUES FROM (100) TO (200);
INSERT INTO people VALUES (1, '123-45-6789'), (100, '987-65-4321');
SECURITY LABEL FOR anon ON COLUMN people_1.ssn IS 'MASKED WITH VALUE $$CONFIDENTIAL$$';
SECURITY LABEL FOR anon ON COLUMN people_2.ssn IS 'MASKED WITH VALUE $$CONFIDENTIAL$$';

-- Inheritance: the same
CREATE TABLE staff (id int, ssn text);
CREATE TABLE staff_1 () INHERITS (staff);
INSERT INTO staff_1 VALUES (1, '111-22-3333');
SECURITY LABEL FOR anon ON COLUMN staff_1.ssn IS 'MASKED WITH VALUE $$CONFIDENTIAL$$';

CREATE ROLE reader;
SECURITY LABEL FOR anon ON ROLE reader IS 'MASKED';
GRANT SELECT ON people, people_1, people_2, staff, staff_1 TO reader;

SET ROLE reader;

SAVEPOINT init;

SELECT ssn = 'CONFIDENTIAL' FROM people_1 WHERE id=1;

SELECT count(ssn)=0 FROM ONLY people WHERE id=1;

-- FAIL
SELECT ssn = 'CONFIDENTIAL' FROM people WHERE id=1;
ROLLBACK TO init;

SELECT ssn = 'CONFIDENTIAL' FROM staff_1 WHERE id=1;

SELECT count(ssn)=0 FROM ONLY staff WHERE id=1;

-- FAIL
SELECT ssn = 'CONFIDENTIAL' FROM staff WHERE id=1;
ROLLBACK TO init;

RESET ROLE;

SECURITY LABEL FOR anon ON COLUMN people.ssn IS 'MASKED WITH VALUE $$000000000000$$';
SECURITY LABEL FOR anon ON COLUMN staff.ssn  IS 'MASKED WITH VALUE $$000000000000$$';

SET ROLE reader;

SELECT ssn = '000000000000' FROM people WHERE id=1;
SELECT ssn = '000000000000' FROM staff WHERE id=1;

RESET ROLE;


SECURITY LABEL FOR anon ON COLUMN people.ssn   IS NULL;
SECURITY LABEL FOR anon ON COLUMN people_1.ssn IS NULL;
SECURITY LABEL FOR anon ON COLUMN people_2.ssn IS NULL;

SECURITY LABEL FOR anon ON COLUMN staff.ssn    IS NULL;
SECURITY LABEL FOR anon ON COLUMN staff_1.ssn  IS NULL;

SET ROLE reader;

SELECT ssn = '123-45-6789' FROM people WHERE id=1;
SELECT ssn = '111-22-3333' FROM staff WHERE id=1;

ROLLBACK;
