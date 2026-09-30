-- Test parallel anonymization with static masking rules

-- NOTE: This test cannot be done in a transaction because the parallel workers
-- start new transactions and wouldn't see the changes.
CREATE EXTENSION IF NOT EXISTS anon CASCADE;
SELECT anon.init();

-- Issue #262 : exercise the index drop/rebuild under parallel masking. Background
-- workers do not inherit a session SET, so the option is set at database level.
ALTER DATABASE contrib_regression SET anon.static_masking.drop_indexes TO on;


SECURITY LABEL FOR anon ON SCHEMA pg_catalog IS 'TRUSTED';

CREATE ROLE parallelsm WITH LOGIN;
GRANT USAGE, CREATE ON SCHEMA public         TO parallelsm;
GRANT SELECT        ON TABLE  anon.email     TO parallelsm;
GRANT SELECT        ON TABLE  anon.last_name TO parallelsm;

SET ROLE parallelsm;

CREATE TABLE stock (
  id INT,
  amount INT
);

INSERT INTO stock VALUES
(1,1000),
(2,400);

CREATE TABLE employee (
  id INT PRIMARY KEY,
  firstname TEXT,
  lastname TEXT,
  phone TEXT UNIQUE,
  ssn TEXT,
  iban TEXT UNIQUE,
  linkedin_url TEXT
);

INSERT INTO employee
VALUES
(1,'Sarah','Connor','0609110911','153-473-999','FI9562411724264125',NULL),
(2,'Kyle', 'Reese', '0230366642','573-731-129','GB32BARC20039593595589',NULL)
;

CREATE TABLE call_history (
  id INT,
  fk_employee_phone TEXT REFERENCES employee(phone) DEFERRABLE,
  call_start TIMESTAMP,
  call_stop TIMESTAMP
);

INSERT INTO call_history
VALUES
(464,'0609110911','2020-05-24 08:11:30', '2020-05-24 08:11:43'),
(465,'0609110911','2020-05-25 15:58:23', '2020-05-24 16:01:11');

INSERT INTO call_history
VALUES
(464,'0609110911','2020-05-24 08:11:30', '2020-05-24 08:11:43'),
(465,'0609110911','2020-05-25 15:58:23', '2020-05-24 16:01:11');

CREATE TABLE profile (
  id INT,
  customer_id INT REFERENCES employee(id),
  personalDataA TEXT,
  personalDataB TEXT,
  personalDataC TEXT,
  personalDataD TEXT,
  personalDataE TEXT,
  personalDataF TEXT,
  personalDataG TEXT,
  personalDataH TEXT
);

INSERT INTO profile
SELECT i, (i % 2) + 1,'personal data A '|| i, 'personal data B '|| i, 'personal data C '|| i, 'personal data D '|| i,'personal data E '|| i, 'personal data F '|| i, 'personal data G '|| i, 'personal data H '|| i
FROM GENERATE_SERIES(1, 50000) i;

-- Issue #262 : a droppable secondary index, to exercise the drop/rebuild path
CREATE INDEX profile_dataa_idx ON profile(personalDataA);

CREATE TABLE "Users" AS SELECT 'foo@bar.com' AS "Email";

SECURITY LABEL FOR anon ON COLUMN employee.firstname
IS 'MASKED WITH VALUE NULL';

SECURITY LABEL FOR anon ON COLUMN employee.lastname
IS 'MASKED WITH FUNCTION anon.fake_last_name()';

-- The FK must be masked with the same function on both ends
SECURITY LABEL FOR anon ON COLUMN employee.phone
IS 'MASKED WITH FUNCTION pg_catalog.md5(phone)';

SECURITY LABEL FOR anon ON COLUMN call_history.fk_employee_phone
IS 'MASKED WITH FUNCTION pg_catalog.md5(fk_employee_phone)';

-- This is designed to break the UNIQUE constraint
SECURITY LABEL FOR anon ON COLUMN employee.ssn
IS 'MASKED WITH FUNCTION anon.partial(ssn,0,$$XXX-XXX-XX$$,1)';

SECURITY LABEL FOR anon ON COLUMN employee.iban
IS 'MASKED WITH FUNCTION anon.random_string(18)';

-- Issue #181
SECURITY LABEL FOR anon ON COLUMN employee.linkedin_url
IS 'MASKED WITH VALUE ''https://example.com/path'' ';

-- Issue #185 : improve perfs
SECURITY LABEL FOR anon ON COLUMN profile.personalDataA
IS 'MASKED WITH VALUE ''xxxA'' ';

SECURITY LABEL FOR anon ON COLUMN profile.personalDataB
IS 'MASKED WITH VALUE ''xxxB'' ';

SECURITY LABEL FOR anon ON COLUMN profile.personalDataC
IS 'MASKED WITH VALUE ''xxxC'' ';

SECURITY LABEL FOR anon ON COLUMN profile.personalDataD
IS 'MASKED WITH VALUE ''xxxD'' ';

