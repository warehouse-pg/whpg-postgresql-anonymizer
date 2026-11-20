
SET search_path='';

CREATE OR REPLACE FUNCTION anon.get_related_tables(
  start_table_oid OID,
  policy TEXT
)
RETURNS TABLE (
    table_oid OID
)
LANGUAGE sql
AS
$$
WITH RECURSIVE
    is_masked_oid AS (
        SELECT sl.objoid AS relid,
               sl.objsubid::integer AS attnum
          FROM pg_catalog.pg_seclabel sl
          JOIN pg_catalog.pg_class c ON c.oid = sl.objoid
          JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
         WHERE NOT pg_catalog.current_setting('anon.privacy_by_default')::BOOLEAN
           AND sl.provider = policy
           AND sl.classoid = 'pg_catalog.pg_class'::pg_catalog.regclass
           AND sl.objsubid > 0
           AND n.nspname NOT IN ('pg_catalog', 'information_schema', 'anon')
           AND n.nspname NOT LIKE 'pg\_toast%'

     UNION ALL

       SELECT sl.objoid AS relid,
              sl.objsubid::integer AS attnum
         FROM anon.seclabels sl
         JOIN pg_catalog.pg_class c ON c.oid = sl.objoid
         JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE pg_catalog.current_setting('anon.privacy_by_default')::BOOLEAN
          AND sl.provider = policy
          AND sl.objsubid > 0
          AND n.nspname NOT IN ('pg_catalog', 'information_schema', 'anon')
          AND n.nspname NOT LIKE 'pg\_toast%'
    ),
    children AS (

        SELECT
            conrelid AS related_oid,
            ARRAY[start_table_oid, conrelid] AS path -- Track the full path
        FROM pg_constraint c
        INNER JOIN pg_attribute a_fk ON a_fk.attrelid = c.conrelid AND a_fk.attnum = c.conkey[1] -- Child FK column
        INNER JOIN pg_attribute a_pk ON a_pk.attrelid = c.confrelid AND a_pk.attnum = c.confkey[1] -- Parent PK column
        WHERE c.confrelid = start_table_oid
            AND c.contype = 'f' -- Ensure it is a Foreign Key
            AND (
                -- Option A: Check if the FK column in the child table is masked
                EXISTS (
                    SELECT 1 FROM is_masked_oid
                    WHERE is_masked_oid.relid = c.conrelid
                    AND is_masked_oid.attnum = a_fk.attnum
                )
                OR
                -- Option B: Check if the referenced PK column in the parent table is masked
                EXISTS (
                    SELECT 1 FROM is_masked_oid
                    WHERE is_masked_oid.relid = c.confrelid
                    AND is_masked_oid.attnum = a_pk.attnum
                )
            )

        UNION ALL

        SELECT
            c.conrelid,
            c.conrelid || children.path -- Append the new OID to the path
        FROM pg_constraint c
        INNER JOIN children ON c.confrelid = children.related_oid
        INNER JOIN pg_attribute a_fk ON a_fk.attrelid = c.conrelid AND a_fk.attnum = c.conkey[1]
        INNER JOIN pg_attribute a_pk ON a_pk.attrelid = c.confrelid AND a_pk.attnum = c.confkey[1]
        WHERE c.contype = 'f'
            AND NOT (c.conrelid = ANY(children.path))
            AND (
                EXISTS (
                    SELECT 1 FROM is_masked_oid
                    WHERE is_masked_oid.relid = c.conrelid
                    AND is_masked_oid.attnum = a_fk.attnum
                )
                OR
                EXISTS (
                    SELECT 1 FROM is_masked_oid
                    WHERE is_masked_oid.relid = c.confrelid
                    AND is_masked_oid.attnum = a_pk.attnum
                )
            )

    ),

    parents AS (
        SELECT
            confrelid AS related_oid,
            ARRAY[start_table_oid, confrelid] AS path -- Track the full path
        FROM pg_constraint c
        INNER JOIN pg_attribute a_fk ON a_fk.attrelid = c.conrelid AND a_fk.attnum = c.conkey[1]
        INNER JOIN pg_attribute a_pk ON a_pk.attrelid = c.confrelid AND a_pk.attnum = c.confkey[1]
        WHERE c.conrelid = start_table_oid
            AND c.contype = 'f'
            AND (
                EXISTS (
                    SELECT 1 FROM is_masked_oid
                    WHERE is_masked_oid.relid = c.conrelid
                    AND is_masked_oid.attnum = a_fk.attnum
                )
                OR
                EXISTS (
                    SELECT 1 FROM is_masked_oid
                    WHERE is_masked_oid.relid = c.confrelid
                    AND is_masked_oid.attnum = a_pk.attnum
                )
            )


        UNION ALL

        SELECT
            c.confrelid,
            c.confrelid || parents.path -- Append the new OID to the path
        FROM pg_constraint c
        INNER JOIN parents ON c.conrelid = parents.related_oid
        INNER JOIN pg_attribute a_fk ON a_fk.attrelid = c.conrelid AND a_fk.attnum = c.conkey[1]
        INNER JOIN pg_attribute a_pk ON a_pk.attrelid = c.confrelid AND a_pk.attnum = c.confkey[1]
        WHERE c.contype = 'f'
            AND NOT (c.confrelid = ANY(parents.path))
            AND (
                EXISTS (
                    SELECT 1 FROM is_masked_oid
                    WHERE is_masked_oid.relid = c.conrelid
                    AND is_masked_oid.attnum = a_fk.attnum
                )
                OR
                EXISTS (
                    SELECT 1 FROM is_masked_oid
                    WHERE is_masked_oid.relid = c.confrelid
                    AND is_masked_oid.attnum = a_pk.attnum
                )
            )
    ),

    all_related_oids AS (
        SELECT related_oid FROM children
        UNION
        SELECT related_oid FROM parents
        UNION
        SELECT start_table_oid
    )

