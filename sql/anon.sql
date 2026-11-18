
--------------------------------------------------------------------------------
-- Security First
--------------------------------------------------------------------------------

-- Untrusted users cannot do anything inside the anon schema
REVOKE ALL ON SCHEMA anon FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA anon FROM PUBLIC;
-- ...except calling the functions
GRANT USAGE ON SCHEMA anon TO PUBLIC;
-- other privileges will be granted below on a case-by-case basis


--
-- By default, masking filter functions must be trusted
-- and we only trust functions from the `anon` namespaces
--
SECURITY LABEL FOR anon ON SCHEMA anon IS 'TRUSTED';

--
-- In the same spirit, the functions below that are NOT masking functions,
-- (i.e. mostly internal functions of the masking engine) are labeled as
-- `UNSTRUSTED` to block users from using them in masking rules.
--

--
-- This extension will create views based on masking functions. These functions
-- will be run as with privileges of the owners of the views. This is prone
-- to search_path attacks: an untrusted user may be able to override some
-- functions and gain superuser privileges.
--
-- Therefore all functions should be defined with `SET search_path=''` even if
-- they are not SECURITY DEFINER.
--
-- More about this:
-- https://www.postgresql.org/docs/current/sql-createfunction.html#SQL-CREATEFUNCTION-SECURITY
-- https://www.cybertec-postgresql.com/en/abusing-security-definer-functions/
--

SET search_path='';

-------------------------------------------------------------------------------
-- TRUSTED pg_catalog functions
-------------------------------------------------------------------------------

-- Some pg_catalog functions, such as `pg_terminate_backend()`, should not be
-- used in masking rule. That's why the pg_catalog schema is not trusted by
-- by default. As we try to discourage users to mark it as TRUSTED, we provide
-- a simple way to trust some functions individually in order to allow usage of
-- some safe and useful functions.
--
-- Note: A function may have multiple definitions (e.g. `age(DATE,DATE)` and
-- `age(TIMESTAMP,TIMESTAMP)`). In such case, trusting one definition is
-- equivalent to trusting all of the definitions.
--
-- Obviously we're not trying to be exhaustive here. There's just too many
-- pg_catalog functions, but if you think a useful function is missing below,
-- please open a ticket.
--

