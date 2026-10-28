# Anonymization & Data Masking for WarehousePG

The WarehousePG PostgreSQL Anonymizer extension provides dynamic data masking and static data anonymization directly within the standard database engine.

The goal of the WarehousePG PostgreSQL Anonymizer extension is to provide WarehousePG users with the capability to conceal sensitive Personally Identifiable Information (PII) often required to comply with privacy regulations such as GDPR, HIPAA, or CCPA.

Data anonymization is the process of altering personal data so that individuals can no longer be identified, typically to protect user privacy. The techniques applied by the WarehousePG PostgreSQL Anonymizer extension include both irreversible anonymization and dynamic pseudonymization.


## Installing and Registering the Module

The anon extension is not part of the WarehousePG server; it ships in the separate `edb-whpg19-anonymizer` package. After installing that package on every host of the cluster, load the `anon` library and register and initialize the extension within each target database before using its functions:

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


## Constraint


However, due to the constraints of the WarehousePG MPP architecture, certain dynamic masking features are not supported. A prime example is the `anon.fake_*` family of functions (such as `anon.fake_first_name()`). These functions require dynamically reading pre-generated fake data at runtime. Because the WarehousePG architecture does not allow segment nodes to dynamically perform secondary table reads during query execution, invoking them will result in the following error:

```
ERROR:  function cannot execute on a QE slice because it accesses relation <relation>
```

For Example:

```sql
SECURITY LABEL FOR anon ON COLUMN employees.name IS 'MASKED WITH FUNCTION anon.fake_first_name()';

-- under the role of analyst
SELECT * FROM employees;
ERROR:  function cannot execute on a QE slice because it accesses relation "anon.first_name"  (seg0 slice1 127.0.1.1:7002 pid=1477607)
CONTEXT:  SQL function "fake_first_name" during startup
```

However, standard dynamic masking functions, such as `anon.random_zip()` and `anon.random_date_between()`, etc, are fully supported.

