SELECT DISTINCT
    r.related_oid AS table_oid
FROM all_related_oids r
INNER JOIN pg_class ON pg_class.oid = r.related_oid
INNER JOIN pg_namespace ON pg_namespace.oid = pg_class.relnamespace
WHERE pg_class.relkind = 'r'
AND pg_namespace.nspname NOT IN ('pg_catalog', 'information_schema', 'anon');
$$;

CREATE OR REPLACE FUNCTION anon.dispatch(
    worker_size integer,
    oids oid[],
    policy TEXT
) RETURNS TABLE ("group_id" integer, list_oid oid[])
AS
$$
DECLARE
    gr_id integer := 0;
    oid_rec RECORD;
    grp RECORD;
    loads bigint[];   -- load per worker
    w integer;
    target integer;
BEGIN
    IF worker_size <= 0 THEN
        RAISE EXCEPTION 'worker_size must be greater than 0';
    END IF;

    -- Weight per table = estimated rows + 1. The +1 gives every table a minimal
    -- cost so equal or empty tables still spread across workers instead of all
    -- landing on worker 1. reltuples is a real that can be -1 or exceed int.
    CREATE TEMP TABLE IF NOT EXISTS temp_oids(oid oid, row_count bigint) ON COMMIT DROP;
    TRUNCATE temp_oids;
    INSERT INTO temp_oids SELECT unnest(oids);
    UPDATE temp_oids t
    SET row_count = GREATEST(c.reltuples, 0)::bigint + 1
    FROM pg_class c
    WHERE t.oid = c.oid;

    -- Keep foreign-key-related tables in the same group: they run on one worker.
    CREATE TEMP TABLE IF NOT EXISTS temp_related_oids(gid integer, related_oid oid) ON COMMIT DROP;
    TRUNCATE temp_related_oids;

    -- WHPG: the leader calls dispatch() once per worker and every call must
    -- build the same groups. On an MPP cluster the temp tables come back in
    -- no fixed order, so ties on row_count need a deterministic tiebreaker;
    -- otherwise two calls can assign one table twice and none to another.
    FOR oid_rec IN SELECT oid FROM temp_oids ORDER BY row_count DESC, oid LOOP
        IF EXISTS (SELECT 1 FROM temp_related_oids WHERE related_oid = oid_rec.oid) THEN
            CONTINUE;
        END IF;
        gr_id := gr_id + 1;

        INSERT INTO temp_related_oids (gid, related_oid)
        SELECT gr_id, table_oid FROM anon.get_related_tables(oid_rec.oid, policy);
    END LOOP;

    -- Weight per group = sum of its tables' weights.
    CREATE TEMP TABLE IF NOT EXISTS temp_group_weight(gid integer, weight bigint) ON COMMIT DROP;
    TRUNCATE temp_group_weight;
    INSERT INTO temp_group_weight
    SELECT r.gid, COALESCE(sum(t.row_count), 0)
    FROM temp_related_oids r
    LEFT JOIN temp_oids t ON t.oid = r.related_oid
    GROUP BY r.gid;

    -- Greedy LPT: assign each group, heaviest first, to the least-loaded worker.
    loads := array_fill(0::bigint, ARRAY[worker_size]);
    CREATE TEMP TABLE IF NOT EXISTS temp_assign(gid integer, worker integer) ON COMMIT DROP;
    TRUNCATE temp_assign;
    FOR grp IN SELECT gid, weight FROM temp_group_weight ORDER BY weight DESC, gid LOOP
        target := 1;
        FOR w IN 2..worker_size LOOP
            IF loads[w] < loads[target] THEN
                target := w;
            END IF;
        END LOOP;
        loads[target] := loads[target] + grp.weight;
        INSERT INTO temp_assign(gid, worker) VALUES (grp.gid, target);
    END LOOP;

    -- One oid list per worker ("group_id" = worker, 1..worker_size).
    RETURN QUERY
    SELECT a.worker,
           array_agg(r.related_oid ORDER BY r.related_oid)
    FROM temp_assign a
    JOIN temp_related_oids r ON r.gid = a.gid
    GROUP BY a.worker
    ORDER BY a.worker;
END;
$$ LANGUAGE plpgsql;

RESET search_path;