SECURITY LABEL FOR anon ON COLUMN profile.personalDataE
IS 'MASKED WITH VALUE ''xxxE'' ';

SECURITY LABEL FOR anon ON COLUMN profile.personalDataF
IS 'MASKED WITH VALUE ''xxxF'' ';

SECURITY LABEL FOR anon ON COLUMN profile.personalDataG
IS 'MASKED WITH VALUE ''xxxG'' ';

SECURITY LABEL FOR anon ON COLUMN profile.personalDataH
IS 'MASKED WITH VALUE ''xxxH'' ';

-- quotes
SECURITY LABEL FOR anon ON COLUMN "Users"."Email"
  IS 'MASKED WITH FUNCTION anon.fake_email()';

SELECT anon.anonymize_database_parallel(2);

-- Issue #114 : Check if all columns are masked
SELECT phone != '0609110911' as check_phone FROM employee WHERE id=1;

-- Issue #181
SELECT bool_and(linkedin_url IS NOT NULL) as check_url FROM employee;

SELECT count(*)=0 check_personalDataA FROM profile WHERE personalDataA != 'xxxA';
SELECT count(*)=0 check_personalDataB FROM profile WHERE personalDataB != 'xxxB';
SELECT count(*)=0 check_personalDataC FROM profile WHERE personalDataC != 'xxxC';
SELECT count(*)=0 check_personalDataD FROM profile WHERE personalDataD != 'xxxD';
SELECT count(*)=0 check_personalDataE FROM profile WHERE personalDataE != 'xxxE';
SELECT count(*)=0 check_personalDataF FROM profile WHERE personalDataF != 'xxxF';
SELECT count(*)=0 check_personalDataG FROM profile WHERE personalDataG != 'xxxG';
SELECT count(*)=0 check_personalDataH FROM profile WHERE personalDataH != 'xxxH';

-- Issue #262 : the secondary index was dropped then rebuilt, not lost
SELECT count(*)=1 as check_index_rebuilt
FROM pg_indexes WHERE tablename='profile' AND indexname='profile_dataa_idx';

-- Multiple policies
SECURITY LABEL FOR devtests ON COLUMN stock.id IS 'MASKED WITH VALUE 0 ';
SECURITY LABEL FOR devtests ON COLUMN stock.amount IS 'MASKED WITH VALUE 9999';

SELECT anon.anonymize_database_parallel(1,'devtests');

SELECT bool_and(id=0) FROM stock;
SELECT bool_and(amount=9999) FROM stock;

-- Fix the InvalidPosition error when the number of tables (1) is lower than the
-- number of groups requested (4)
SELECT pg_catalog.current_setting('max_worker_processes'),
       anon.anonymize_database_parallel(4,'devtests');

RESET ROLE;
SET anon.privacy_by_default TO true;
SET ROLE parallelsm;

SECURITY LABEL FOR devtests ON COLUMN employee.id IS 'NOT MASKED';
SECURITY LABEL FOR devtests ON COLUMN employee.phone IS 'NOT MASKED';
SECURITY LABEL FOR devtests ON COLUMN employee.iban IS 'NOT MASKED';
SECURITY LABEL FOR devtests ON COLUMN call_history.fk_employee_phone IS 'NOT MASKED';
SECURITY LABEL FOR devtests ON COLUMN profile.customer_id IS 'NOT MASKED';

SELECT anon.anonymize_database_parallel(1,'devtests');

SELECT bool_and(id IS NOT NULL), bool_and(phone IS NOT NULL),
       bool_and(iban IS NOT NULL), bool_and(firstname IS NULL)
  FROM employee;

SELECT bool_and(id IS NULL), bool_and(fk_employee_phone IS NOT NULL)
  FROM call_history;

SELECT bool_and(id IS NULL), bool_and(customer_id IS NOT NULL)
  FROM profile;

-- Fill the extra data volume
CREATE TABLE t1(i int);
CREATE TABLE t2(i int);
CREATE TABLE t3(i int);
CREATE TABLE t4(i int);
CREATE TABLE t5(i int);
CREATE TABLE t6(i int);
CREATE TABLE t7(i int);

-- fails
SELECT anon.anonymize_database_parallel(1,'devtests');

RESET ROLE;

-- Clean up
ALTER DATABASE contrib_regression RESET anon.static_masking.drop_indexes;
DROP TABLE stock;
DROP TABLE employee cascade;
DROP TABLE call_history cascade;
DROP TABLE profile cascade;
DROP TABLE "Users";
DROP TABLE t1, t2, t3, t4, t5, t6, t7;
REVOKE USAGE, CREATE ON SCHEMA public         FROM parallelsm;
REVOKE SELECT        ON TABLE  anon.email     FROM parallelsm;
REVOKE SELECT        ON TABLE  anon.last_name FROM parallelsm;
DROP ROLE parallelsm;
DROP EXTENSION anon cascade;

