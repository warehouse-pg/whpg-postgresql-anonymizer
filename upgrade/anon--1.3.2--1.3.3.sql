-- Upgrade from 1.3.2 to 1.3.3
--
-- The fake_*, pseudo_* and lorem_ipsum functions no longer read the
-- anon.<table> tables; they take their values from the anon.fake_data_<table>()
-- functions that anon.init() fills. The definitions below are the ones of
-- anon.sql for this version. A database that is already initialized gets its
-- data functions filled at the end, so no new anon.init() is needed.

\echo Use "ALTER EXTENSION anon UPDATE TO '1.3.3'" to load this file. \quit

-------------------------------------------------------------------------------
-- Fake Data as functions
-------------------------------------------------------------------------------

-- The fake_*, pseudo_* and lorem_ipsum functions do not read the tables
-- above. They take their values from the functions below, whose bodies hold
-- the values of the corresponding table as an array literal. The bodies live
-- in pg_proc, a catalog that every WarehousePG segment has a copy of, so
-- masking expressions built from them can run on any slice of a query plan:
-- a segment may not read a regular table from inside a function, and the
-- coordinator holds no copy of a replicated one.
--
-- anon.init() fills the bodies after loading the CSV files and anon.reset()
-- empties them again. Until then they return NULL, which the callers turn
-- into the usual "not initialized" notice. The functions are IMMUTABLE so
-- that the planner folds a call into a constant once per plan instead of
-- rebuilding the array for every row.

CREATE OR REPLACE FUNCTION anon.fake_data_address()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_city()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_company()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_country()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_email()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_first_name()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_iban()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_last_name()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_postcode()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_siret()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

CREATE OR REPLACE FUNCTION anon.fake_data_lorem_ipsum()
RETURNS TEXT[] AS $$ SELECT NULL::pg_catalog.text[] $$
  LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER;

-- Fill anon.fake_data_<table>() from the rows of anon.<table>: element k+1
-- holds the value with oid k, for k from 0 to the highest oid of the table.
-- An oid with no row, or with a NULL value, gives a NULL element, so that
-- pseudo_*() finds at a given position what a lookup by oid would find.
-- A table with no rows leaves its function returning NULL.
--
-- The array has one element per oid up to the highest one, so the oids of a
-- data table have to stay below 1000000: number the rows from 0, without
-- holes.
--
-- A function whose content would not change is left alone. Calling this
-- when the data functions already match the tables therefore writes
-- nothing: it works in a read-only transaction and for a role that does
-- not own the functions.
--
-- Run it again after changing the content of a data table by hand;
-- anon.init(), anon.reset() and anon.start_dynamic_masking() run it
-- themselves.
CREATE OR REPLACE FUNCTION anon.load_fake_data_functions()
RETURNS BOOLEAN AS
$$
DECLARE
  specs CONSTANT TEXT[] := ARRAY[
      ['address','val'], ['city','val'], ['company','val'],
      ['country','val'], ['email','val'], ['first_name','val'],
      ['iban','val'], ['last_name','val'], ['postcode','val'],
      ['siret','val'], ['lorem_ipsum','paragraph']
      -- ADD NEW TABLE HERE
    ];
  spec TEXT[];
  vals TEXT;
  n    BIGINT;
  first_oid BIGINT;
  last_oid BIGINT;
  body TEXT;
