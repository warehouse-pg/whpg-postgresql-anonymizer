
-------------------------------------------------------------------------------
-- Array transformations
-------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION anon.array_remove_regex(
    arr TEXT[],
    pattern TEXT
)
RETURNS TEXT[] AS
$$
  SELECT COALESCE(
    array_agg(elem ORDER BY ord),
    ARRAY[]::TEXT[]
  )
  FROM unnest(arr) WITH ORDINALITY AS t(elem, ord)
  WHERE elem IS NULL OR elem !~ pattern;
$$
  LANGUAGE SQL
  IMMUTABLE
  PARALLEL SAFE
  SECURITY INVOKER
  SET search_path=''
;

SECURITY LABEL FOR anon ON FUNCTION anon.array_remove_regex IS 'TRUSTED';
