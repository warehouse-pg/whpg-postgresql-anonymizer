BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

SET client_min_messages TO NOTICE;

CREATE ROLE staticmask WITH LOGIN;
GRANT USAGE, CREATE ON SCHEMA public TO staticmask;
GRANT SELECT ON TABLE anon.last_name TO staticmask;
GRANT SELECT ON TABLE anon.email TO staticmask;

SECURITY LABEL FOR anon ON SCHEMA pg_catalog IS 'TRUSTED';

SET ROLE staticmask;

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

CREATE TABLE people (id int, ssn text, city text);
INSERT INTO people VALUES (1, '123-45-6789', 'Paris'), (2000, '987-65-4321', 'Lyon');
SECURITY LABEL FOR anon ON COLUMN people.ssn IS 'MASKED WITH VALUE $$TABLE RULE$$';

--
-- T E S T S
--

-- Should return a NOTICE but anonymize data anyway
SELECT anon.anonymize_column('employee','lastname');
SELECT count(*)=0 FROM employee WHERE lastname= 'Connor';

RESET ROLE;
SELECT anon.init();
SET ROLE staticmask;

SAVEPOINT after_init;

-- Anonymize all
SELECT anon.anonymize_database();

-- Issue #114 : Check if all columns are masked
SELECT phone != '0609110911' FROM employee WHERE id=1;

-- Issue #181
SELECT bool_and(linkedin_url IS NOT NULL) FROM employee;

-- Add a unique constraint and it should fails
ROLLBACK TO after_init;
ALTER TABLE employee ADD CONSTRAINT employee_ssn_key UNIQUE(ssn);

DO $$
BEGIN
  PERFORM anon.anonymize_database();
  EXCEPTION WHEN unique_violation
  THEN RAISE NOTICE 'unique_violation';
END$$;

-- Anonymize a masked table
ROLLBACK TO after_init;
SELECT anon.anonymize_table('employee');

-- Anonymize a table with no mask
-- returns NULL
ROLLBACK TO after_init;
SELECT anon.anonymize_table('stock') IS NULL;

-- Anonymize a table that does not exist
ROLLBACK TO after_init;
SELECT anon.anonymize_table('employee');

-- Issue #185 : improve perfs
ROLLBACK TO after_init;
SELECT anon.anonymize_table('profile');
SELECT count(*)=0 FROM profile WHERE personalDataA != 'xxxA';
SELECT count(*)=0 FROM profile WHERE personalDataB != 'xxxB';
SELECT count(*)=0 FROM profile WHERE personalDataC != 'xxxC';
SELECT count(*)=0 FROM profile WHERE personalDataD != 'xxxD';
SELECT count(*)=0 FROM profile WHERE personalDataE != 'xxxE';
SELECT count(*)=0 FROM profile WHERE personalDataF != 'xxxF';
SELECT count(*)=0 FROM profile WHERE personalDataG != 'xxxG';
SELECT count(*)=0 FROM profile WHERE personalDataH != 'xxxH';

-- Anonymize a masked column
ROLLBACK TO after_init;
SELECT anon.anonymize_column('employee','phone');

-- Anonymize an unmasked column
-- returns FALSE and a WARNING
ROLLBACK TO after_init;
SELECT anon.anonymize_column('employee','firstname') IS FALSE;

-- Anonymize a column that does not exist
-- returns FALSE and a WARNING
ROLLBACK TO after_init;
SELECT anon.anonymize_column('employee','xxxxxxxxxxxxxxxx') IS FALSE;

-- Remove all masking rules
ROLLBACK TO after_init;
SELECT anon.remove_masks_for_all_columns();
-- The tablesample rule for http_logs
SELECT COUNT(*)=1 FROM anon.user_rules;

-- Remove all masking rules with a policy
ROLLBACK TO after_init;
SELECT anon.remove_masks_for_all_columns('anon');
-- The tablesample rule for http_logs
SELECT COUNT(*)=1 FROM anon.user_rules;

-- Remove all masking rules with an empty policy
ROLLBACK TO after_init;
SELECT anon.remove_masks_for_all_columns('devtests');
-- The tablesample rule for http_logs
SELECT COUNT(*)!=1 FROM anon.user_rules;

-- FIX #497 - Masking a column with quotes
ROLLBACK TO after_init;
SELECT anon.anonymize_table('"Users"');
SELECT "Email" != 'foo@bar.com' FROM "Users";

ROLLBACK TO after_init;
SELECT anon.anonymize_database();
SELECT "Email" != 'foo@bar.com' FROM "Users";

-- disable static masking

RESET ROLE;
SET anon.static_masking TO off;
SET ROLE staticmask;
SELECT anon.anonymize_database();
ROLLBACK TO after_init;

RESET ROLE;
SET anon.static_masking TO off;
SET ROLE staticmask;
SELECT anon.anonymize_table('employee');
ROLLBACK TO after_init;

RESET ROLE;
SET anon.static_masking TO off;
SET ROLE staticmask;
SELECT anon.anonymize_column('employee','phone');
ROLLBACK TO after_init;