BEGIN
  -- Lock every data table before the advisory lock below. A transaction that
  -- holds a stronger lock on one of them (TRUNCATE, anon.reset()) and then
  -- refreshes takes the two in this order too; waiting for a table while
  -- holding the advisory lock would deadlock with it.
  FOREACH spec SLICE 1 IN ARRAY specs
  LOOP
    EXECUTE format('LOCK TABLE anon.%I IN ACCESS SHARE MODE', spec[1]);
  END LOOP;

  -- one session at a time: two sessions replacing the same function at the
  -- same moment would make one of them fail
  PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtext('anon.load_fake_data_functions'));

  FOREACH spec SLICE 1 IN ARRAY specs
  LOOP
    EXECUTE format('SELECT pg_catalog.min(oid), pg_catalog.max(oid)
                    FROM anon.%I', spec[1])
    INTO first_oid, last_oid;
    IF first_oid < 0 THEN
      RAISE EXCEPTION 'anon.% has a row with the oid %, an oid cannot be negative',
                      spec[1], first_oid
        USING HINT = 'Number the rows of the table from 0, without holes.';
    END IF;
    IF last_oid >= 1000000 THEN
      RAISE EXCEPTION 'the oids of anon.% go up to %, the limit is 999999',
                      spec[1], last_oid
        USING HINT = 'Number the rows of the table from 0, without holes.';
    END IF;

    EXECUTE format('SELECT pg_catalog.string_agg(pg_catalog.quote_nullable(t.%I), %L ORDER BY g.oid),
                           pg_catalog.count(t.oid)
                    FROM pg_catalog.generate_series(
                           0, (SELECT pg_catalog.max(oid) FROM anon.%I)) AS g(oid)
                    LEFT JOIN anon.%I t ON t.oid = g.oid',
                   spec[2], ',', spec[1], spec[1])
    INTO vals, n;
    body := CASE WHEN n > 0
                 THEN 'SELECT ARRAY[' || vals || ']::pg_catalog.text[]'
                 ELSE 'SELECT NULL::pg_catalog.text[]'
            END;

    IF body IS DISTINCT FROM (
         SELECT p.prosrc
         FROM pg_catalog.pg_proc p
         JOIN pg_catalog.pg_namespace ns ON ns.oid = p.pronamespace
         WHERE ns.nspname = 'anon'
         AND p.proname = 'fake_data_' || spec[1]
         AND p.pronargs = 0 )
    THEN
      EXECUTE format('CREATE OR REPLACE FUNCTION anon.%I()
                      RETURNS pg_catalog.text[] AS %L
                      LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER',
                     'fake_data_' || spec[1], body);
    END IF;
  END LOOP;
  RETURN TRUE;
END;
$$
  LANGUAGE plpgsql
  VOLATILE
  PARALLEL UNSAFE -- because of CREATE
  SECURITY INVOKER
  SET search_path=''
  -- small queries on tables that were just loaded: GPORCA would add a
  -- notice about missing statistics for each of them
  SET optimizer = off
;

CREATE OR REPLACE FUNCTION anon.load_csv(
  dest_table REGCLASS,
  csv_file TEXT
)
RETURNS BOOLEAN AS
$$
DECLARE
  csv_file_check TEXT;
  sequence TEXT;
BEGIN
-- This check does not work with PG 10 and below (absolute path not supported)
--
--  SELECT * INTO  csv_file_check
--  FROM pg_catalog.pg_stat_file(csv_file, missing_ok := TRUE );
--
--  IF csv_file_check IS NULL THEN
--    RAISE NOTICE 'Data file ''%'' is not present. Skipping.', csv_file;
--    RETURN FALSE;
--  END IF;

  -- load the csv file
  EXECUTE 'COPY ' || dest_table
      || ' FROM ' || quote_literal(csv_file);

  -- update the oid sequence (if any), so that a row added later without an
  -- oid does not collide with a loaded one. The oids of the data files start
  -- at 0 and a sequence starts at 1: with no oid above 0 the sequence is put
  -- back to its start.
  IF EXISTS ( SELECT 1
              FROM pg_catalog.pg_attribute
              WHERE attrelid = dest_table
              AND attname = 'oid'
              AND NOT attisdropped )
  THEN
    sequence := pg_catalog.pg_get_serial_sequence(dest_table::TEXT,'oid');
  END IF;

  IF sequence IS NOT NULL
  THEN
    EXECUTE format( 'SELECT pg_catalog.setval(%L,
                                              GREATEST(max(oid), 1),
                                              COALESCE(max(oid) >= 1, FALSE))
                     FROM %s',
                    sequence,
                    dest_table
    );
  END IF;

  -- clustering the table for better performance
  EXECUTE 'CLUSTER ' || dest_table;

  RETURN TRUE;

