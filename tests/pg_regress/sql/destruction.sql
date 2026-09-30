BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE ROLE destruction WITH LOGIN;
GRANT USAGE, CREATE ON SCHEMA public TO destruction;
SET ROLE destruction;

CREATE TABLE employee (
  firstname TEXT,
  lastname TEXT,
  phone TEXT,
  zipcode INTEGER
);
INSERT INTO employee VALUES ('Sarah','Connor','0609110911');
SELECT * FROM employee;


SECURITY LABEL FOR anon ON COLUMN employee.firstname
IS 'MASKED WITH VALUE ''XXXX'' ';

SECURITY LABEL FOR anon ON COLUMN employee.lastname
IS 'MASKED WITH VALUE $$REDACTED$$ ';

SECURITY LABEL FOR anon ON COLUMN employee.phone
IS 'MASKED WITH VALUE NULL ';

SECURITY LABEL FOR anon ON COLUMN employee.zipcode
IS 'MASKED WITH VALUE 100';

SELECT anon.anonymize_table('employee');

SELECT count(*)=1
FROM anon.user_rules
WHERE label LIKE '%$$REDACTED$$';

SELECT count(*)=1
FROM anon.user_rules
WHERE label LIKE '%NULL%';

SELECT count(*)=1
FROM anon.user_rules
WHERE label LIKE '%100';

ROLLBACK;
