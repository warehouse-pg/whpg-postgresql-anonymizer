BEGIN;

CREATE EXTENSION anon;
SET LOCAL client_min_messages = error;

CREATE SCHEMA nba;

CREATE TABLE nba.player (
  id SERIAL,
  name TEXT,
  height_cm SMALLINT,
  height_in NUMERIC GENERATED ALWAYS AS (height_cm / 2.54) STORED
);

INSERT INTO nba.player (name,height_cm)
VALUES
  ('Muggsy Bogues',160),
  ('Manute Bol', 231),
  ('Michael Jordan', 198);

SECURITY LABEL FOR anon ON FUNCTION pg_catalog.round(FLOAT) IS 'TRUSTED';

SECURITY LABEL FOR anon ON COLUMN nba.player.id
  IS  'MASKED WITH FUNCTION anon.random_int_between(id*1000,id*1000+999)';

SECURITY LABEL FOR anon ON COLUMN nba.player.height_cm
  IS  'MASKED WITH FUNCTION pg_catalog.round(height_cm - 10)';

--
-- Dynamic masking
--

CREATE ROLE bob LOGIN;

SECURITY LABEL FOR anon ON ROLE bob IS 'MASKED';

GRANT USAGE ON SCHEMA nba TO bob;
GRANT ALL ON ALL TABLES IN SCHEMA nba TO bob;

SET anon.transparent_dynamic_masking TO true;

SET ROLE bob;

SELECT height_in = (198-10)/2.54
FROM nba.player
WHERE name = 'Michael Jordan';

COPY (
  SELECT height_in
  FROM nba.player
  WHERE name = 'Manute Bol'
) TO STDOUT;

RESET ROLE;

SELECT height_in = 198 / 2.54
FROM nba.player
WHERE name = 'Michael Jordan';

-- NOT MASKED preserves the stored value while the source remains masked.
SECURITY LABEL FOR anon ON COLUMN nba.player.height_in IS 'NOT MASKED';

SET ROLE bob;

SELECT height_cm = 188 AND height_in = 198 / 2.54
FROM nba.player
WHERE name = 'Michael Jordan';

COPY (
  SELECT height_in = 231 / 2.54
  FROM nba.player
  WHERE name = 'Manute Bol'
) TO STDOUT;

RESET ROLE;

-- The exemption also applies with privacy by default enabled.
SET anon.privacy_by_default TO true;
SET ROLE bob;

SELECT bool_and(height_in = (height_cm + 10) / 2.54) FROM nba.player;

RESET ROLE;
SET anon.privacy_by_default TO false;

-- Other generated columns still use the masked source value.
ALTER TABLE nba.player ADD COLUMN height_mm INT
  GENERATED ALWAYS AS (height_cm * 10) STORED;

SET ROLE bob;

SELECT height_in = 198 / 2.54 AND height_mm = 1880
FROM nba.player
WHERE name = 'Michael Jordan';

RESET ROLE;

-- A label in another policy does not prevent recomputation.
SECURITY LABEL FOR anon ON COLUMN nba.player.height_in IS NULL;
SECURITY LABEL FOR devtests ON COLUMN nba.player.height_in IS 'NOT MASKED';

SET ROLE bob;

SELECT height_cm = 188 AND height_in = 188 / 2.54
FROM nba.player
WHERE name = 'Michael Jordan';

RESET ROLE;

-- NOT MASKED is also respected when a non-default policy is active.
SECURITY LABEL FOR devtests ON COLUMN nba.player.height_cm
  IS 'MASKED WITH VALUE 188';
SECURITY LABEL FOR anon ON ROLE bob IS NULL;
SECURITY LABEL FOR devtests ON ROLE bob IS 'MASKED';

SET ROLE bob;

SELECT height_cm = 188 AND height_in = 198 / 2.54 AND height_mm = 1880
FROM nba.player
WHERE name = 'Michael Jordan';

RESET ROLE;

SET anon.transparent_dynamic_masking TO false;
SET ROLE bob;

--
-- Static Masking
--
SELECT anon.anonymize_table('nba.player');

SELECT height_in = (198-10)/2.54
FROM nba.player
WHERE name = 'Michael Jordan';

ROLLBACK;
