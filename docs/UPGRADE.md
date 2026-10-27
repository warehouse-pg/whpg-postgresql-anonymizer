Upgrade
=============================================================================

<!-- rumdl-disable-file MD003 -->

Currently there's no way to upgrade easily from a version to another.
The operation `ALTER EXTENSION ... UPDATE ...` is not supported.

You need to drop and recreate the extension after every upgrade.

Upgrade to version 3.3 and further versions
-------------------------------------------------------------------------------


### Salt Rotation

Prior versions contained a bug that would allow malicious masked users to
access the secret salt under certain circumstances. Using that salt they
may be able to unmask personal information using a brute-force method.
It is strongly advise to rotate it, since pseudonymized values may be
reversible or guessable.


### Subqueries in masking rules

In previous versions, using a subquery inside a maskig rule was allowed but
undocumented. It is now forbidden. To write complex masking rules, it is
recommended to create custom masking functions.

### Inlining of functions

Inlining of functions is disabled for transparent dynamic masking because such
function can bypass Pg Anonymizer's protections. This can have a negative impact
on performance if your plans rely on inlining.

### Functions with SQL standard body and transparent dynamic masking

Functions with SQL-standard bodies undergo parse analysis only at creation time.
As a result, transparent dynamic masking would completely miss them. Users
subject to transparent dynamic masking are therefore forbidden from executing
such functions.

This includes:

* functions in contrib extensions that use this form (`citext`, `earthdistance`,
  `lo`, `pageinspect`, `pg_freespacemap`, `xml2` in 18.6),
* masking rules such as: `MASKED WITH FUNCTION mask.stars(num)`, where
  `mask.stars()` has a `RETURN` body, whether the function is used directly or
  through `pg_dump`.

Upgrade to version 3.2 and further versions
-------------------------------------------------------------------------------

### Security Barrier

For security reason, superusers are not forbidden from running any kind of
masking. Following the principle of "Least Privilege", the extension now
refuses to run any masking function on behalf of a superuser.

Especially if you are currently using static masking, replica masking or backup
masking with a superuser, we advise you to create a dedicated role for that.

The previous behaviour can be restored by setting `anon.nosuperuser` to `FALSE`,
in which case the security barrier will be removed and superuser will be able
to execute masking rules at their own risk.

### New import / export format

The JSON schema used for imports / exports has changed between version 3.1 and
3.2. It is recommended to re-export the rules after the upgrade to 3.2

The migration path for export files is:

* Import the rules in anon version N;
* Upgrade anon from version N to N+1;
* Export the rules using the new schema.


Upgrade to version 3.0 and further versions
-------------------------------------------------------------------------------

### PostgreSQL 13 is not supported anymore

PostgreSQL 13 is now EOL.
If you're running PostgreSQL Anonymizer on an
obsolete PostgreSQL version, please upgrade your instance first.

### Legacy Dynamic Masking is fully removed

The "Legacy Dynamic Masking" was the dynamic masking method used in version
1.x. It is now completely removed and replaced by "Transparent Dynamic Masking".

If you are still using Legacy Dynamic Masking in version 2.x, you must
disable it **BEFORE** upgrading the extension with:

``` sql
SELECT anon.stop_legacy_dynamic_masking();
```

### Breaking changes in internal catalogs

If you wrote SQL requests using the `anon.pg_masking_rules` view, you must
replace them with `anon.user_rules` view and adapt accordingly.


Upgrade to version 2.0 and further versions
-------------------------------------------------------------------------------

With version 2, the entire core library was rewritten in Rust. This is a major
change that brings new features, better performances and improved stability.

However the changes are mostly internal and for the most part the public
interface of the extension does not change. A masking policy written with
version 1.3 should work with version 2.0 !

!!! warning New RPM repository !

    Version 2.0 is not available on the PGDG RPM repository.
    If you installed PostgreSQL Anonymizer 1.x using the RPM package, you need
    to install the Dalibo Labs repository with the following command:
    `dnf install https://yum.dalibo.org/labs/dalibo-labs-4-1.noarch.rpm`


Upgrade to version 1.3 and further versions
-------------------------------------------------------------------------------

Starting with version 1.3, the extension enforces a series of security checks
and it will refuse some masking rules that were previously accepted.

Here's a few example of the changes you may need to make to your masking policy



### Using custom masking functions

If you have developed custom masking functions, you now need to place them
inside a dedicated schema and declare that this schema is `trusted`

For example, let's say you have a function `remove_phone` that delete phone
numbers from a `JSONB` field

First create a schema:

```sql
CREATE SCHEMA IF NOT EXISTS my_masks;
```

Then a superuser must declare it as trusted:

```sql
SECURITY LABEL FOR anon ON SCHEMA my_masks IS 'TRUSTED';
```

Now you can write the function:

```sql
CREATE OR REPLACE FUNCTION my_masks.remove_phone(j JSONB)
RETURNS JSONB
AS $$
  SELECT j - ARRAY['phone']
$$
LANGUAGE SQL ;
```

And finally use it in a masking rule:

```sql
SECURITY LABEL FOR anon ON COLUMN player.personal_details
  IS 'MASKED WITH FUNCTION my_masks.remove_phone(personal_details)';
```

See the [Write your own Masks !] section of the doc for more details...

[Write your own Masks !]: masking_functions.md#write-your-own-masks


### Using `pg_catalog` functions


With version 1.3 and later, the `pg_catalog` schema is not longer trusted because
it contains [system administration functions] that should not be used
as masking functions.

[system administration functions]: https://www.postgresql.org/docs/current/functions-admin.html

However the extension provides bindings to some useful and safe commodity
functions from the `pg_catalog` schema.

For instance, the following rule

```sql
SECURITY LABEL FOR anon ON COLUMN employee.phone
  IS 'MASKED WITH FUNCTION md5(phone)'
```

```sql
SECURITY LABEL FOR anon ON COLUMN employee.phone
  IS 'MASKED WITH FUNCTION anon.md5(phone)'
```

See the [Using `pg_catalog` functions] section of the doc for more details...

[Using `pg_catalog` functions]: masking_functions.md#Using-pg_catalog-functions

### Operators

The `MASKED WITH FUNCTION` syntax is now more strict and in particular operators
are not allowed as a masking value.

For instance, until version 1.3

```sql
SECURITY LABEL FOR anon ON COLUMN player.name
  IS 'MASKED WITH FUNCTION anon.fake_first_name() || anon.fake_last_name()';
```

Now operators must be replaced by an actual function. For instance, the `||`
operator would be replaced by `anon.concat`

```sql
SECURITY LABEL FOR anon ON COLUMN player.name
  IS 'MASKED WITH FUNCTION anon.concat(anon.fake_first_name(),anon.fake_last_name())';
```

### Conditional masking rules

The `MASKED WITH VALUE CASE WHEN ...` was never an intended feature but it
work by accident.

Until version 1.3, the syntax below was accepted:

```sql
SECURITY LABEL FOR anon ON COLUMN player.score
  IS 'MASKED WITH VALUE CASE WHEN score IS NULL
                             THEN NULL
                             ELSE anon.random_int_between(0,100)
                             END';
```

The `CASE` syntax is now rejected and can be replaced by the `anon.ternary()`
function:

```sql
SECURITY LABEL FOR anon ON COLUMN player.score
  IS 'MASKED WITH FUNCTION anon.ternary(score IS NULL,
                                        NULL,
                                        anon.random_int_between(0,100)
  )';
```

See the [Conditional Masking] section of the doc for more details...

[Conditional Masking]: masking_functions.md#conditional-masking
