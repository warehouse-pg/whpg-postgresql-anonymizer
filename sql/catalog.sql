
SET anon.allow_rules_on_catalog TO TRUE;

-- pg_db_role_setting : secret GUC defined at role level / deb level
SECURITY LABEL FOR anon on column pg_catalog.pg_db_role_setting.setconfig
  IS $$MASKED WITH FUNCTION anon.array_remove_regex(setconfig,'^anon\.')$$;

-- pg_stats: critical (raw values)
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats.most_common_vals
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats.histogram_bounds
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats.most_common_elems
  IS 'MASKED WITH VALUE NULL';

-- pg_stats: distribution shape / ordering
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats.most_common_freqs
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats.most_common_elem_freqs
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats.elem_count_histogram
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats.correlation
  IS 'MASKED WITH VALUE NULL';

-- pg_stats_ext: combinations of raw values
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext.most_common_vals
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext.most_common_val_nulls
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext.most_common_freqs
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext.most_common_base_freqs
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext.dependencies
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext.n_distinct
  IS 'MASKED WITH VALUE NULL';

-- pg_stats_ext_exprs
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext_exprs.most_common_vals
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext_exprs.histogram_bounds
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext_exprs.most_common_elems
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext_exprs.most_common_freqs
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext_exprs.most_common_elem_freqs
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext_exprs.elem_count_histogram
  IS 'MASKED WITH VALUE NULL';
SECURITY LABEL FOR anon ON COLUMN pg_catalog.pg_stats_ext_exprs.correlation
  IS 'MASKED WITH VALUE NULL';

RESET anon.allow_rules_on_catalog;
