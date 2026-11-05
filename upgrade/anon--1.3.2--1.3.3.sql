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

-- Fill anon.fake_data_<table>() from the rows of anon.<table>, in oid order,
-- so that element k+1 holds the value with oid k (the CSV files number their
-- rows from 0). A table with no rows leaves its function returning NULL.
CREATE OR REPLACE FUNCTION anon.load_fake_data_functions()
RETURNS BOOLEAN AS
$$
DECLARE
  spec TEXT[];
  vals TEXT;
  n    BIGINT;
BEGIN
  FOREACH spec SLICE 1 IN ARRAY ARRAY[
      ['address','val'], ['city','val'], ['company','val'],
      ['country','val'], ['email','val'], ['first_name','val'],
      ['iban','val'], ['last_name','val'], ['postcode','val'],
      ['siret','val'], ['lorem_ipsum','paragraph']
      -- ADD NEW TABLE HERE
    ]
  LOOP
    EXECUTE format('SELECT pg_catalog.string_agg(pg_catalog.quote_literal(%I), %L ORDER BY oid),
                           pg_catalog.count(*)
                    FROM anon.%I', spec[2], ',', spec[1])
    INTO vals, n;
    EXECUTE format('CREATE OR REPLACE FUNCTION anon.%I()
                    RETURNS pg_catalog.text[] AS %L
                    LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER',
                   'fake_data_' || spec[1],
                   CASE WHEN n > 0
                        THEN 'SELECT ARRAY[' || vals || ']::pg_catalog.text[]'
                        ELSE 'SELECT NULL::pg_catalog.text[]'
                   END);
  END LOOP;
  RETURN TRUE;
END;
$$
  LANGUAGE plpgsql
  VOLATILE
  PARALLEL UNSAFE -- because of CREATE
  SECURITY INVOKER
  SET search_path=''
;

-- Put every anon.fake_data_<table>() back to returning NULL
CREATE OR REPLACE FUNCTION anon.reset_fake_data_functions()
RETURNS BOOLEAN AS
$$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY['address','city','company','country','email',
                             'first_name','iban','last_name','postcode',
                             'siret','lorem_ipsum']
      -- ADD NEW TABLE HERE
  LOOP
    EXECUTE format('CREATE OR REPLACE FUNCTION anon.%I()
                    RETURNS pg_catalog.text[] AS %L
                    LANGUAGE SQL IMMUTABLE PARALLEL SAFE SECURITY INVOKER',
                   'fake_data_' || tbl, 'SELECT NULL::pg_catalog.text[]');
  END LOOP;
  RETURN TRUE;
END;
$$
  LANGUAGE plpgsql
  VOLATILE
  PARALLEL UNSAFE -- because of CREATE
  SECURITY INVOKER
  SET search_path=''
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
    SELECT anon.reset_fake_data_functions();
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
  SELECT COALESCE(anon.random_in(anon.fake_data_first_name()),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_last_name()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(anon.fake_data_last_name()),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_email()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(anon.fake_data_email()),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_address()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(anon.fake_data_address()),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_city()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(anon.fake_data_city()),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_company()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(anon.fake_data_company()),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_country()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(anon.fake_data_country()),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_iban()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(anon.fake_data_iban()),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_postcode()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(anon.fake_data_postcode()),
                  anon.notice_if_not_init())
$$
  LANGUAGE SQL
  VOLATILE
  PARALLEL RESTRICTED -- because random
  SECURITY INVOKER
;

CREATE OR REPLACE FUNCTION anon.fake_siret()
RETURNS TEXT AS $$
  SELECT COALESCE(anon.random_in(anon.fake_data_siret()),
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

-- Fill the data functions when the data tables are already loaded
DO $$
BEGIN
  IF anon.is_initialized() THEN
    PERFORM anon.load_fake_data_functions();
  END IF;
END
$$;
