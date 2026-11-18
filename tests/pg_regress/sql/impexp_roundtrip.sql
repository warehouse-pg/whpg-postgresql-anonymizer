BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE SCHEMA rt;

-- a function with several parameters of non-text types
CREATE FUNCTION rt.f_multi(a bigint, b integer, c text)
  RETURNS void LANGUAGE sql AS 'SELECT';
SECURITY LABEL FOR impexp ON FUNCTION rt.f_multi(bigint, integer, text) IS 'TRUSTED';

-- The export lists the parameter types in declaration order (bigint, integer, text).
SELECT anon.export_current_database_rules('impexp')
        -> 'schemas' -> 'rt' -> 'functions' -> 'f_multi';

SAVEPOINT s;

-- Re-importing non-text parameter types succeeds. Before the fix these raised
-- "type \"bigint\" does not exist" because the types were quoted as identifiers.
SELECT anon.import_database_rules(
$$
{
   "schemas": {
      "rt": {
         "functions": {
            "f_multi": [{
               "mask": "TRUSTED",
               "parameters": ["bigint","integer","text"]
            }]
         }
      }
   }
}
$$::jsonb, 'impexp');

ROLLBACK TO SAVEPOINT s;

-- An array parameter type round-trips too.
CREATE FUNCTION rt.f_arr(x text[]) RETURNS void LANGUAGE sql AS 'SELECT';
SELECT anon.import_database_rules(
$$
{
   "schemas": {
      "rt": {
         "functions": {
            "f_arr": [{
               "mask": "TRUSTED",
               "parameters": ["text[]"]
            }]
         }
      }
   }
}
$$::jsonb, 'impexp');

ROLLBACK;
