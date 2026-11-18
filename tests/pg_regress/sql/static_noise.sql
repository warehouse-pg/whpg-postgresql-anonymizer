BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE TABLE test_noise (
  id SERIAL,
  key   TEXT,
  int_value  INT,
  float_value FLOAT,
  date_value DATE
);

INSERT INTO test_noise
VALUES
( 1, 'a', 40 , 33.3, '2019-01-01'),
( 2, 'b', 40 , 33.3, '2019-01-01'),
( 3, 'c', 40 , 33.3, '2019-01-01'),
( 4, 'd', 40 , 33.3, '2019-01-01'),
( 5, 'e', 40 , 33.3, '2019-01-01'),
( 6, 'f', 40 , 33.3, '2019-01-01'),
( 7, 'g', 40 , 33.3, '2019-01-01'),
( 8, 'h', 40 , 33.3, '2019-01-01'),
( 9, 'i', 40 , 33.3, '2019-01-01'),
( 10, 'j', 40 , 33.3, '2019-01-01')
;

SELECT anon.add_noise_on_numeric_column('test_noise','int_value', 0.25);

SELECT anon.add_noise_on_numeric_column('test_noise','float_value', 0.5);

SELECT anon.add_noise_on_datetime_column('test_noise','date_value', '365 days');



-- TEST 1 :  int_value is between 30 and 50

SELECT min(int_value) >= 30
AND    max(int_value) <= 50
FROM test_noise;


-- TEST 2 :  float_value is between
SELECT min(float_value) >= 16.6
AND    max(float_value) <= 50
FROM test_noise;

-- TEST 3 :  date_value is between 2018 and 2020
SELECT min(date_value) >= '2018-01-01'
AND    max(date_value) <= '2020-01-01'
FROM test_noise;


-- Issue 704 - Support qualified and Mixed case tables

CREATE SCHEMA hr;
CREATE TABLE hr.people (id int PRIMARY KEY, salary numeric, birth date);
INSERT INTO hr.people VALUES (1, 1000, '2000-01-01'), (2, 2000, '1990-01-01');
CREATE TABLE "People" (id int PRIMARY KEY, salary numeric, birth date);
INSERT INTO "People" VALUES (1, 1000, '2000-01-01'), (2, 2000, '1990-01-01');


-- 1. A table in a schema that is not in the search_path
SELECT anon.add_noise_on_numeric_column('hr.people', 'salary', 0.1);
SELECT anon.add_noise_on_datetime_column('hr.people', 'birth', '1 day');

-- 2. A table with a mixed case name
SELECT anon.add_noise_on_numeric_column('"People"', 'salary', 0.1);
SELECT anon.add_noise_on_datetime_column('"People"', 'birth', '1 day');

ROLLBACK;
