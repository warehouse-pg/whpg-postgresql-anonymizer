# Anonymization & Data Masking for WarehousePG

The WarehousePG PostgreSQL Anonymizer extension provides dynamic data masking and static data anonymization directly within the standard database engine.

The goal of the WarehousePG PostgreSQL Anonymizer extension is to provide WarehousePG users with the capability to conceal sensitive Personally Identifiable Information (PII) often required to comply with privacy regulations such as GDPR, HIPAA, or CCPA.

Data anonymization is the process of altering personal data so that individuals can no longer be identified, typically to protect user privacy. The techniques applied by the WarehousePG PostgreSQL Anonymizer extension include both irreversible anonymization and dynamic pseudonymization.


## Installing and Registering the Module

The anon extension is not part of the WarehousePG server; it ships in the separate `edb-whpg7-anonymizer` package. After installing that package on every host of the cluster, load the `anon` library and register and initialize the extension within each target database before using its functions:

```sql
-- For cluster wide
gpconfig -c shared_preload_libraries -v 'anon'
gpstop -rai

-- For single database wide
ALTER DATABASE <dbname> SET session_preload_libraries = 'anon';
```

After that, create the anon extension and init it:

```sql
CREATE EXTENSION anon;
SELECT anon.init();
```


## Dynamic Masking

You can hide the PII from a role by declaring it as a "MASKED". Other roles will still access the original data.

Example:

```sql
CREATE TABLE employees (
    id SERIAL PRIMARY KEY,
    name TEXT,
    phone TEXT,
    salary NUMERIC
);

INSERT INTO employees (name, phone, salary) VALUES
('Alice', '13812345678', 25000),
('Bob', '13987654321', 18000);
```

Create 2 dynamic rules and apply to the user `analyst`:


```sql
-- enable dynamic masking
SELECT anon.start_dynamic_masking();

-- Rule 1：replace the empployee's name to 'CONFIDENTIAL'
SECURITY LABEL FOR anon ON COLUMN employees.name IS 'MASKED WITH VALUE $$CONFIDENTIAL$$';

-- Rule 2：replace the empployee's phone number to a hashed value
SECURITY LABEL FOR anon ON COLUMN employees.phone IS 'MASKED WITH FUNCTION pg_catalog.substring(pg_catalog.md5(phone),0,12)';

-- Create rule analyst
CREATE ROLE analyst LOGIN;
GRANT SELECT ON employees TO analyst;

-- Mark this user as a data anonymization subject
SECURITY LABEL FOR anon ON ROLE analyst IS 'MASKED';
```

And if we login with user `analyst`, we could see:

```sql
SELECT * FROM employees;
 id |     name     |    phone    | salary 
----+--------------+-------------+--------
  1 | CONFIDENTIAL | 4c0115d39dd |  25000
  2 | CONFIDENTIAL | 16d4b6356cc |  18000
(2 rows)
```


## Fake and pseudonymized data

`anon.fake_*()`, `anon.pseudo_*()` and `anon.lorem_ipsum()` work in dynamic
masking rules and in static anonymization. The values loaded by `anon.init()`
are kept in the `anon.fake_data_<table>()` functions, so the masking
expressions run on the segments and on the coordinator without reading a
table:

```sql
SECURITY LABEL FOR anon ON COLUMN employees.name IS 'MASKED WITH FUNCTION anon.fake_first_name()';
SECURITY LABEL FOR anon ON COLUMN employees.phone IS 'MASKED WITH FUNCTION anon.pseudo_siret(phone)';
```

`anon.init()` must be run in every database that uses them, and again after a
restore: `pg_dump` does not carry the loaded values, so until then these
functions return NULL with a notice. `anon.reset()` followed by
`anon.init('<path>/fr_FR/fake')` switches the locale.

After changing an `anon.<table>` data table by hand (`TRUNCATE` / `COPY`, see
`docs/custom_fake_data.md`), run `SELECT anon.load_fake_data_functions()` or
`SELECT anon.init()`: the functions keep the previous values until then.
`anon.start_dynamic_masking()` refreshes them too. A refresh rewrites a
function only when its content changes: this needs the ownership of the
`anon.fake_data_<table>()` functions and a read-write transaction, while a
call that finds nothing to change needs neither.

`anon.pseudo_*()` returns the same value as the upstream PostgreSQL Anonymizer
for the same seed, salt and data files. The values are held by position, the
value with oid `k` at position `k+1`, so a data table should number its rows
from 0 without holes, as the shipped CSV files do. A negative oid, or an oid
of 1000000 or more, is refused when the functions are refreshed.

A refresh locks the data tables in `ACCESS SHARE` mode before anything else.
It waits for a transaction that has truncated one of them, and two
transactions that each truncate a different data table before refreshing
block each other: load the tables in one transaction at a time.