EXCEPTION

  WHEN undefined_file THEN
    RAISE NOTICE 'Data file ''%'' is not present. Skipping.', csv_file;
    RETURN FALSE;

  WHEN bad_copy_file_format THEN
    RAISE NOTICE 'Data file ''%'' has a bad CSV format. Skipping.', csv_file;
    RETURN FALSE;

  WHEN invalid_text_representation THEN
    RAISE NOTICE 'Data file ''%'' has a bad CSV format. Skipping.', csv_file;
    RETURN FALSE;

END;
$$
  LANGUAGE plpgsql
  VOLATILE
  RETURNS NULL ON NULL INPUT
  PARALLEL UNSAFE -- because of the EXCEPTION
  SECURITY INVOKER
  SET search_path=''
;


-- People tend to forget the anon.init() step
-- This is a friendly notice for them
--
-- The fake_*, pseudo_* and lorem_ipsum functions call it on the segments,
-- where a function may not read a table: it looks at the data functions,
-- which is also what those callers read.
CREATE OR REPLACE FUNCTION anon.notice_if_not_init()
RETURNS TEXT AS
$$
BEGIN
  IF COALESCE(
       anon.fake_data_address(), anon.fake_data_city(),
       anon.fake_data_company(), anon.fake_data_country(),
       anon.fake_data_email(), anon.fake_data_first_name(),
       anon.fake_data_iban(), anon.fake_data_last_name(),
       anon.fake_data_lorem_ipsum(), anon.fake_data_postcode(),
       anon.fake_data_siret()
       -- ADD NEW TABLE HERE
     ) IS NULL
  THEN
    RAISE NOTICE 'The anon extension is not initialized.'
      USING HINT='Use ''SELECT anon.init()'' before running this function';
  END IF;
  RETURN NULL;
END;
$$
  LANGUAGE plpgsql
  STABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path='';
;


CREATE OR REPLACE FUNCTION anon.init(
  datapath TEXT
)
RETURNS BOOLEAN
AS $$
DECLARE
  datapath_check TEXT;
  success BOOLEAN;
BEGIN
  PERFORM anon.init_masking_policies();

  IF anon.is_initialized() THEN
    RAISE NOTICE 'The anon extension is already initialized.';
    -- the data tables may have been changed by hand since they were loaded
    PERFORM anon.load_fake_data_functions();
    RETURN TRUE;
  END IF;

  SELECT bool_or(results) INTO success
  FROM unnest(array[
    anon.load_csv('anon.identifiers_category',datapath||'/identifiers_category.csv'),
    anon.load_csv('anon.identifier',datapath ||'/identifier.csv'),
    anon.load_csv('anon.address',datapath ||'/address.csv'),
    anon.load_csv('anon.city',datapath ||'/city.csv'),
    anon.load_csv('anon.company',datapath ||'/company.csv'),
    anon.load_csv('anon.country',datapath ||'/country.csv'),
    anon.load_csv('anon.email', datapath ||'/email.csv'),
    anon.load_csv('anon.first_name',datapath ||'/first_name.csv'),
    anon.load_csv('anon.iban',datapath ||'/iban.csv'),
    anon.load_csv('anon.last_name',datapath ||'/last_name.csv'),
    anon.load_csv('anon.postcode',datapath ||'/postcode.csv'),
    anon.load_csv('anon.siret',datapath ||'/siret.csv'),
    anon.load_csv('anon.lorem_ipsum',datapath ||'/lorem_ipsum.csv')
  ]) results;

  PERFORM anon.load_fake_data_functions();
  RETURN success;

END;
$$
  LANGUAGE PLPGSQL
  VOLATILE
  RETURNS NULL ON NULL INPUT
  PARALLEL UNSAFE -- because load_csv is unsafe
  SECURITY INVOKER
  SET search_path=''
