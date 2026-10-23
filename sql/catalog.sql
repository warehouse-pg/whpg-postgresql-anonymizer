
SET anon.allow_rules_on_catalog TO TRUE;

SECURITY LABEL FOR anon on column pg_catalog.pg_db_role_setting.setconfig
  IS $$MASKED WITH FUNCTION anon.array_remove_regex(setconfig,'^anon\.')$$;

RESET anon.allow_rules_on_catalog;
