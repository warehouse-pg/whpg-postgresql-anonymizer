BEGIN;

CREATE EXTENSION anon CASCADE;

-- Define the timezone to avoid the LMT/PST issue
-- https://gitlab.com/dalibo/postgresql_anonymizer/-/commit/199f0a392b37c59d92ae441fb8f037e094a11a52#note_2148017485
SET TIME ZONE 'UTC';

-- WHPG: ORCA folds the untaken CASE branches of generalize_*range() and fails
-- on infinity ("cannot convert infinity to integer"): use the Postgres planner.
SET LOCAL optimizer TO off;

-- Infinity must survive a year bucket and still overlap an open range.
CREATE TABLE contracts (
  valid_until DATE
);

INSERT INTO contracts (valid_until) VALUES
  ('2031-05-14'),
  ('infinity'),
  ('2045-03-01');

CREATE VIEW masked_contracts AS
SELECT anon.generalize_daterange(valid_until, 'year') AS valid_until
FROM contracts;

SELECT
  (SELECT count(*) FROM contracts WHERE valid_until >= '2040-01-01')
  =
  (SELECT count(*) FROM masked_contracts
    WHERE valid_until && daterange('2040-01-01', NULL))
  AS counts_match;

SELECT bool_and(NOT isempty(valid_until)) AS no_empty_ranges
FROM masked_contracts;

-- infinity and -infinity, for more than one step
SELECT
  step,
  anon.generalize_daterange('infinity', step) @> 'infinity'::date AS contains_infinity,
  NOT isempty(anon.generalize_daterange('infinity', step)) AS infinity_not_empty,
  anon.generalize_daterange('-infinity', step) @> '-infinity'::date AS contains_neginfinity,
  NOT isempty(anon.generalize_daterange('-infinity', step)) AS neginfinity_not_empty,
  anon.generalize_daterange('infinity', step) && daterange('2040-01-01', NULL) AS infinity_overlaps,
  anon.generalize_daterange('-infinity', step) && daterange('2040-01-01', NULL) AS neginfinity_overlaps
FROM (VALUES ('year'), ('month')) AS steps(step);

SELECT
  step,
  anon.generalize_tsrange('infinity', step) @> 'infinity'::timestamp AS contains_infinity,
  NOT isempty(anon.generalize_tsrange('infinity', step)) AS infinity_not_empty,
  anon.generalize_tsrange('-infinity', step) @> '-infinity'::timestamp AS contains_neginfinity,
  NOT isempty(anon.generalize_tsrange('-infinity', step)) AS neginfinity_not_empty,
  anon.generalize_tsrange('infinity', step) && tsrange('2040-01-01', NULL) AS infinity_overlaps,
  anon.generalize_tsrange('-infinity', step) && tsrange('2040-01-01', NULL) AS neginfinity_overlaps
FROM (VALUES ('year'), ('day')) AS steps(step);

SELECT
  step,
  anon.generalize_tstzrange('infinity', step) @> 'infinity'::timestamptz AS contains_infinity,
  NOT isempty(anon.generalize_tstzrange('infinity', step)) AS infinity_not_empty,
  anon.generalize_tstzrange('-infinity', step) @> '-infinity'::timestamptz AS contains_neginfinity,
  NOT isempty(anon.generalize_tstzrange('-infinity', step)) AS neginfinity_not_empty,
  anon.generalize_tstzrange('infinity', step) && tstzrange('2040-01-01', NULL) AS infinity_overlaps,
  anon.generalize_tstzrange('-infinity', step) && tstzrange('2040-01-01', NULL) AS neginfinity_overlaps
FROM (VALUES ('year'), ('week')) AS steps(step);

-- Numeric infinities and NaN. Each call can fail on its own.
SAVEPOINT num_infinity;
SELECT
  anon.generalize_numrange('Infinity') @> 'Infinity'::numeric AS contains_infinity,
  NOT isempty(anon.generalize_numrange('Infinity')) AS not_empty;
ROLLBACK TO SAVEPOINT num_infinity;

SAVEPOINT num_neginfinity;
SELECT
  anon.generalize_numrange('-Infinity') @> '-Infinity'::numeric AS contains_neginfinity,
  NOT isempty(anon.generalize_numrange('-Infinity')) AS not_empty;
ROLLBACK TO SAVEPOINT num_neginfinity;

SAVEPOINT num_nan;
SELECT
  anon.generalize_numrange('NaN') @> 'NaN'::numeric AS contains_nan,
  NOT isempty(anon.generalize_numrange('NaN')) AS not_empty;
ROLLBACK TO SAVEPOINT num_nan;

