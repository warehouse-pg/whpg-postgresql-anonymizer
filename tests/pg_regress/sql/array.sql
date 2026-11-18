BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

SELECT  anon.array_remove_regex(ARRAY['keep', 'also keep'], '@')
      = ARRAY['keep', 'also keep'];

SELECT  anon.array_remove_regex(ARRAY['keep', 'drop@', 'also keep'], '@')
      = ARRAY['keep', 'also keep'];

SELECT  anon.array_remove_regex(ARRAY['keep', NULL, 'drop@'], '@')
      IS NOT DISTINCT FROM ARRAY['keep', NULL];

SELECT  anon.array_remove_regex(ARRAY[]::text[], 'x')
      = ARRAY[]::text[];

ROLLBACK;
