
SET anon.allow_rules_on_catalog TO TRUE;

-- pg_stats: PG17+ range columns
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats.range_bounds_histogram
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats.range_length_histogram
  IS 'MASKED WITH VALUE NULL';

RESET anon.allow_rules_on_catalog;
