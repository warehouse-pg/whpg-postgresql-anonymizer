-- On WarehousePG the masking functions run on the segments (dynamic masking
-- views, static anonymization UPDATEs) and sometimes on the coordinator
-- (projections above ORDER BY/LIMIT, count(DISTINCT ...)). The fake_*,
-- pseudo_* and lorem_ipsum functions take their values from the
-- anon.fake_data_<table>() functions, so none of these places reads a table.
--
-- This test must be run on a database named 'contrib_regression'

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

SELECT anon.init();

-- The data functions are filled from the tables, in oid order
SELECT array_length(anon.fake_data_first_name(), 1) = (SELECT count(*) FROM anon.first_name);
SELECT (anon.fake_data_last_name())[1] = (SELECT val FROM anon.last_name WHERE oid = 0);

-- fake_*: a new value per call, also on the coordinator
SELECT count(DISTINCT anon.fake_first_name()) > 1 FROM generate_series(1, 50);
SELECT count(DISTINCT anon.fake_last_name())  > 1 FROM generate_series(1, 50);
SELECT anon.fake_first_name() IN (SELECT val FROM anon.first_name);

-- pseudo_*: deterministic, salt-sensitive, and the same projection as the
-- table-based definition (last_oid * first 6 hex digits of md5 / 16777215)
SELECT anon.pseudo_last_name('Smith'::TEXT, 'x') = anon.pseudo_last_name('Smith'::TEXT, 'x');
SELECT anon.pseudo_last_name('Smith'::TEXT, 'x') <> anon.pseudo_last_name('Smith'::TEXT, 'y');
SELECT anon.pseudo_last_name('Smith'::TEXT, 'x') = (
  SELECT val FROM anon.last_name
  WHERE oid = CAST( (SELECT max(oid)::BIGINT FROM anon.last_name)
                    * anon.hex_to_int(md5('Smith' || 'x')::char(6)) / 16777215.0 AS INT)
);

-- lorem_ipsum
SELECT length(anon.lorem_ipsum(words := 7)) > 0;

-- A distributed table, masked for a role
CREATE TABLE emp (id INT, first_name TEXT, last_name TEXT) DISTRIBUTED BY (id);
INSERT INTO emp SELECT g, 'fn' || g, 'ln' || (g % 100) FROM generate_series(1, 1000) g;

SELECT anon.start_dynamic_masking();

SECURITY LABEL FOR anon ON COLUMN emp.first_name
  IS 'MASKED WITH FUNCTION anon.fake_first_name()';
SECURITY LABEL FOR anon ON COLUMN emp.last_name
  IS 'MASKED WITH FUNCTION anon.pseudo_last_name(last_name)';

CREATE ROLE faking_whpg_analyst LOGIN PASSWORD 'CHANGEME';
GRANT SELECT ON emp TO faking_whpg_analyst;
SECURITY LABEL FOR anon ON ROLE faking_whpg_analyst IS 'MASKED';
SELECT anon.mask_update();

-- Dynamic masking: evaluated on the segments, and on the coordinator for the
-- projection above ORDER BY ... LIMIT and for count(DISTINCT)
\! PGPASSWORD=CHANGEME psql contrib_regression -U faking_whpg_analyst -tA -c "SELECT count(*) FILTER (WHERE first_name NOT LIKE 'fn%') = 1000, count(DISTINCT last_name) BETWEEN 2 AND 100 FROM emp"
\! PGPASSWORD=CHANGEME psql contrib_regression -U faking_whpg_analyst -tA -c "SELECT first_name NOT LIKE 'fn%', last_name NOT LIKE 'ln%' FROM emp ORDER BY id LIMIT 1"
\! PGPASSWORD=CHANGEME psql contrib_regression -U faking_whpg_analyst -tA -c "SELECT count(*) FROM emp e JOIN emp f ON e.id = f.id WHERE e.last_name = f.last_name"
-- The masked view maps every original last name to exactly one pseudonym
SELECT count(*) = 0
FROM ( SELECT o.last_name
       FROM public.emp o JOIN mask.emp m ON m.id = o.id
       GROUP BY o.last_name
       HAVING count(DISTINCT m.last_name) > 1 ) s;

-- Static anonymization: UPDATE runs on the segments
CREATE TABLE emp2 AS SELECT * FROM emp DISTRIBUTED BY (id);
SECURITY LABEL FOR anon ON COLUMN emp2.first_name
  IS 'MASKED WITH FUNCTION anon.fake_first_name()';
SECURITY LABEL FOR anon ON COLUMN emp2.last_name
  IS 'MASKED WITH FUNCTION anon.pseudo_last_name(last_name)';
SELECT anon.anonymize_table('emp2');
SELECT count(*) FILTER (WHERE first_name LIKE 'fn%') = 0,
       count(DISTINCT first_name) > 1,
       count(DISTINCT last_name) BETWEEN 2 AND 100