;

-- If no path given, use the default data
CREATE OR REPLACE FUNCTION anon.init()
RETURNS BOOLEAN
AS $$
  -- find the local extension directory
  SELECT anon.init(setting || '/extension/anon/')
  FROM pg_catalog.pg_config
  WHERE name = 'SHAREDIR';
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL UNSAFE -- because init is unsafe
  SECURITY INVOKER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.reset()
RETURNS BOOLEAN AS
$$
    TRUNCATE anon.address;
    TRUNCATE anon.city;
    TRUNCATE anon.company;
    TRUNCATE anon.country;
    TRUNCATE anon.email;
    TRUNCATE anon.first_name;
    TRUNCATE anon.iban;
    TRUNCATE anon.last_name;
    TRUNCATE anon.lorem_ipsum;
    TRUNCATE anon.postcode;
    TRUNCATE anon.siret;
    TRUNCATE anon.identifiers_category CASCADE;
    TRUNCATE anon.identifier;
    -- ADD NEW TABLE HERE
    -- the tables are empty: every data function goes back to NULL
    SELECT anon.load_fake_data_functions();
    SELECT TRUE;
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL UNSAFE -- because of TRUNCATE
  SECURITY INVOKER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.fake_first_name()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_first_name(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_last_name()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_last_name(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_email()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_email(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_address()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_address(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_city()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_city(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_company()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_company(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_country()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_country(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_iban()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_iban(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_postcode()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_postcode(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_siret()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(
                    pg_catalog.array_remove(anon.fake_data_siret(), NULL)),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.lorem_ipsum(
  paragraphs INTEGER DEFAULT 5,
  words INTEGER DEFAULT 0,
  characters INTEGER DEFAULT 0
)
RETURNS TEXT AS $$
WITH
-- First let's shuffle the lorem_ipsum table
randomized_lorem_ipsum AS (
  SELECT paragraph
  FROM pg_catalog.unnest(anon.fake_data_lorem_ipsum()) AS t(paragraph)
  WHERE paragraph IS NOT NULL
  ORDER BY pg_catalog.random()
),
-- if `characters` is defined,
-- then the limit is the number of characters
-- else return NULL
cte_characters AS (
  SELECT
    CASE characters
      WHEN 0
      THEN NULL
      ELSE substring( c.agg_paragraphs for characters )
    END AS n_characters
  FROM (
    SELECT string_agg(paragraph,E'\n') AS agg_paragraphs
    FROM randomized_lorem_ipsum
  ) AS c
),
-- if `characters` is not defined and if `words` defined,
-- then the limit is the number of words
-- else return NULL
cte_words AS (
  SELECT
    CASE words
      WHEN 0
      THEN NULL
      ELSE string_agg(w.unnested_words,' ')
    END AS n_words
  FROM (
    SELECT unnest(string_to_array(p.agg_paragraphs,' ')) as unnested_words
    FROM (
      SELECT string_agg(paragraph,E' \n') AS agg_paragraphs
      FROM randomized_lorem_ipsum
      ) AS p
    LIMIT words
  ) as w
),
-- if `characters` is notdefined and `words` is not defined,
-- then the limit is the number of paragraphs
cte_paragraphs AS (
  SELECT string_agg(l.paragraph,E'\n') AS n_paragraphs
  FROM (
    SELECT *
    FROM randomized_lorem_ipsum
    LIMIT paragraphs
  ) AS l
)
SELECT COALESCE(
  cte_characters.n_characters,
  cte_words.n_words,
  cte_paragraphs.n_paragraphs,
  anon.notice_if_not_init()
)
FROM
  cte_characters,
  cte_words,
  cte_paragraphs
;
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.projection_to_oid(
  seed ANYELEMENT,
  salt TEXT,
  last_oid BIGINT
)
RETURNS INT AS $$
  --
  -- get a md5 hash of the seed and then project it on a 0-to-1 scale
  -- then multiply by the latest oid
  -- which give a deterministic oid inside the range
  --
  -- This works because MD5 signatures values have a uniform distribution
  -- see https://crypto.stackexchange.com/questions/14967/distribution-for-a-subset-of-md5
  --
  -- The 6 first hex digits are read through bit(24): the same value
  -- hex_to_int() computes, without a plpgsql call per row.
  SELECT CAST(
    last_oid * (('x' || pg_catalog.left(pg_catalog.md5(seed::TEXT||salt), 6))::BIT(24)::INT)
    / 16777215.0
  AS INT )
$$
  LANGUAGE SQL
  IMMUTABLE
  RETURNS NULL ON NULL INPUT
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.pseudo_first_name(
  seed ANYELEMENT,
  salt TEXT DEFAULT NULL
)
RETURNS TEXT AS $$
  SELECT COALESCE(
    (anon.fake_data_first_name())[
      1 + anon.projection_to_oid(
            seed,
            COALESCE(salt, pg_catalog.current_setting('anon.salt')),
            pg_catalog.array_length(anon.fake_data_first_name(), 1) - 1)
    ],
    anon.notice_if_not_init())
$$
  LANGUAGE SQL
  STABLE
  PARALLEL SAFE
  SECURITY DEFINER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.pseudo_last_name(
  seed ANYELEMENT,
  salt TEXT DEFAULT NULL
)
RETURNS TEXT AS $$
  SELECT COALESCE(
    (anon.fake_data_last_name())[
      1 + anon.projection_to_oid(
            seed,
            COALESCE(salt, pg_catalog.current_setting('anon.salt')),
            pg_catalog.array_length(anon.fake_data_last_name(), 1) - 1)
    ],
    anon.notice_if_not_init())
$$
  LANGUAGE SQL
  STABLE
  PARALLEL SAFE
  SECURITY DEFINER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.pseudo_email(
  seed ANYELEMENT,
  salt TEXT DEFAULT NULL
)
RETURNS TEXT AS $$
  SELECT COALESCE(
    (anon.fake_data_email())[
      1 + anon.projection_to_oid(
            seed,
            COALESCE(salt, pg_catalog.current_setting('anon.salt')),
            pg_catalog.array_length(anon.fake_data_email(), 1) - 1)
    ],
    anon.notice_if_not_init())
$$
  LANGUAGE SQL
  STABLE
  PARALLEL SAFE
  SECURITY DEFINER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.pseudo_city(
  seed ANYELEMENT,
  salt TEXT DEFAULT NULL
)
RETURNS TEXT AS $$
  SELECT COALESCE(
    (anon.fake_data_city())[
      1 + anon.projection_to_oid(
            seed,
            COALESCE(salt, pg_catalog.current_setting('anon.salt')),
            pg_catalog.array_length(anon.fake_data_city(), 1) - 1)
    ],
    anon.notice_if_not_init())
$$
  LANGUAGE SQL
  STABLE
  PARALLEL SAFE
  SECURITY DEFINER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.pseudo_country(
  seed ANYELEMENT,
  salt TEXT DEFAULT NULL
)
RETURNS TEXT AS $$
  SELECT COALESCE(
    (anon.fake_data_country())[
      1 + anon.projection_to_oid(
            seed,
            COALESCE(salt, pg_catalog.current_setting('anon.salt')),
            pg_catalog.array_length(anon.fake_data_country(), 1) - 1)
    ],
    anon.notice_if_not_init())
$$
  LANGUAGE SQL
  STABLE
  PARALLEL SAFE
  SECURITY DEFINER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.pseudo_company(
  seed ANYELEMENT,
  salt TEXT DEFAULT NULL
)
RETURNS TEXT AS $$
  SELECT COALESCE(
    (anon.fake_data_company())[
      1 + anon.projection_to_oid(
            seed,
            COALESCE(salt, pg_catalog.current_setting('anon.salt')),
            pg_catalog.array_length(anon.fake_data_company(), 1) - 1)
    ],
    anon.notice_if_not_init())
$$
  LANGUAGE SQL
  STABLE
  PARALLEL SAFE
  SECURITY DEFINER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.pseudo_iban(
  seed ANYELEMENT,
  salt TEXT DEFAULT NULL
)
RETURNS TEXT AS $$
  SELECT COALESCE(
    (anon.fake_data_iban())[
      1 + anon.projection_to_oid(
            seed,
            COALESCE(salt, pg_catalog.current_setting('anon.salt')),
            pg_catalog.array_length(anon.fake_data_iban(), 1) - 1)
    ],
    anon.notice_if_not_init())
$$
  LANGUAGE SQL
  STABLE
  PARALLEL SAFE
  SECURITY DEFINER
  SET search_path=''
;

CREATE OR REPLACE FUNCTION anon.pseudo_siret(
  seed ANYELEMENT,
  salt TEXT DEFAULT NULL
)
RETURNS TEXT AS $$
  SELECT COALESCE(
    (anon.fake_data_siret())[
      1 + anon.projection_to_oid(
            seed,
            COALESCE(salt, pg_catalog.current_setting('anon.salt')),
            pg_catalog.array_length(anon.fake_data_siret(), 1) - 1)
    ],
    anon.notice_if_not_init())
$$
  LANGUAGE SQL
  STABLE
  PARALLEL SAFE
  SECURITY DEFINER
  SET search_path=''
;

-- Activate the masking engine
CREATE OR REPLACE FUNCTION anon.start_dynamic_masking(
  autoload BOOLEAN DEFAULT TRUE
)
RETURNS BOOLEAN AS
$$
DECLARE
  r RECORD;
BEGIN

  SELECT current_setting('is_superuser') = 'on' AS su INTO r;
  IF NOT r.su THEN
    RAISE EXCEPTION 'Only supersusers can start the dynamic masking engine.';
  END IF;

  -- Load faking data
  SELECT anon.is_initialized() AS init INTO r;
  IF NOT autoload THEN
    RAISE DEBUG 'Autoload is disabled.';
  ELSEIF r.init THEN
    RAISE DEBUG 'Anon extension is already initiliazed.';
    -- the data tables may have been changed by hand since they were loaded
    PERFORM anon.load_fake_data_functions();
  ELSE
    PERFORM anon.init();
  END IF;

  EXECUTE format('CREATE SCHEMA IF NOT EXISTS %I',
                  pg_catalog.current_setting('anon.maskschema')::NAME
  );

  PERFORM anon.mask_update();

  RETURN TRUE;

  EXCEPTION
    WHEN invalid_name THEN
       RAISE EXCEPTION '% is not a valid name',
                        pg_catalog.current_setting('anon.maskschema')::NAME;

END
$$
  LANGUAGE plpgsql
  VOLATILE
  PARALLEL UNSAFE -- because of UPDATE
  SECURITY INVOKER
  SET search_path=''
;

-- Put the oid sequences after the rows that are already loaded: the previous
-- version left them at their start, so that a row added without an oid
-- collided with a loaded one. Then fill the data functions when the data
-- tables are already loaded.
DO $$
DECLARE
  t TEXT;
  sequence TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY[
      'address', 'city', 'company', 'country', 'email', 'first_name',
      'iban', 'last_name', 'postcode', 'siret', 'lorem_ipsum'
    ]
  LOOP
    sequence := pg_catalog.pg_get_serial_sequence('anon.' || t, 'oid');
    IF sequence IS NOT NULL THEN
      EXECUTE format( 'SELECT pg_catalog.setval(%L,
                                                GREATEST(max(oid), 1),
                                                COALESCE(max(oid) >= 1, FALSE))
                       FROM anon.%I',
                      sequence, t);
    END IF;
  END LOOP;

  IF anon.is_initialized() THEN
    PERFORM anon.load_fake_data_functions();
  END IF;
END
$$;
