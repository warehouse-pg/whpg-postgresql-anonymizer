BEGIN;
CREATE EXTENSION anon;
CREATE TABLE datum_values (id integer, value text) DISTRIBUTED BY (id);
INSERT INTO datum_values
SELECT n, repeat('x', n) FROM unnest(ARRAY[0, 1, 126, 127, 128, 1024, 8000]) n;
-- Incompressible long value exercises external TOAST, not just inline data.
INSERT INTO datum_values
SELECT 10000, string_agg(md5(n::text), '') FROM generate_series(1, 3000) n;
SELECT bool_and(anon.partial(value, 0, value, 0) = value) AS text_roundtrip
FROM datum_values;
SELECT bool_and(length(anon.dummy_first_name()) > 0) AS rust_text_output
FROM datum_values;
SELECT anon.partial('àé漢字', 2, '***', 1) = 'àé***字' AS unicode_ok;
ROLLBACK;