SECURITY LABEL FOR anon ON FUNCTION pg_catalog.array_to_json(ANYARRAY) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.age(TIMESTAMP, TIMESTAMP) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.btrim(TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.concat(VARIADIC "any") IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.date_part(TEXT,TIMESTAMP) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.date_trunc(TEXT,TIMESTAMP) IS 'TRUSTED';
-- gen_random_uuid is not present in PG12, uncomment this in 2015
--SECURITY LABEL FOR anon ON FUNCTION pg_catalog.gen_random_uuid IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.json_build_array() IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.jsonb_build_array() IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.json_build_object() IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.jsonb_build_object() IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.json_object(TEXT[]) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.jsonb_object(TEXT[]) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.left(TEXT, INTEGER) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.length(TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.lower(TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.ltrim(TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.make_date(INT,INT,INT ) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.make_time(INT,INT,DOUBLE PRECISION) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.md5(TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.now() IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.random() IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.regexp_replace(TEXT,TEXT,TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.regexp_replace(TEXT,TEXT,TEXT,TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.repeat IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.replace(TEXT,TEXT,TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.right(TEXT,INTEGER) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.row_to_json(RECORD)  IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.rtrim(TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.substr(TEXT,INTEGER) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.to_char(TIMESTAMP,TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.to_date(TEXT,TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.to_json IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.to_jsonb IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.to_number(TEXT,TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.to_timestamp(TEXT,TEXT) IS 'TRUSTED';
SECURITY LABEL FOR anon ON FUNCTION pg_catalog.upper(TEXT) IS 'TRUSTED';

-- Display all the trusted functions
CREATE OR REPLACE VIEW anon.pg_trusted_functions
AS
  SELECT
    objnamespace::REGNAMESPACE AS schema,
    objname AS function
  FROM pg_seclabels
  WHERE upper(label) = 'TRUSTED'
  AND objtype='function'
  ORDER BY 1,2
;

-------------------------------------------------------------------------------
-- Common functions
-------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION anon.version()
RETURNS TEXT AS
$func$
  SELECT extversion FROM pg_extension WHERE extname='anon';
$func$
  LANGUAGE SQL
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;

-- Returns TRUE if the column exists in the table
CREATE OR REPLACE FUNCTION anon.column_exists(
  table_relid regclass,
  column_name NAME
)
RETURNS BOOLEAN
AS $func$
  SELECT count(attname)>0
  FROM pg_catalog.pg_attribute
  WHERE attrelid = table_relid
  AND attnum > 0 -- Ordinary columns are numbered from 1 up
  AND NOT attisdropped
  AND attname = column_name;
$func$
  LANGUAGE SQL
  STABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;


-- Returns a value or another value :)
--
-- This provides a shorter way to write conditional masking rules
--
-- See https://gitlab.com/dalibo/postgresql_anonymizer/-/issues/383#note_1676912245
--
CREATE OR REPLACE FUNCTION anon.ternary(
  condition BOOL,
  then_val ANYELEMENT,
  else_val ANYELEMENT)
RETURNS ANYELEMENT
AS $$
  SELECT CASE WHEN condition THEN then_val ELSE else_val END;
$$
LANGUAGE SQL
;


-- Return the default value of a given column
--
-- * relid : the relation id
-- * num   : the ordered number of the column
--
-- Introduced for version 2.0
--
CREATE OR REPLACE FUNCTION anon.get_attrdef(
    relid INT,
    num   INT
)
RETURNS TEXT
AS $$
    SELECT pg_catalog.pg_get_expr(adbin,adrelid)
    FROM pg_catalog.pg_attrdef
    WHERE adrelid=relid
    AND   adnum=num;
$$ LANGUAGE SQL STRICT;


-------------------------------------------------------------------------------
-- "on the fly" noise
-------------------------------------------------------------------------------

-- for numerical values
CREATE OR REPLACE FUNCTION anon.noise(
  noise_value ANYELEMENT,
  ratio DOUBLE PRECISION
)
 RETURNS ANYELEMENT
AS $func$
DECLARE
  res ALIAS FOR $0;
  ran float;
BEGIN
  ran = (2.0 * random() - 1.0) * ratio;
  SELECT (noise_value * (1.0 - ran))::ANYELEMENT
    INTO res;
  RETURN res;
EXCEPTION
  WHEN numeric_value_out_of_range THEN
    SELECT (noise_value * (1.0 + ran))::ANYELEMENT
      INTO res;
    RETURN res;
END;
$func$
  LANGUAGE plpgsql
  VOLATILE
  PARALLEL UNSAFE -- because of the EXCEPTION
  SECURITY INVOKER
  SET search_path='';

-- for time and timestamp values
CREATE OR REPLACE FUNCTION anon.dnoise(
  noise_value ANYELEMENT,
  noise_range INTERVAL
)
 RETURNS ANYELEMENT
AS $func$
DECLARE
  res ALIAS FOR $0;
  ran INTERVAL;
BEGIN
  ran = (2.0 * random() - 1.0) * noise_range;
  SELECT (noise_value + ran)::ANYELEMENT
    INTO res;
  RETURN res;
EXCEPTION
  WHEN datetime_field_overflow THEN
    SELECT (noise_value - ran)::ANYELEMENT
      INTO res;
    RETURN res;
END;
$func$
  LANGUAGE plpgsql
  VOLATILE
  PARALLEL UNSAFE -- because of the EXCEPTION
  SECURITY INVOKER
  SET search_path=''
;


-------------------------------------------------------------------------------
-- Shuffle
-------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION anon.shuffle_column(
  shuffle_table regclass,
  shuffle_column NAME,
  primary_key NAME
)
RETURNS BOOLEAN
AS $func$
BEGIN
  IF NOT anon.column_exists(shuffle_table,shuffle_column) THEN
    RAISE EXCEPTION 'Column "%" does not exist in table "%".',
                  shuffle_column,
                  shuffle_table;
    RETURN FALSE;
  END IF;

  -- Stop if primary_key does not exist
  IF NOT anon.column_exists(shuffle_table,primary_key) THEN
    RAISE EXCEPTION 'Column "%" does not exist in table "%".',
                  primary_key,
                  shuffle_table;
    RETURN FALSE;
  END IF;

  -- shuffle
  EXECUTE format('
  WITH s1 AS (
    -- shuffle the primary key
    SELECT row_number() over (order by random()) n,
           %3$I AS pkey
    FROM %1$s
  ),
  s2 AS (
    -- shuffle the column
    SELECT row_number() over (order by random()) n,
           %2$I AS val
    FROM %1$s
  )
  UPDATE %1$s
  SET %2$I = s2.val
  FROM s1 JOIN s2 ON s1.n = s2.n
  WHERE %3$I = s1.pkey;
  ', shuffle_table, shuffle_column, primary_key);
  RETURN TRUE;
END;
$func$
  LANGUAGE plpgsql
  VOLATILE
  PARALLEL UNSAFE -- because of UPDATE
  SECURITY INVOKER
; --SET search_path='';




-------------------------------------------------------------------------------
-- Discovery / Scanning
-------------------------------------------------------------------------------

-- https://labkey.med.ualberta.ca/labkey/_webdav/REDCap%20Support/@wiki/identifiers/identifiers.html?listing=html

CREATE TABLE anon.identifiers_category(
  name TEXT UNIQUE NOT NULL,
  direct_identifier BOOLEAN,
  anon_function TEXT
);

ALTER TABLE anon.identifiers_category
  CLUSTER ON identifiers_category_name_key;
GRANT SELECT ON TABLE anon.identifiers_category TO PUBLIC;
COMMENT ON TABLE anon.identifiers_category
IS 'Generic identifiers categories based the HIPAA classification';


CREATE TABLE anon.identifier(
  lang TEXT,
  attname TEXT,
  fk_identifiers_category TEXT,
  PRIMARY KEY(attname,lang),
  FOREIGN KEY (fk_identifiers_category)
    REFERENCES anon.identifiers_category(name)
);

ALTER TABLE anon.identifier
  CLUSTER ON identifier_pkey;
GRANT SELECT ON TABLE anon.identifier TO PUBLIC;
COMMENT ON TABLE anon.identifier
IS 'Dictionnary of common identifiers field names';

CREATE OR REPLACE FUNCTION anon.detect(
  dict_lang TEXT DEFAULT 'en_US'
)
RETURNS TABLE (
  table_name REGCLASS,
  column_name NAME,
  identifiers_category TEXT,
  direct BOOLEAN
)
AS $$
BEGIN
  IF not anon.is_initialized() THEN
    RAISE NOTICE 'The dictionary of identifiers is not present.'
      USING HINT = 'You probably need to run ''SELECT anon.init()'' ';
  END IF;

RETURN QUERY SELECT
  a.attrelid::regclass,
  a.attname,
  ic.name,
  ic.direct_identifier
FROM pg_catalog.pg_attribute a
JOIN anon.identifier fn
  ON lower(a.attname) = fn.attname
JOIN anon.identifiers_category ic
  ON fn.fk_identifiers_category = ic.name
JOIN pg_catalog.pg_class c
  ON c.oid = a.attrelid
WHERE fn.lang = dict_lang
  AND c.relnamespace IN ( -- exclude the extension tables and the catalog
        SELECT oid
        FROM pg_catalog.pg_namespace
        -- "_" matches any character in LIKE. Escape it so only the
        -- reserved "pg_" prefix is skipped (pg_catalog, pg_toast, pg_temp).
        WHERE nspname NOT LIKE 'pg\_%'
        AND nspname NOT IN  (
          'information_schema',
          'gp_toolkit',
          'anon'
        )
      )
  -- tables, partitioned tables, views, materialized views and foreign tables
  AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
;
END;
$$
  LANGUAGE plpgsql
  PARALLEL SAFE
  STABLE
;


-------------------------------------------------------------------------------
-- Partial Scrambling
-------------------------------------------------------------------------------

-- partial('abcdefgh',1,'xxxx',3) will return 'axxxxfgh';
CREATE OR REPLACE FUNCTION anon.partial(
  ov TEXT,
  prefix INT,
  padding TEXT,
  suffix INT
)
RETURNS TEXT AS $$
  SELECT substring(ov FROM 1 FOR prefix)
      || padding
      || substring(ov FROM (length(ov)-suffix+1) FOR suffix);
$$
  LANGUAGE SQL
  IMMUTABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;

--
-- partial_email('daamien@gmail.com') will become 'da******@gm******.com'
--
CREATE OR REPLACE FUNCTION anon.partial_email(
  ov TEXT
)
RETURNS TEXT AS $$
-- This is an oversimplistic way to scramble an email address
-- The main goal is to avoid any complex regexp
-- by splitting the job into simpler tasks
  SELECT substring(regexp_replace(ov, '@.*', '') FROM 1 FOR 2) -- da
      || '******'
      || '@'
      || substring(regexp_replace(ov, '.*@', '') FROM 1 FOR 2) -- gm
      || '******'
      || '.'
      || regexp_replace(ov, '.*\.', '') -- com
  ;
$$
  LANGUAGE SQL
  IMMUTABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;


-------------------------------------------------------------------------------
-- Masking Rules Management
-- This is the common metadata used by the 3 main features :
-- anonymize(), dump() and dynamic masking engine
-------------------------------------------------------------------------------


CREATE OR REPLACE FUNCTION anon.get_schema(t TEXT)
RETURNS TEXT
AS $$
  SELECT pg_catalog.quote_ident(a[array_upper(a, 1)-1])
  FROM pg_catalog.parse_ident(t) AS a;
$$
  LANGUAGE SQL
  IMMUTABLE
  STRICT
  PARALLEL SAFE
;



CREATE OR REPLACE FUNCTION anon.get_relname(t TEXT)
RETURNS TEXT
AS $$
  SELECT pg_catalog.quote_ident(a[array_upper(a, 1)])
  FROM pg_catalog.parse_ident(t) AS a;
$$
  LANGUAGE SQL
  IMMUTABLE
  STRICT
  PARALLEL SAFE
;


-- List of all the masked columns
CREATE OR REPLACE VIEW anon.pg_masking_rules AS
WITH const AS (
  SELECT
    -- #" is the escape-double-quote separator
    '%MASKED +WITH +FUNCTION +#"%#(%#)#"%'::TEXT
      AS pattern_mask_column_function,
    'MASKED +WITH +VALUE +#"%#" ?'::TEXT
      AS pattern_mask_column_value
),
rules_from_default AS (
SELECT
  c.oid AS attrelid,
  a.attnum  AS attnum,
  c.relnamespace::REGNAMESPACE,
  c.relname,
  a.attname,
  pg_catalog.format_type(a.atttypid, a.atttypmod),
  NULL AS col_description,
  NULL AS masking_function,
  anon.masking_value_for_column(c.oid,a.attnum,'anon') AS masking_value,
  0 AS priority -- lowest priority for the default value
FROM pg_catalog.pg_class c
JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
JOIN pg_catalog.pg_attribute a ON a.attrelid = c.oid
LEFT JOIN pg_catalog.pg_attrdef d ON (a.attrelid, a.attnum) = (d.adrelid, d.adnum)
WHERE a.attnum > 0
-- gp_toolkit is WHPG's own system schema
AND n.nspname NOT IN ('information_schema', 'pg_catalog', 'pg_toast','anon','gp_toolkit')
AND NOT a.attisdropped
AND pg_catalog.current_setting('anon.privacy_by_default')::BOOLEAN
),
rules_from_seclabels AS (
SELECT
  sl.objoid AS attrelid,
  sl.objsubid  AS attnum,
  c.relnamespace::REGNAMESPACE,
  c.relname,
  a.attname,
  pg_catalog.format_type(a.atttypid, a.atttypmod),
  sl.label AS col_description,
  trim(substring( sl.label FROM k.pattern_mask_column_function FOR '#'))
    AS masking_function,
  trim(substring(sl.label FROM k.pattern_mask_column_value FOR '#'))
    AS masking_value,
  100 AS priority -- high priority for the security label syntax
FROM const k,
     pg_catalog.pg_seclabel sl
JOIN pg_catalog.pg_class c ON sl.classoid = c.tableoid AND sl.objoid = c.oid
JOIN pg_catalog.pg_attribute a ON a.attrelid = c.oid AND sl.objsubid = a.attnum
WHERE a.attnum > 0
--  TODO : Filter out the catalog tables
AND NOT a.attisdropped
AND (   sl.label SIMILAR TO k.pattern_mask_column_function ESCAPE '#'
    OR  sl.label SIMILAR TO k.pattern_mask_column_value ESCAPE '#'
    )
AND sl.provider = 'anon' -- this is hard-coded in anon.c
),
rules_from_all AS (
SELECT * FROM rules_from_default
UNION
SELECT * FROM rules_from_seclabels
)
-- DISTINCT will keep just the 1st rule for each column based on priority,
SELECT
  DISTINCT ON (attrelid, attnum) *,
  COALESCE(masking_function,masking_value) AS masking_filter,
  (
    -- Aggregate with count and bool_and to handle the cases
    -- when the schema is not declared
    SELECT COUNT(label)>0 and bool_and(label='TRUSTED')
    FROM pg_seclabel sl,
         anon.get_function_schema(masking_function) f("schema")
    WHERE f.schema != ''
    AND   sl.objoid=f.schema::REGNAMESPACE
  ) AS trusted_schema

FROM rules_from_all
ORDER BY attrelid, attnum, priority DESC
;

GRANT SELECT ON anon.pg_masking_rules TO PUBLIC;

--
-- Unmask all the role at once
--
CREATE OR REPLACE FUNCTION anon.remove_masks_for_all_columns(
  policy TEXT DEFAULT 'anon'
)
RETURNS BOOLEAN AS
$$
DECLARE
  r RECORD;
BEGIN
  FOR r IN SELECT mr.relnamespace, mr.relname, mr.attname
           FROM anon.pg_masking_rules mr
           JOIN pg_catalog.pg_class c ON c.oid = mr.attrelid
           WHERE c.relnamespace != 'pg_catalog'::REGNAMESPACE::OID
           AND   c.relnamespace != 'anon'::REGNAMESPACE::OID

  LOOP
    EXECUTE format('SECURITY LABEL FOR %I ON COLUMN %I.%I.%I IS NULL',
                    policy,
                    r.relnamespace,
                    r.relname,
                    r.attname
    );
  END LOOP;
  RETURN TRUE;
END
$$
  LANGUAGE plpgsql
  PARALLEL UNSAFE -- because of SECURITY LABEL
  SECURITY INVOKER
  SET search_path=''
;
SECURITY LABEL FOR anon ON FUNCTION anon.remove_masks_for_all_columns IS 'UNTRUSTED';

-- Compatibility with version 0.3 and earlier
CREATE OR REPLACE VIEW anon.pg_masks AS
SELECT * FROM anon.pg_masking_rules
;

-------------------------------------------------------------------------------
-- Generalization
-------------------------------------------------------------------------------

-- ADD TEST IN FILES:
--   * tests/sql/generalization.sql

-- Transform an integer into a range of integer.
-- The next bound is computed in bigint so a value near the top of int4
-- does not overflow. When that bound does not fit, the bucket is [lower,).
CREATE OR REPLACE FUNCTION anon.generalize_int4range(
  val INTEGER,
  step INTEGER default 10
)
RETURNS INT4RANGE
AS $$
SELECT CASE
  WHEN step > 0
   AND ((val::BIGINT / step::BIGINT) + 1) * step::BIGINT
       NOT BETWEEN -2147483648::BIGINT AND 2147483647::BIGINT
  THEN int4range(val / step * step, NULL)
  ELSE int4range(
    val / step * step,
    ((val / step) + 1) * step
  )
END
$$
  LANGUAGE SQL
  RETURNS NULL ON NULL INPUT
  IMMUTABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;

-- Transform a bigint into a range of bigint.
-- div() is truncating division in numeric, which can hold the next bound.
CREATE OR REPLACE FUNCTION anon.generalize_int8range(
  val BIGINT,
  step BIGINT DEFAULT 10
)
RETURNS INT8RANGE
AS $$
  SELECT CASE
    WHEN step > 0
     AND (
       (div(val::NUMERIC, step::NUMERIC) + 1) * step::NUMERIC
         > 9223372036854775807::NUMERIC
       OR (div(val::NUMERIC, step::NUMERIC) + 1) * step::NUMERIC
         < -9223372036854775808::NUMERIC
     )
    THEN int8range(val / step * step, NULL)
    ELSE int8range(
      val / step * step,
      ((val / step) + 1) * step
    )
  END
$$
  LANGUAGE SQL
  RETURNS NULL ON NULL INPUT
  IMMUTABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;

-- Transform a numeric into a range of numeric.
-- Infinity and NaN cannot be cast to integer; each is its own singleton.
CREATE OR REPLACE FUNCTION anon.generalize_numrange(
  val NUMERIC,
  step INTEGER DEFAULT 10
)
RETURNS NUMRANGE
AS $$
SELECT CASE
  WHEN val = 'Infinity'::NUMERIC
    OR val = '-Infinity'::NUMERIC
    OR val = 'NaN'::NUMERIC THEN
    numrange(val, val, '[]')
  ELSE (
    SELECT numrange(lower(r)::NUMERIC, upper(r)::NUMERIC)
    FROM (SELECT anon.generalize_int4range(val::INTEGER, step) AS r) s
  )
END
$$
  LANGUAGE SQL
  RETURNS NULL ON NULL INPUT
  IMMUTABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;

-- Transform a timestamp with out timezone (ts) into a range of ts
-- the `step` option can have the following values
--        microseconds,milliseconds,second,minute,hour,day,week,
--        month,year,decade,century,millennium
-- Infinite inputs are an inclusive singleton: the default [) bounds would
-- make [infinity, infinity) empty. A truncated bound past the timestamp
-- limit is omitted instead of adding an interval that cannot be represented.
CREATE OR REPLACE FUNCTION anon.generalize_tsrange(
  val TIMESTAMP WITHOUT TIME ZONE,
  step TEXT DEFAULT 'decade'
)
RETURNS TSRANGE
AS $$
SELECT CASE
  WHEN val = 'infinity'::TIMESTAMP WITHOUT TIME ZONE
    OR val = '-infinity'::TIMESTAMP WITHOUT TIME ZONE THEN
    tsrange(val, val, '[]')
  WHEN date_trunc(step, val) >
       (
         timestamp '294276-12-31 23:59:59.999999'
         - ('1 ' || step)::INTERVAL
       ) THEN
    tsrange(date_trunc(step, val)::TIMESTAMP WITHOUT TIME ZONE, NULL)
  ELSE tsrange(
    date_trunc(step, val)::TIMESTAMP WITHOUT TIME ZONE,
    date_trunc(step, val)::TIMESTAMP WITHOUT TIME ZONE + ('1 ' || step)::INTERVAL
  )
END
$$
  LANGUAGE SQL
  RETURNS NULL ON NULL INPUT
  IMMUTABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;

-- tstzrange
CREATE OR REPLACE FUNCTION anon.generalize_tstzrange(
  val TIMESTAMP WITH TIME ZONE,
  step TEXT DEFAULT 'decade'
)
RETURNS TSTZRANGE
AS $$
SELECT CASE
  WHEN val = 'infinity'::TIMESTAMP WITH TIME ZONE
    OR val = '-infinity'::TIMESTAMP WITH TIME ZONE THEN
    tstzrange(val, val, '[]')
  WHEN date_trunc(step, val) >
       (
         timestamptz '294276-12-31 23:59:59.999999+00'
         - ('1 ' || step)::INTERVAL
       ) THEN
    tstzrange(date_trunc(step, val), NULL)
  ELSE tstzrange(
    date_trunc(step, val),
    date_trunc(step, val) + ('1 ' || step)::INTERVAL
  )
END
$$
  LANGUAGE SQL
  RETURNS NULL ON NULL INPUT
  IMMUTABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;

-- daterange — Range of date
-- Dates extend past the timestamp limit, so a bucket whose upper bound is
-- still a valid date is built with calendar arithmetic. Past the date limit
-- the upper bound is omitted. Infinity is an inclusive singleton because
-- daterange_canonical does not adjust infinite bounds, and [) would be empty.
CREATE OR REPLACE FUNCTION anon.generalize_daterange(
  val DATE,
  step TEXT DEFAULT 'decade'
)
RETURNS DATERANGE
AS $$
WITH iv AS (
  SELECT ('1 ' || step)::INTERVAL AS step_iv
),
parts AS (
  SELECT
    (EXTRACT(YEAR FROM step_iv) * 12 + EXTRACT(MONTH FROM step_iv))::BIGINT AS step_months,
    EXTRACT(DAY FROM step_iv)::BIGINT AS step_days
  FROM iv
),
chosen AS (
  SELECT
    CASE
      WHEN val = 'infinity'::DATE OR val = '-infinity'::DATE THEN 'infinite'
      WHEN val > DATE '294276-12-31' THEN 'calendar'
      WHEN date_trunc(step, val::TIMESTAMP)
           > timestamp '294276-12-31 23:59:59.999999'
             - (SELECT step_iv FROM iv)
        THEN 'truncated'
      ELSE 'ordinary'
    END AS kind
),
bounds AS (
  SELECT
    CASE kind
      WHEN 'infinite' THEN val
      WHEN 'ordinary' THEN date_trunc(step, val)::DATE
      WHEN 'truncated' THEN date_trunc(step, val)::DATE
      ELSE
        CASE
          WHEN step_months = 0 AND step_days = 7 THEN
            val - (EXTRACT(ISODOW FROM val)::INT - 1)
          WHEN step_months = 0 THEN val
          WHEN step_months = 1 THEN
            make_date(EXTRACT(YEAR FROM val)::INT, EXTRACT(MONTH FROM val)::INT, 1)
          WHEN step_months = 12 THEN
            make_date(EXTRACT(YEAR FROM val)::INT, 1, 1)
          WHEN step_months = 120 THEN
            make_date((EXTRACT(YEAR FROM val)::INT / 10) * 10, 1, 1)
          WHEN step_months = 1200 THEN
            make_date(((EXTRACT(YEAR FROM val)::INT + 99) / 100) * 100 - 99, 1, 1)
          WHEN step_months = 12000 THEN
            make_date(((EXTRACT(YEAR FROM val)::INT + 999) / 1000) * 1000 - 999, 1, 1)
        END
    END AS lower_d,
    kind,
    step_months,
    step_days
  FROM chosen, parts
),
upper_bound AS (
  SELECT
    CASE
      WHEN kind = 'infinite' THEN lower_d
      WHEN kind = 'ordinary' THEN
        (date_trunc(step, val) + (SELECT step_iv FROM iv))::DATE
      WHEN step_months = 0 AND step_days = 0 THEN lower_d
      WHEN step_months = 0 THEN
        CASE
          WHEN (DATE '5874897-12-31' - lower_d) < step_days THEN NULL
          ELSE lower_d + step_days::INT
        END
      WHEN (
        (
          EXTRACT(YEAR FROM lower_d)::BIGINT * 12
          + EXTRACT(MONTH FROM lower_d)::BIGINT
          - 1
          + step_months
        ) / 12
      ) > 5874897 THEN NULL
      ELSE make_date(
        ((
          EXTRACT(YEAR FROM lower_d)::BIGINT * 12
          + EXTRACT(MONTH FROM lower_d)::BIGINT
          - 1
          + step_months
        ) / 12)::INT,
        ((
          EXTRACT(YEAR FROM lower_d)::BIGINT * 12
          + EXTRACT(MONTH FROM lower_d)::BIGINT
          - 1
          + step_months
        ) % 12 + 1)::INT,
        1
      )
    END AS upper_d,
    lower_d,
    kind
  FROM bounds
)
SELECT
  CASE
    WHEN kind = 'infinite' THEN daterange(lower_d, lower_d, '[]')
    WHEN upper_d IS NULL THEN daterange(lower_d, NULL)
    ELSE daterange(lower_d, upper_d)
  END
FROM upper_bound
$$
  LANGUAGE SQL
  RETURNS NULL ON NULL INPUT
  PARALLEL SAFE
  IMMUTABLE
  SECURITY INVOKER
  SET search_path=''
;

-------------------------------------------------------------------------------
-- Risk Evaluation
-------------------------------------------------------------------------------

-- ADD TEST IN FILES:
--   * tests/sql/k_anonymity.sql

-- This is an attempt to implement various anonymity assessment methods.
-- These functions should be used with care.

CREATE OR REPLACE VIEW anon.pg_identifiers AS
WITH const AS (
  SELECT
    '%(quasi|indirect) identifier%'::TEXT AS pattern_indirect_identifier
)
SELECT
  sl.objoid AS attrelid,
  sl.objsubid  AS attnum,
  c.relname,
  a.attname,
  pg_catalog.format_type(a.atttypid, a.atttypmod),
  sl.label AS col_description,
  lower(sl.label) SIMILAR TO k.pattern_indirect_identifier ESCAPE '#'  AS indirect_identifier,
  100 AS priority -- high priority for the security label syntax
FROM const k,
     pg_catalog.pg_seclabel sl
JOIN pg_catalog.pg_class c ON sl.classoid = c.tableoid AND sl.objoid = c.oid
JOIN pg_catalog.pg_attribute a ON a.attrelid = c.oid AND sl.objsubid = a.attnum
WHERE a.attnum > 0
--  TODO : Filter out the catalog tables
AND NOT a.attisdropped
AND lower(sl.label) SIMILAR TO k.pattern_indirect_identifier ESCAPE '#'
AND sl.provider = pg_catalog.current_setting('anon.k_anonymity_provider')
;


-- see https://en.wikipedia.org/wiki/K-anonymity
CREATE OR REPLACE FUNCTION  anon.k_anonymity(
  relid REGCLASS
)
RETURNS INTEGER
AS $$
DECLARE
  identifiers TEXT;
  result INTEGER;
BEGIN
  SELECT pg_catalog.string_agg(pg_catalog.quote_ident(attname),',')
  INTO identifiers
  FROM anon.pg_identifiers
  -- WHPG: compare OIDs. Casting every relname to REGCLASS fails on internal
  -- relations whose unqualified name is not resolvable (gp_toolkit.__gp_*).
  WHERE attrelid = relid::OID;

  IF identifiers IS NULL THEN
    RAISE WARNING 'There is no identifier declared for relation ''%''.',
                  relid::REGCLASS
    USING HINT = 'Use `SECURITY LABEL FOR k_anonymity [...]` to declare '
              || 'which columns are indirect identifiers.';
    RETURN NULL;
  END IF;

  EXECUTE format(E'
    SELECT min(c) AS k_anonymity
    FROM (
      SELECT COUNT(*) as c
      FROM %s
      GROUP BY %s
    ) AS k;
  ',
  relid::REGCLASS,
  identifiers
  )
  INTO result;
  RETURN result;
END
$$
  LANGUAGE plpgsql
  STABLE
  PARALLEL SAFE
  SECURITY INVOKER
; --SET search_path='';

-- TODO : https://en.wikipedia.org/wiki/L-diversity

-- TODO : https://en.wikipedia.org/wiki/T-closeness

-- List all rules for the configured providers in a detailed manner
--
-- We use pg_seclabel instead of pg_seclabels because the second adds the schema
-- name in the fullname only for relation and columns that are not visible. We
-- want it all the time, so that if we generate a SECLABEL from this view it
-- just works, event if the search_path is different.
--
-- We have to use pg_get_function_identity_arguments() instead of
-- pg_get_function_arguments() to get the fullname of functions because the
-- seconds adds the DEFAULT values which cannot be used in a SECURITY LABEL
-- declaration.
CREATE OR REPLACE VIEW anon.seclabels AS
  -- Tables
  SELECT l.objoid,
         rel.relname AS objname,
         CASE
            WHEN rel.relkind = ANY (ARRAY['r'::"char", 'p'::"char"]) THEN 'table'::text
            WHEN rel.relkind = 'v'::"char" THEN 'view'::text
            WHEN rel.relkind = 'm'::"char" THEN 'materialized view'::text
            WHEN rel.relkind = 'f'::"char" THEN 'foreign table'::text
            ELSE 'not supported'::text
         END AS objtype,
         NULL::int AS objsubid,
         NULL::text AS objsubname,
         NULL::text AS objsubtype,
         nsp.oid AS objnamespaceoid,
         nsp.nspname AS objnamespace,
         (quote_ident(nsp.nspname::text) || '.'::text) || quote_ident(rel.relname::text) AS full_objname,
         NULL::text[] AS argtypes,
         l.provider,
         l.label,
         NULL::text AS privacy_by_default
    FROM pg_seclabel l
         JOIN pg_class rel ON l.classoid = rel.tableoid AND l.objoid = rel.oid
         JOIN pg_namespace nsp ON rel.relnamespace = nsp.oid
   WHERE l.objsubid = 0
     AND provider = ANY (anon.list_masking_policies())
     AND rel.relkind != 'S' -- sequences dont make much sense

  UNION ALL

  -- Columns
  SELECT l.objoid,
         rel.relname AS objname,
         CASE
            WHEN rel.relkind = ANY (ARRAY['r'::"char", 'p'::"char"]) THEN 'table'::text
            WHEN rel.relkind = 'v'::"char" THEN 'view'::text
            WHEN rel.relkind = 'm'::"char" THEN 'materialized view'::text
            WHEN rel.relkind = 'f'::"char" THEN 'foreign table'::text
            ELSE 'not supported'::text
         END AS objtype,
         l.objsubid,
         att.attname::text AS objsubname,
         'column'::text AS objsubtype,
         nsp.oid AS objnamespaceoid,
         nsp.nspname AS objnamespace,
         (quote_ident(nsp.nspname::text) || '.'::text) || quote_ident(rel.relname::text) || '.' || quote_ident(att.attname::text) AS full_objname,
         NULL::text[] AS argtypes,
         l.provider,
         l.label,
         NULL::text AS privacy_by_default
    FROM pg_seclabel l
         JOIN pg_class rel ON l.classoid = rel.tableoid AND l.objoid = rel.oid
         JOIN pg_attribute att ON rel.oid = att.attrelid AND l.objsubid = att.attnum
         JOIN pg_namespace nsp ON rel.relnamespace = nsp.oid
   WHERE l.objsubid <> 0
     AND provider = ANY (anon.list_masking_policies())
     AND NOT att.attisdropped

  UNION ALL

  -- Columns masked by the privacy by default feature
  SELECT rel.oid,
         rel.relname AS objname,
         CASE
            WHEN rel.relkind = ANY (ARRAY['r'::"char", 'p'::"char"]) THEN 'table'::text
            WHEN rel.relkind = 'v'::"char" THEN 'view'::text
            WHEN rel.relkind = 'm'::"char" THEN 'materialized view'::text
            WHEN rel.relkind = 'f'::"char" THEN 'foreign table'::text
            ELSE 'not supported'::text
         END AS objtype,
         att.attnum AS objsubid,
         att.attname::text AS objsubname,
         'column'::text AS objsubtype,
         nsp.oid AS objnamespaceoid,
         nsp.nspname AS objnamespace,
         (quote_ident(nsp.nspname::text) || '.'::text) || quote_ident(rel.relname::text) || '.' || quote_ident(att.attname::text) AS full_objname,
         NULL::text[] AS argtypes,
         lmp.provider AS provider,
         NULL::text AS label,
         coalesce(pbd, 'NULL') AS privacy_by_default
    FROM pg_class rel
         JOIN pg_attribute att ON rel.oid = att.attrelid
         JOIN pg_namespace nsp ON rel.relnamespace = nsp.oid
         LEFT OUTER JOIN pg_catalog.pg_attrdef def ON (att.attrelid, att.attnum) = (def.adrelid, def.adnum)
         LEFT JOIN LATERAL pg_get_expr(def.adbin, def.adrelid) AS pbd ON TRUE
         JOIN unnest(anon.list_masking_policies()) AS lmp(provider) ON TRUE
         LEFT OUTER JOIN pg_seclabel l ON att.attrelid = l.objoid AND att.attnum = l.objsubid AND l.provider = lmp.provider
   WHERE pg_catalog.current_setting('anon.privacy_by_default')::BOOLEAN
     AND l.objsubid IS NULL                   -- there is no mask
     AND att.attnum > 0                       -- it's not a system attribute
     AND nsp.nspname NOT IN ('information_schema', 'pg_catalog', 'pg_toast', 'anon', 'gp_toolkit')
     AND NOT att.attisdropped

  UNION ALL


  -- Functions
  SELECT l.objoid,
         pro.proname AS objname,
         CASE pro.prokind
             WHEN 'f'::"char" THEN 'function'::text
             ELSE 'not supported'::text
         END AS objtype,
         NULL::int AS objsubid,
         NULL::text AS objsubname,
         NULL::text AS objsubtype,
         nsp.oid AS objnamespaceoid,
         nsp.nspname AS objnamespace,
         quote_ident(nsp.nspname::text) || '.'::text || quote_ident(pro.proname::text) || '('::text || pg_get_function_identity_arguments(pro.oid) || ')'::text AS full_objname,
         -- ordered argument types (WITH ORDINALITY keeps the parameter order,
         -- which array_agg(unnest(...)) does not guarantee)
         ARRAY(
             SELECT a.t::regtype::text
               FROM unnest(pro.proargtypes) WITH ORDINALITY AS a(t, ord)
              ORDER BY a.ord
         ) AS argtypes,
         l.provider,
         l.label,
         NULL::text AS privacy_by_default
    FROM pg_seclabel l
         JOIN pg_proc pro ON l.classoid = pro.tableoid AND l.objoid = pro.oid
         JOIN pg_namespace nsp ON pro.pronamespace = nsp.oid
   WHERE l.objsubid = 0
     AND provider = ANY (anon.list_masking_policies())

  UNION ALL

  -- Schema
  SELECT l.objoid,
         nsp.nspname as objname,
         'schema'::text AS objtype,
         NULL::int AS objsubid,
         NULL::text AS objsubname,
         NULL::text AS objsubtype,
         nsp.oid AS objnamespaceoid,
         nsp.nspname AS objnamespace,
         quote_ident(nsp.nspname::text) AS full_objname,
         NULL::text[] AS argtypes,
         l.provider,
         l.label,
         NULL::text AS privacy_by_default
    FROM pg_seclabel l
         JOIN pg_namespace nsp ON l.classoid = nsp.tableoid AND l.objoid = nsp.oid
   WHERE l.objsubid = 0
     AND provider = ANY (anon.list_masking_policies())

  UNION ALL

  -- Database
  SELECT l.objoid,
         dat.datname AS objname,
         'database'::text AS objtype,
         NULL::int AS objsubid,
         NULL::text AS objsubname,
         NULL::text AS objsubtype,
         NULL::oid AS objnamespaceoid,
         NULL::name AS objnamespace,
         quote_ident(dat.datname::text) AS objname,
         NULL::text[] AS argtypes,
         l.provider,
         l.label,
         NULL::text AS privacy_by_default
    FROM pg_shseclabel l
        JOIN pg_database dat ON l.classoid = dat.tableoid AND l.objoid = dat.oid

  UNION ALL

  -- Roles
  SELECT l.objoid,
         rol.rolname AS objname,
         'role'::text AS objtype,
         NULL::int AS objsubid,
         NULL::text AS objsubname,
         NULL::text AS objsubtype,
         NULL::oid AS objnamespaceoid,
         NULL::name AS objnamespace,
         quote_ident(rol.rolname::text) AS full_objname,
         NULL::text[] AS argtypes,
         l.provider,
         l.label,
         NULL::text AS privacy_by_default
    FROM pg_shseclabel l
        JOIN pg_authid rol ON l.classoid = rol.tableoid AND l.objoid = rol.oid
   WHERE provider = ANY (anon.list_masking_policies())
;

-- List all rules for the configured providers in concise way
--
-- Note: objsubtype can be either column or NULL so it's safe to coalesce
CREATE OR REPLACE VIEW anon.all_rules AS
  SELECT provider,
         coalesce(objsubtype, objtype) AS objtype,
         full_objname,
         coalesce(label, privacy_by_default) AS label,
         (label IS NULL AND privacy_by_default IS NOT NULL) AS from_privacy_by_default
    FROM anon.seclabels;

-- List all system rules set by PostgreSQL Anonymizer or in the pg_catalog
-- namespace
CREATE OR REPLACE VIEW anon.sys_rules AS
  SELECT provider,
         coalesce(objsubtype, objtype) AS objtype,
         full_objname,
         coalesce(label, privacy_by_default) AS label,
         (label IS NULL AND privacy_by_default IS NOT NULL) AS from_privacy_by_default
    FROM anon.seclabels
   WHERE objnamespaceoid::oid = ANY (ARRAY['anon'::regnamespace, 'pg_catalog'::regnamespace]::oid[]);

-- List all user defined rules
CREATE OR REPLACE VIEW anon.user_rules AS
  SELECT provider,
         coalesce(objsubtype, objtype) AS objtype,
         full_objname,
         coalesce(label, privacy_by_default) AS label,
         (label IS NULL AND privacy_by_default IS NOT NULL) AS from_privacy_by_default
    FROM anon.seclabels
   WHERE objnamespaceoid != ALL (ARRAY['anon'::regnamespace, 'pg_catalog'::regnamespace]::oid[])
      OR objnamespaceoid IS NULL; -- roles have no schema


GRANT SELECT ON anon.seclabels TO PUBLIC;
GRANT SELECT ON anon.all_rules TO PUBLIC;
GRANT SELECT ON anon.user_rules TO PUBLIC;
GRANT SELECT ON anon.sys_rules TO PUBLIC;

RESET search_path;
