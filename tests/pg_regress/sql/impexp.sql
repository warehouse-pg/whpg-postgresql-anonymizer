--
-- This test relies on the following configuration
--
-- ALTER DATABASE contrib_regression
--   SET anon.masking_policies = 'impexp';
--

BEGIN;

\set VERBOSITY terse

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

CREATE ROLE import_anna LOGIN;

CREATE SCHEMA test;
CREATE TABLE test.t1(c int, t text);
CREATE TABLE test.t2(c int, t text);
CREATE TABLE test.t3(c int, t text);
CREATE VIEW test.v AS SELECT * FROM test.t3;

SECURITY LABEL FOR impexp ON ROLE import_anna IS 'MASKED';

SECURITY LABEL FOR impexp ON SCHEMA test IS 'TRUSTED';
SECURITY LABEL FOR impexp ON TABLE test.t1 IS 'MASKED WHEN c > 10';
SECURITY LABEL FOR impexp ON COLUMN test.t1.t IS 'MASKED WITH FUNCTION pg_catalog.md5(t)';
SECURITY LABEL FOR impexp ON COLUMN test.t2.t IS 'MASKED WITH VALUE NULL';

SECURITY LABEL FOR impexp ON VIEW test.v IS 'MASKED WHEN c > 10';
SECURITY LABEL FOR impexp ON COLUMN test.v.t IS 'MASKED WITH FUNCTION pg_catalog.md5(t)';

SECURITY LABEL FOR impexp ON FUNCTION pg_catalog.md5(text) IS 'TRUSTED';

SELECT jsonb_pretty(x) FROM anon.export_roles_rules('impexp') AS F(x);
SELECT jsonb_pretty(x) FROM anon.export_current_database_rules('impexp') AS F(x);

SELECT provider, objtype, count(*)
  FROM anon.user_rules
 GROUP BY ROLLUP (provider, objtype)
HAVING provider = 'impexp'
 ORDER BY provider, objtype;

SECURITY LABEL FOR impexp ON ROLE import_anna IS NULL;

SECURITY LABEL FOR impexp ON SCHEMA test IS NULL;
SECURITY LABEL FOR impexp ON TABLE test.t1 IS NULL;
SECURITY LABEL FOR impexp ON COLUMN test.t1.t IS NULL;
SECURITY LABEL FOR impexp ON COLUMN test.t2.t IS NULL;

SECURITY LABEL FOR impexp ON VIEW test.v IS NULL;
SECURITY LABEL FOR impexp ON COLUMN test.v.t IS NULL;

SECURITY LABEL FOR impexp ON FUNCTION pg_catalog.md5(text) IS NULL;

SELECT provider, objtype, count(*)
  FROM anon.user_rules
 GROUP BY ROLLUP (provider, objtype)
HAVING provider = 'impexp'
 ORDER BY provider, objtype;

SELECT * FROM anon.import_roles_rules(
$$
{
    "import_anna": "MASKED"
}
$$, 'impexp'
);

SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "test": {
            "mask": "TRUSTED",
            "tables": {
                "t1": {
                    "mask": "MASKED WHEN c > 10",
                    "columns": {
                        "t": "MASKED WITH FUNCTION pg_catalog.md5(t)"
                    }
                },
                "t2": {
                    "columns": {
                        "t": "MASKED WITH VALUE NULL"
                    }
                }
            },
            "views": {
                "v": {
                    "mask": "MASKED WHEN c > 10",
                    "columns": {
                        "t": "MASKED WITH FUNCTION pg_catalog.md5(t)"
                    }
                }
            }
        },
        "pg_catalog": {
            "functions": {
                "md5": [
                    { "parameters": ["text"], "mask" : "TRUSTED"}
                ]
            }
        }
    }
}
$$, 'impexp'
);

SELECT provider, objtype, count(*)
  FROM anon.user_rules
 GROUP BY ROLLUP (provider, objtype)
HAVING provider = 'impexp'
 ORDER BY provider, objtype;

ROLLBACK;

-- Error: Wrong policy
BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;
CREATE ROLE import_anna LOGIN;

SELECT * FROM anon.import_roles_rules(
$$
{
    "import_anna": "MASKED"
}
$$, 'not_a_policy'
);

ROLLBACK;

-- Error: Wrong user name
BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;

SELECT * FROM anon.import_roles_rules(
$$
{
    "not_a_user": "MASKED"
}
$$, 'impexp'
);

ROLLBACK;

-- Error: Invalid label syntax
BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;
CREATE SCHEMA test;

SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "test": {
            "mask": "MISTAKE"
        }
    }
}
$$, 'impexp'
);

ROLLBACK;

-- Error: Invalid relkind
BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;
CREATE SCHEMA test;

SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "test": {
           "car": {
                 "v": {
                    "mask": "MASKED WHEN c > 10",
                    "columns": {
                        "t": "MASKED WITH FUNCTION pg_catalog.md5(t)"
                    }
                }
            }
        }
    }
}
$$, 'impexp'
);

ROLLBACK;

-- Error: Names and types are case sensitive
BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;
CREATE ROLE import_anna LOGIN;

SAVEPOINT cve_2026_19534;
SELECT * FROM anon.import_roles_rules(
$$
{
    "import_anna": "MASKED"
}
$$, 'impexp'
);
SELECT * FROM anon.import_roles_rules(
$$
{
    "Import_anna": "MASKED"
}
$$, 'impexp'
);

