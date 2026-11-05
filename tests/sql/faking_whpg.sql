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

-- reset() empties the data functions, init() fills them again
SELECT anon.reset();
SELECT anon.fake_data_first_name() IS NULL;
SELECT anon.fake_first_name() IS NULL;
SELECT anon.init();
SELECT anon.fake_first_name() IS NOT NULL;

-- Clean up
SELECT anon.stop_dynamic_masking();
DROP TABLE emp, emp2;
REASSIGN OWNED BY faking_whpg_analyst TO CURRENT_USER;
DROP OWNED BY faking_whpg_analyst CASCADE;
DROP ROLE faking_whpg_analyst;
DROP EXTENSION anon CASCADE;