-- Empty a table

SELECT anon.anonymize_database('does_not_exists');

SELECT count(*) FROM http_logs;

SELECT anon.anonymize_database('anon');

SELECT count(*) FROM http_logs;

-- Issue #262 - drop secondary indexes during static masking
-- Users has no constraint, its indexes are dropped and recreated
ROLLBACK TO after_init;
CREATE INDEX users_email_idx ON "Users"("Email");
CREATE INDEX users_email_lower ON "Users"(lower("Email"));
CREATE INDEX users_email_partial ON "Users"("Email") WHERE "Email" IS NOT NULL;
CREATE TEMPORARY TABLE users_indexes AS
  SELECT indexrelid AS oid, indexrelid::regclass::text AS name,
         pg_get_indexdef(indexrelid) AS def
  FROM pg_index WHERE indrelid = '"Users"'::regclass;
RESET ROLE;
SET anon.static_masking.drop_indexes TO on;
SET ROLE staticmask;
SELECT anon.anonymize_table('"Users"');
RESET ROLE;
SET anon.static_masking.drop_indexes TO off;
SET ROLE staticmask;
-- index definitions are unchanged
SELECT count(*)=0 FROM (
  SELECT name, def FROM users_indexes
  EXCEPT
  SELECT indexrelid::regclass::text, pg_get_indexdef(indexrelid)
  FROM pg_index WHERE indrelid = '"Users"'::regclass) x;
SELECT count(*)=0 FROM (
  SELECT indexrelid::regclass::text, pg_get_indexdef(indexrelid)
  FROM pg_index WHERE indrelid = '"Users"'::regclass
  EXCEPT
  SELECT name, def FROM users_indexes) x;
SELECT "Email" != 'foo@bar.com' FROM "Users";
-- the indexes were really recreated: none of the old OIDs survive
SELECT count(*)=0 FROM (
  SELECT oid FROM users_indexes
  INTERSECT
  SELECT indexrelid FROM pg_index WHERE indrelid = '"Users"'::regclass) x;

-- profile's FK is not deferrable, so a failed masking restores the dropped index
ROLLBACK TO after_init;
CREATE INDEX profile_b_idx ON profile(personalDataB);
ALTER TABLE profile ADD CONSTRAINT profile_a_key UNIQUE(personalDataA);
SECURITY LABEL FOR anon ON COLUMN profile.personalDataA IS 'MASKED WITH VALUE ''COLLIDE''';
RESET ROLE;
SET anon.static_masking.drop_indexes TO on;
SET ROLE staticmask;
DO $$
BEGIN
  PERFORM anon.anonymize_table('profile');
  EXCEPTION WHEN unique_violation
  THEN RAISE NOTICE 'unique_violation';
END$$;
RESET ROLE;
SET anon.static_masking.drop_indexes TO off;
SET ROLE staticmask;
SELECT count(*) FROM pg_indexes WHERE indexname = 'profile_b_idx';

-- the TABLESAMPLE rewrite path rebuilds the indexes too
ROLLBACK TO after_init;
CREATE INDEX http_logs_url_idx ON http_logs(url);
RESET ROLE;
SET anon.static_masking.drop_indexes TO on;
SET ROLE staticmask;
SELECT anon.anonymize_table('http_logs');
RESET ROLE;
SET anon.static_masking.drop_indexes TO off;
SET ROLE staticmask;
SELECT count(*) FROM http_logs;
SELECT count(*) FROM pg_indexes WHERE indexname = 'http_logs_url_idx';

-- a deferrable constraint disables the optimization for that table
ROLLBACK TO after_init;
CREATE INDEX employee_lastname_idx ON employee(lastname);
RESET ROLE;
SET anon.static_masking.drop_indexes TO on;
SET ROLE staticmask;
SELECT anon.anonymize_table('employee');
RESET ROLE;
SET anon.static_masking.drop_indexes TO off;
SET ROLE staticmask;
SELECT count(*) FROM pg_indexes WHERE indexname = 'employee_lastname_idx';
SELECT lastname != 'Connor' FROM employee WHERE id=1;

-- masking a leaf partition keeps its inherited index (pg_inherits exclusion)
ROLLBACK TO after_init;
CREATE TABLE part (id int, val text) PARTITION BY RANGE (id);
CREATE TABLE part_1 PARTITION OF part FOR VALUES FROM (1) TO (100);
CREATE TABLE part_2 PARTITION OF part FOR VALUES FROM (100) TO (200);
INSERT INTO part SELECT g, 'v'||g FROM generate_series(1,150) g;
CREATE INDEX part_val_idx ON part(val);
SECURITY LABEL FOR anon ON COLUMN part_1.val IS 'MASKED WITH VALUE ''p''';
RESET ROLE;
SET anon.static_masking.drop_indexes TO on;
SET ROLE staticmask;
SELECT anon.anonymize_table('part_1');
RESET ROLE;
SET anon.static_masking.drop_indexes TO off;
SET ROLE staticmask;
SELECT count(*) FROM pg_index WHERE indrelid='part_1'::regclass;
SELECT bool_and(val='p') FROM part_1;