FROM emp2;
-- Static pseudonymization maps every original last name to exactly one value
SELECT count(*) = 0
FROM ( SELECT o.last_name
       FROM public.emp o JOIN emp2 a ON a.id = o.id
       GROUP BY o.last_name
       HAVING count(DISTINCT a.last_name) > 1 ) s;

-- The oid sequence follows the loaded rows
SELECT last_value = (SELECT max(oid) FROM anon.first_name)
FROM anon.first_name_oid_seq;

-- A data table changed by hand: anon.init() refreshes the data function.
-- Element k+1 is the value with oid k, NULL where no value has that oid, so
-- pseudo_* returns what the lookup by oid returns and fake_* skips the NULLs.
TRUNCATE anon.first_name;
INSERT INTO anon.first_name (oid, val)
VALUES (1, 'One'), (2, 'Two'), (4, 'Four'), (5, NULL), (6, 'Six');
SELECT anon.init();
SELECT anon.fake_data_first_name();
SELECT count(*) FILTER (WHERE p IS DISTINCT FROM v) AS differ,
       count(p) > 0 AS some_values, count(p) < count(*) AS some_nulls
FROM ( SELECT anon.pseudo_first_name(s, 'x') AS p,
              ( SELECT val FROM anon.first_name
                WHERE oid = anon.projection_to_oid(s, 'x',
                              (SELECT max(oid) FROM anon.first_name)) ) AS v
       FROM generate_series(1, 200) g, LATERAL (SELECT g::TEXT) AS t(s) ) q;
SELECT count(*) FILTER (WHERE f IS NULL) = 0, count(DISTINCT f) = 4
FROM ( SELECT anon.fake_first_name() AS f FROM generate_series(1, 200) ) q;

-- anon.init() on data functions that already match the tables writes
-- nothing: it runs in a read-only transaction
BEGIN READ ONLY;
SELECT anon.init();
COMMIT;

-- start_dynamic_masking() refreshes the data function of a table changed
-- by hand
TRUNCATE anon.first_name;
INSERT INTO anon.first_name (oid, val) VALUES (0, 'Custom');
SELECT anon.start_dynamic_masking();
SELECT DISTINCT anon.fake_first_name() FROM generate_series(1, 20);

-- An oid too high for an array with one element per oid is refused, and the
-- data function keeps its content
INSERT INTO anon.first_name (oid, val) VALUES (1000000, 'Far');
SELECT anon.load_fake_data_functions();
SELECT anon.fake_data_first_name();
DELETE FROM anon.first_name WHERE oid = 1000000;

-- A negative oid has no position in the array: refused too
INSERT INTO anon.first_name (oid, val) VALUES (-5, 'Neg');
SELECT anon.load_fake_data_functions();
SELECT anon.fake_data_first_name();
DELETE FROM anon.first_name WHERE oid = -5;

-- A data file with a single row, oid 0: the sequence stays at its start and
-- the next row gets oid 1
TRUNCATE anon.first_name;
COPY (SELECT 0, 'Solo') TO '/tmp/anon_faking_whpg_single.csv';
SELECT anon.load_csv('anon.first_name', '/tmp/anon_faking_whpg_single.csv');
INSERT INTO anon.first_name (val) VALUES ('Next');
SELECT oid, val FROM anon.first_name ORDER BY oid;

-- reset() empties the data functions, init() fills them again
SELECT anon.reset();
SELECT anon.fake_data_first_name() IS NULL;
SELECT anon.fake_first_name() IS NULL;

-- Not initialized, on the segments: NULL, not an error. The notice comes
-- once per row and per segment there, so it is not displayed.
SET client_min_messages = warning;
SELECT count(*), count(anon.fake_first_name()) FROM emp;
SELECT count(*), count(anon.pseudo_first_name(last_name)) FROM emp;
SELECT count(*), count(anon.lorem_ipsum(words := 3)) FROM emp;
RESET client_min_messages;

-- Data tables loaded by hand while the data functions are empty: the notice
-- still tells to run anon.init()
INSERT INTO anon.first_name (oid, val) VALUES (0, 'Zero');
SELECT anon.fake_first_name() IS NULL;
TRUNCATE anon.first_name;

-- anon.init() finds the data directory under GPORCA too
SET optimizer = on;
SELECT anon.init();
RESET optimizer;
SELECT anon.fake_first_name() IS NOT NULL;

-- Clean up
SELECT anon.stop_dynamic_masking();
DROP TABLE emp, emp2;
REASSIGN OWNED BY faking_whpg_analyst TO CURRENT_USER;
DROP OWNED BY faking_whpg_analyst CASCADE;
DROP ROLE faking_whpg_analyst;
DROP EXTENSION anon CASCADE;
