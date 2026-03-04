BEGIN;

--
-- D A T A
--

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
--  fk_employee_phone TEXT REFERENCES employee(phone) DEFERRABLE,
  fk_employee_phone TEXT,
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
--  customer_id INT REFERENCES employee(id),
  customer_id INT,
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

CREATE TABLE "Users" AS SELECT 'foo@bar.com' AS "Email";

CREATE TABLE http_logs (
  id SERIAL PRIMARY KEY,
  date_opened DATE,
  ip_address INET,
  url TEXT
);

INSERT INTO http_logs (date_opened, ip_address, url) VALUES
('2025-10-01', '192.168.1.1', 'https://example.com/page1'),
('2025-10-02', '10.0.0.1', 'https://example.com/page2'),
('2025-10-03', '172.16.0.1', 'https://example.com/page3'),
('2025-10-04', '192.168.1.2', 'https://example.com/page4'),
('2025-10-05', '10.0.0.2', 'https://example.com/page5');



CREATE EXTENSION IF NOT EXISTS anon CASCADE;

SECURITY LABEL FOR anon ON SCHEMA pg_catalog IS 'TRUSTED';

--
-- R U L E S
--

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

-- empty a table
SECURITY LABEL FOR anon ON TABLE http_logs IS 'TABLESAMPLE SYSTEM(0)';


-- a trigger and a log table to track the updates

CREATE TABLE masking_log (
  tms TIMESTAMP DEFAULT now(),
  operation TEXT,
  relname TEXT
);

CREATE OR REPLACE FUNCTION log_mask()
RETURNS TRIGGER
AS
$$
BEGIN
    INSERT INTO masking_log (operation,relname) VALUES (TG_OP,TG_RELNAME);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trigger_mask_on_stock
AFTER UPDATE OR TRUNCATE
ON stock
FOR EACH STATEMENT
EXECUTE FUNCTION log_mask();

CREATE TRIGGER trigger_log_mask_profile
AFTER UPDATE OR TRUNCATE
ON profile
FOR EACH STATEMENT
EXECUTE FUNCTION log_mask();

CREATE TRIGGER trigger_log_mask_on_employee
AFTER UPDATE OR TRUNCATE
ON employee
FOR EACH STATEMENT
EXECUTE FUNCTION log_mask();

CREATE TRIGGER trigger_log_mask_on_http_logs
AFTER UPDATE OR TRUNCATE
ON http_logs
FOR EACH STATEMENT
EXECUTE FUNCTION log_mask();

CREATE TRIGGER trigger_log_mask_on_users
AFTER UPDATE OR TRUNCATE
ON "Users"
FOR EACH STATEMENT
EXECUTE FUNCTION log_mask();

--
-- T E S T S
--

SELECT anon.init();
SAVEPOINT after_init;

-- Default behaviour

SELECT anon.anonymize_database();

SELECT count(*)=1 FROM masking_log WHERE operation = 'TRUNCATE' ;
SELECT count(*)=3 FROM masking_log WHERE operation = 'UPDATE' ;

ROLLBACK TO after_init;

-- Force truncate for all table
-- this should fail

SET anon.static_masking_force_truncate = TRUE;

SELECT anon.anonymize_database();

SELECT count(*)=4 FROM masking_log WHERE operation = 'TRUNCATE' ;
SELECT count(*)=0 FROM masking_log WHERE operation = 'UPDATE' ;

ROLLBACK TO after_init;

-- Force truncate for a few tables

SET anon.static_masking_force_truncate = FALSE;

security label for anon ON TABLE "Users"
 is 'WITH ( static_masking_force_truncate = true )';

SECURITY LABEL FOR anon ON TABLE http_logs
  IS 'TABLESAMPLE SYSTEM(0) WITH(static_masking_force_truncate=TRUE)';

SELECT anon.anonymize_database();

SELECT count(*)=2 FROM masking_log WHERE operation = 'TRUNCATE' ;
SELECT count(*)=2 FROM masking_log WHERE operation = 'UPDATE' ;

ROLLBACK TO after_init;

-- Anonymize a masked table
SET anon.static_masking_force_truncate = TRUE;

SECURITY LABEL FOR anon ON TABLE "Users"
 IS 'WITH ( static_masking_force_truncate = FALSe )';

-- The table with be truncated anyway
SECURITY LABEL FOR anon ON TABLE http_logs
 IS 'TABLESAMPLE SYSTEM(0) WITH ( static_masking_force_truncate = FALSE )';

SELECT anon.anonymize_database();

SELECT count(*)=3 FROM masking_log WHERE operation = 'TRUNCATE' ;
SELECT count(*)=1 FROM masking_log WHERE operation = 'UPDATE' ;

ROLLBACK TO after_init;

ROLLBACK;