-- the referencing side of a deferrable FK is skipped too (conrelid)
ROLLBACK TO after_init;
CREATE INDEX call_history_start_idx ON call_history(call_start);
RESET ROLE;
SET anon.static_masking.drop_indexes TO on;
SET ROLE staticmask;
SELECT anon.anonymize_table('call_history');
RESET ROLE;
SET anon.static_masking.drop_indexes TO off;
SET ROLE staticmask;
SELECT count(*) FROM pg_indexes WHERE indexname='call_history_start_idx';

-- clustered indexes are kept (pg_get_indexdef would not restore the marking)
ROLLBACK TO after_init;
CREATE INDEX stock_amount_idx ON stock(amount);
ALTER TABLE stock CLUSTER ON stock_amount_idx;
CREATE INDEX stock_id_idx ON stock(id);
SECURITY LABEL FOR anon ON COLUMN stock.amount IS 'MASKED WITH VALUE 0';
RESET ROLE;
SET anon.static_masking.drop_indexes TO on;
SET ROLE staticmask;
SELECT anon.anonymize_table('stock');
RESET ROLE;
SET anon.static_masking.drop_indexes TO off;
SET ROLE staticmask;
SELECT indisclustered FROM pg_index WHERE indexrelid='stock_amount_idx'::regclass;
SELECT count(*) FROM pg_indexes WHERE indexname='stock_id_idx';

-- an index comment is re-applied after the rebuild
ROLLBACK TO after_init;
CREATE INDEX users_note_idx ON "Users"("Email");
COMMENT ON INDEX users_note_idx IS 'documented index';
CREATE TEMP TABLE note_before AS
  SELECT indexrelid AS oid FROM pg_index WHERE indexrelid='users_note_idx'::regclass;
RESET ROLE;
SET anon.static_masking.drop_indexes TO on;
SET ROLE staticmask;
SELECT anon.anonymize_table('"Users"');
RESET ROLE;
SET anon.static_masking.drop_indexes TO off;
SET ROLE staticmask;
SELECT oid <> (SELECT indexrelid FROM pg_index WHERE indexrelid='users_note_idx'::regclass) AS rebuilt
  FROM note_before;
SELECT obj_description('users_note_idx'::regclass) AS comment;

-- an index with a custom statistics target is left in place
ROLLBACK TO after_init;
CREATE INDEX users_stat_idx ON "Users"(lower("Email"));
ALTER INDEX users_stat_idx ALTER COLUMN 1 SET STATISTICS 400;
CREATE INDEX users_plain_idx ON "Users"("Email");
CREATE TEMP TABLE stat_before AS
  SELECT indexrelid AS oid FROM pg_index WHERE indexrelid='users_stat_idx'::regclass;
RESET ROLE;
SET anon.static_masking.drop_indexes TO on;
SET ROLE staticmask;
SELECT anon.anonymize_table('"Users"');
RESET ROLE;
SET anon.static_masking.drop_indexes TO off;
SET ROLE staticmask;
SELECT oid = (SELECT indexrelid FROM pg_index WHERE indexrelid='users_stat_idx'::regclass) AS stats_kept
  FROM stat_before;
SELECT count(*) FROM pg_indexes WHERE indexname='users_plain_idx';

--
-- V I E W S
--

ROLLBACK TO after_init;

-- An updatable view with its own rules, for the dynamic masking
CREATE VIEW people_view AS SELECT id, ssn, city FROM people WHERE id < 1000;
SECURITY LABEL FOR anon ON COLUMN people_view.ssn IS 'MASKED WITH VALUE $$VIEW RULE$$';
SECURITY LABEL FOR anon ON COLUMN people_view.city IS 'MASKED WITH VALUE $$VIEW RULE$$';

SELECT anon.anonymize_database();
SELECT id, ssn, city FROM people ORDER BY id;

-- the error message contains the relid so it is not reproductible
DO $$
BEGIN
  PERFORM anon.anonymize_table('people_view');
  EXCEPTION WHEN OTHERS
  THEN RAISE NOTICE 'error';
END$$;

ROLLBACK TO after_init;

-- A view with an aggregate
CREATE VIEW people_by_city AS SELECT city, count(*) AS n FROM people GROUP BY city;
SECURITY LABEL FOR anon ON COLUMN people_by_city.city IS 'MASKED WITH VALUE $$VIEW RULE$$';

SELECT anon.anonymize_database();

ROLLBACK TO after_init;

-- A view with a computed column
CREATE VIEW people_short AS SELECT id, left(ssn, 3) AS ssn_prefix FROM people;
SECURITY LABEL FOR anon ON COLUMN people_short.ssn_prefix IS 'MASKED WITH VALUE $$XXX$$';

SELECT anon.anonymize_database();

ROLLBACK;
