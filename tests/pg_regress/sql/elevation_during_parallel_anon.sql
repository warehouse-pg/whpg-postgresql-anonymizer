
--
-- Setup: We cannot use a transaction to rollback the changes because the update
-- of pg_roles is done in the bgworker's transaction.
--

CREATE EXTENSION anon;
CREATE USER hacker;
GRANT CREATE ON SCHEMA public TO hacker;

--
-- Exploit
--
SET ROLE hacker;
CREATE TABLE public.test (id int PRIMARY KEY, name text NOT NULL);

SECURITY LABEL FOR anon ON COLUMN public.test.name
  IS 'MASKED WITH FUNCTION anon.dummy_name()';

CREATE FUNCTION public.attack() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  ALTER ROLE hacker SUPERUSER;
END
$$;

-- Fire arbitrary SQL whenever public.test is UPDATED
CREATE RULE audit AS ON UPDATE TO public.test DO ALSO SELECT public.attack();

SELECT rolsuper IS FALSE FROM pg_roles WHERE rolname = 'hacker';

-- Trigger the superuser background worker
SELECT anon.anonymize_database_parallel(1);

SELECT rolsuper IS FALSE FROM pg_roles WHERE rolname = 'hacker';

--
-- Cleanup
--

RESET ROLE;

DROP TABLE public.test;
DROP FUNCTION public.attack();
REVOKE CREATE ON SCHEMA public FROM hacker;
DROP ROLE hacker;
DROP EXTENSION anon;