SELECT
  anon.generalize_numrange(0.36683) = numrange(0, 10) AS default_step,
  anon.generalize_numrange(0.32378, 1) = numrange(0, 1) AS step_one;

-- int4 and int8 near the type maximum
SAVEPOINT int4_overflow;
SELECT
  anon.generalize_int4range(2147483000, 1000) @> 2147483000 AS contains_input,
  anon.generalize_int4range(2147483000, 1000) @> 2147483647 AS contains_maxint,
  lower(anon.generalize_int4range(2147483000, 1000)) = 2147483000 AS lower_bound,
  upper_inf(anon.generalize_int4range(2147483000, 1000)) AS upper_inf,
  NOT isempty(anon.generalize_int4range(2147483000, 1000)) AS not_empty;
ROLLBACK TO SAVEPOINT int4_overflow;

SELECT
  anon.generalize_int4range(2147482000, 1000) = int4range(2147482000, 2147483000) AS finite_bucket,
  anon.generalize_int4range(42) = int4range(40, 50) AS default_bucket;

SAVEPOINT int8_overflow;
SELECT
  anon.generalize_int8range(9223372036854775800, 100) @> 9223372036854775800::bigint AS contains_input,
  anon.generalize_int8range(9223372036854775800, 100) @> 9223372036854775807::bigint AS contains_maxint,
  lower(anon.generalize_int8range(9223372036854775800, 100)) = 9223372036854775800::bigint AS lower_bound,
  upper_inf(anon.generalize_int8range(9223372036854775800, 100)) AS upper_inf,
  NOT isempty(anon.generalize_int8range(9223372036854775800, 100)) AS not_empty;
ROLLBACK TO SAVEPOINT int8_overflow;

SELECT
  anon.generalize_int8range(9223372036854775799, 100)
    = int8range(9223372036854775700, 9223372036854775800) AS finite_bucket;

-- A step that walks past the type limit omits the upper bound.
SAVEPOINT ts_limit;
SELECT
  anon.generalize_tsrange('294276-06-01'::timestamp, 'year') @> '294276-06-01'::timestamp AS contains_input,
  upper_inf(anon.generalize_tsrange('294276-06-01'::timestamp, 'year')) AS upper_inf,
  NOT isempty(anon.generalize_tsrange('294276-06-01'::timestamp, 'year')) AS not_empty;
ROLLBACK TO SAVEPOINT ts_limit;

SELECT
  anon.generalize_tsrange('294275-06-01'::timestamp, 'year')
    = tsrange('294275-01-01'::timestamp, '294276-01-01'::timestamp) AS finite_bucket;

SAVEPOINT tstz_limit;
SELECT
  anon.generalize_tstzrange('294276-06-01'::timestamptz, 'year') @> '294276-06-01'::timestamptz AS contains_input,
  upper_inf(anon.generalize_tstzrange('294276-06-01'::timestamptz, 'year')) AS upper_inf,
  NOT isempty(anon.generalize_tstzrange('294276-06-01'::timestamptz, 'year')) AS not_empty;
ROLLBACK TO SAVEPOINT tstz_limit;

SAVEPOINT date_past_timestamp;
SELECT
  anon.generalize_daterange('294276-06-01'::date, 'year')
    = daterange('294276-01-01'::date, '294277-01-01'::date) AS finite_bucket,
  anon.generalize_daterange('294276-06-01'::date, 'year') @> '294276-06-01'::date AS contains_input;
ROLLBACK TO SAVEPOINT date_past_timestamp;

SAVEPOINT date_type_limit;
SELECT
  anon.generalize_daterange('5874897-06-01'::date, 'year') @> '5874897-06-01'::date AS contains_input,
  upper_inf(anon.generalize_daterange('5874897-06-01'::date, 'year')) AS upper_inf,
  lower(anon.generalize_daterange('5874897-06-01'::date, 'year')) = '5874897-01-01'::date AS lower_bound,
  NOT isempty(anon.generalize_daterange('5874897-06-01'::date, 'year')) AS not_empty;
ROLLBACK TO SAVEPOINT date_type_limit;

SELECT
  anon.generalize_int4range(NULL) IS NULL AS int4_null,
  anon.generalize_int8range(NULL) IS NULL AS int8_null,
  anon.generalize_numrange(NULL) IS NULL AS num_null,
  anon.generalize_daterange(NULL) IS NULL AS date_null,
  anon.generalize_tsrange(NULL) IS NULL AS ts_null,
  anon.generalize_tstzrange(NULL) IS NULL AS tstz_null;

ROLLBACK;