ROLLBACK TO SAVEPOINT cve_2026_19534;
SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "pg_catalog": {
            "functions": {
                "md5": [
                    { "parameters": ["text"], "mask" : "TRUSTED"}
                ]
            }
        }
    }
}
$$, 'impexp'
);
SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "pg_catalog": {
            "functions": {
                "md5": [
                    { "parameters": ["Text"], "mask" : "TRUSTED"}
                ]
            }
        }
    }
}
$$, 'impexp'
);

ROLLBACK;

-- CVE-2026-19634: SQL injection in import_database_rules() and
-- import_roles_rules() via crafted object
BEGIN;

CREATE EXTENSION IF NOT EXISTS anon CASCADE;
CREATE SCHEMA test;
CREATE TABLE test.t1(c int, t text);
CREATE VIEW test.v AS SELECT * FROM test.t1;

-- CVE-2026-19634 case 1: trying to exploit user names, the identifier is short
-- enought (<= 63 characters / max_identifier_length)
SAVEPOINT cve_2026_19534;
CREATE ROLE s;
SELECT * FROM anon.import_roles_rules('{"s IS ''MASKED''; CREATE ROLE p; SECURITY LABEL FOR impexp ON ROLE s": "MASKED"}'::jsonb);

-- CVE-2026-19634 case 2: trying to exploit user names, the identifier is too
-- long and is truncated
ROLLBACK TO SAVEPOINT cve_2026_19534;
CREATE ROLE sam;
SELECT * FROM anon.import_roles_rules('{"sam IS ''MASKED''; CREATE ROLE pam WITH SUPERUSER, LOGIN; SECURITY LABEL FOR impexp ON ROLE sam": "MASKED"}'::jsonb);

-- CVE-2026-19634 case 3: trying to exploit function name
ROLLBACK TO SAVEPOINT cve_2026_19534;
SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "pg_catalog": {
            "functions": {
                "md5(text) IS 'TRUSTED'; CREATE ROLE p; SECURITY LABEL FOR impexp ON FUNCTION md5": [{
                  "parameters": ["text"],
                  "mask" : "TRUSTED"
                }]
            }
        }
    }
}
$$, 'impexp'
);

-- CVE-2026-19634 case 4: trying to exploit function parameter types
ROLLBACK TO SAVEPOINT cve_2026_19534;
SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "pg_catalog": {
            "functions": {
                "md5": [{
                    "parameters": ["text) IS 'TRUSTED'; CREATE ROLE p; SECURITY LABEL FOR impexp ON FUNCTION md5(text"],
                    "mask": "TRUSTED"
                }]
            }
        }
    }
}
$$, 'impexp'
);

-- CVE-2026-19634 case 5: trying to exploit schema names
ROLLBACK TO SAVEPOINT cve_2026_19534;
SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "test IS 'TRUSTED' ; CREATE ROLE p; SECURITY LABEL FOR impexp ON test": { "mask": "TRUSTED" }
    }
}
$$, 'impexp'
);


-- CVE-2026-19634 case 6: trying to exploit table names
ROLLBACK TO SAVEPOINT cve_2026_19534;
SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "test": {
            "tables": {
                "t1 IS 'MASKED WHEN c > 10'; CREATE ROLE p; SECURITY LABEL FOR impexp ON test.t1": {
                    "mask": "MASKED WHEN c > 10",
                    "columns": {}
                }
            }
        }
    }
}
$$, 'impexp'
);

-- CVE-2026-19634 case 7: trying to exploit column names
ROLLBACK TO SAVEPOINT cve_2026_19534;
SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "test": {
            "tables": {
                "t1": {
                    "mask": "MASKED WHEN c > 10",
                    "columns": {
                        "t IS 'MASKED WITH FUNCTION pg_catalog.md5(t)'; CREATE ROLE p; SECURITY LABEL FOR impexp ON test.t1.t": "MASKED WITH FUNCTION pg_catalog.md5(t)"
                    }
                }
            }
        }
    }
}
$$, 'impexp'
);

-- CVE-2026-19634 case 8: trying to exploit view names
ROLLBACK TO SAVEPOINT cve_2026_19534;
SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "test": {
            "views": {
                "v IS 'MASKED WHEN c > 10'; CREATE ROLE p; SECURITY LABEL FOR impexp ON test.v": {
                    "mask": "MASKED WHEN c > 10",
                    "columns": {}
                }
            }
        }
    }
}

$$, 'impexp'
);

-- SQL Injection in security label provider
ROLLBACK TO SAVEPOINT cve_2026_19534;
SELECT anon.import_roles_rules(
  '{"k":"MASKED"}'::jsonb,
  $INJ$anon ON ROLE postgres IS NULL; CREATE TEMP TABLE anon_inj_proof(i int); --$INJ$
);

ROLLBACK TO SAVEPOINT cve_2026_19534;
SELECT * FROM anon.import_database_rules(
$$
{
    "schemas": {
        "test": {
            "views": {
                "v IS 'MASKED WHEN c > 10'; CREATE ROLE p; SECURITY LABEL FOR impexp ON test.v": {
                    "mask": "MASKED WHEN c > 10",
                    "columns": {}
                }
            }
        }
    }
}

$$,
  $INJ$anon ON ROLE postgres IS NULL; CREATE TEMP TABLE anon_inj_proof(i int); --$INJ$
);

ROLLBACK;
