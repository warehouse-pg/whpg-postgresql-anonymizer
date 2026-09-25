///
/// # Static Masking
///
use crate::error;
use crate::guc;
use crate::log;
use crate::masking;
use crate::utils;
use pgrx::PgRelation;
use pgrx::bgworkers::*;
use pgrx::prelude::*;
use serde::Deserialize;
use serde::Serialize;
use std::ffi::CString;
use std::ffi::c_char;

/// Return the SQL assignment which will mask the data in a column
/// or null when no masking rule was found
///
fn column_assignment(relid: pg_sys::Oid, colname: String, policy: String) -> Option<String> {
    let attname_cstr = CString::new(colname.clone()).unwrap();
    let attnum = unsafe { pg_sys::get_attnum(relid, attname_cstr.as_ptr() as *const c_char) };

    // ignore system columns
    if attnum < 1 {
        return None;
    }

    let (masking_filter, att_is_masked) =
        masking::masking_value_for_column(relid, attnum.into(), policy)?;

    if !att_is_masked {
        return None;
    }

    Some(format!("{colname:?} = {masking_filter}"))
}

/// Return the SQL assignments which will mask the data in a table
///
fn table_assignments(relid: pg_sys::Oid, policy: String) -> Option<String> {
    // SAFETY: `pg_sys::relation_open()` will raise XX000 if the specified oid
    // isn't a valid relation
    let relation = unsafe { PgRelation::with_lock(relid, pg_sys::AccessShareLock as i32) };

    let mut assignments = Vec::new();
    for attribute in relation.tuple_desc().iter() {
        if attribute.attisdropped {
            continue;
        }

        // We do not want the WHEN clause here, it will be treated as an UPDATE .. WHERE instead
        let (filter_value, att_is_masked) =
            masking::value_for_att(&relation, attribute, None, policy.clone());

        if att_is_masked {
            assignments.push(format!(
                "{:?} = {}",
                name_data_to_str(&attribute.attname),
                filter_value
            ));
        }
    }

    if assignments.is_empty() {
        return None;
    }
    Some(assignments.join(", ").to_string())
}

/// Return the DROP INDEX / CREATE INDEX statements to drop then rebuild the
/// droppable indexes of a relation, or None when there are no droppable indexes
///
fn droppable_indexes_ddl(relid: pg_sys::Oid) -> Option<(String, String)> {
    // We only drop plain secondary indexes: unique, constraint, replica identity,
    // invalid, partitioned, clustered, non-default-tablespace and custom-statistics
    // indexes are kept, because dropping them would change the table semantics or
    // lose an attribute pg_get_indexdef() does not restore. Index comments, also
    // omitted by pg_get_indexdef(), are re-applied after the rebuild.
    let query = "
        SELECT format('DROP INDEX %s', i.indexrelid::regclass),
               pg_catalog.pg_get_indexdef(i.indexrelid)
               || CASE WHEN pg_catalog.obj_description(i.indexrelid, 'pg_class') IS NOT NULL
                       THEN format('; COMMENT ON INDEX %s IS %L',
                                   i.indexrelid::regclass,
                                   pg_catalog.obj_description(i.indexrelid, 'pg_class'))
                       ELSE '' END
        FROM pg_catalog.pg_index i
        JOIN pg_catalog.pg_class c ON c.oid = i.indexrelid
        WHERE i.indrelid = $1
          AND c.relkind = 'i'
          AND i.indisvalid
          AND NOT i.indisunique
          AND NOT i.indisreplident
          AND NOT i.indisclustered
          AND c.reltablespace = 0
          AND NOT EXISTS (SELECT FROM pg_catalog.pg_constraint
                          WHERE conindid = i.indexrelid)
          AND NOT EXISTS (SELECT FROM pg_catalog.pg_inherits
                          WHERE inhrelid = i.indexrelid)
          AND NOT EXISTS (SELECT FROM pg_catalog.pg_attribute
                          WHERE attrelid = i.indexrelid
                            AND COALESCE(attstattarget, -1) <> -1)
        ORDER BY i.indexrelid";

    let ddl: Vec<(String, String)> = Spi::connect(|client| {
        let mut ddl = Vec::new();
        for row in client.select(query, None, &[relid.into()])? {
            let drop_stmt = row
                .get::<String>(1)?
                .expect("DROP statement should not be null");
            let create_stmt = row
                .get::<String>(2)?
                .expect("CREATE statement should not be null");
            ddl.push((drop_stmt, create_stmt));
        }
        Ok::<_, spi::Error>(ddl)
    })
    .expect("Failed to collect the droppable indexes");

    if ddl.is_empty() {
        return None;
    }

    let drops = ddl
        .iter()
        .map(|(d, _)| d.as_str())
        .collect::<Vec<_>>()
        .join(";\n");
    // The droppable indexes all have reltablespace = 0 (they live on the
    // database's default tablespace). pg_get_indexdef() emits no TABLESPACE
    // clause, so the rebuild follows default_tablespace, and a non-empty value
    // would silently move them; force it to '' to rebuild them in place.
    let creates = std::iter::once("SET LOCAL default_tablespace = ''")
        .chain(ddl.iter().map(|(_, c)| c.as_str()))
        .collect::<Vec<_>>()
        .join(";\n");
    Some((drops, creates))
}

/// Check if the relation has a deferrable constraint. Masking such a table
/// emits SET CONSTRAINTS ALL DEFERRED, which queues trigger events that forbid
/// CREATE INDEX in the same transaction, so we skip the optimization
///
fn relation_has_deferrable_constraint(relid: pg_sys::Oid) -> bool {
    let query = "
        SELECT EXISTS (
            SELECT FROM pg_catalog.pg_constraint
            WHERE condeferrable AND $1 IN (conrelid, confrelid)
        )";
    Spi::connect(|client| {
        client
            .select(query, None, &[relid.into()])?
            .first()
            .get_one::<bool>()
    })
    .expect("Failed to check for deferrable constraints")
    .unwrap_or(false)
}

/// Return the DROP INDEX / CREATE INDEX statements to run around the masking of
/// a relation, or None when the option is off or the optimization does not apply
///
fn indexes_to_drop_and_rebuild(relid: pg_sys::Oid, tablename: &str) -> Option<(String, String)> {
    if !guc::ANON_STATIC_MASKING_DROP_INDEXES.get() {
        return None;
    }
    if relation_has_deferrable_constraint(relid) {
        notice!(
            "Table {} has a deferrable constraint, skipping the index drop",
            tablename
        );
        return None;
    }
    droppable_indexes_ddl(relid)
}

/// Apply a masking policy to a column
pub fn anonymize_column(relid: pg_sys::Oid, colname: String, policy: String) -> Option<bool> {
    use crate::rule::table::Table;

    if !guc::ANON_STATIC_MASKING.get() {
        error::feature_not_enabled(
            "Static Masking",
            Some("Check the anon.static_masking parameter".to_string()),
        )
        .ereport();
    }

    // We can't apply a tablesample rules to just a column
    if Table::get_ratio(relid, &policy).is_some() {
        notice!(
            "The TABLESAMPLE rule will be ignored.
            Only anonymize_table() and anonymize_database() can apply sampling rules"
        );
    }

    if guc::ANON_NOSUPERUSER.get() && unsafe { pg_sys::superuser() } {
        error::should_not_be_superuser().ereport();
    }

    let tablename = utils::get_relation_qualified_name(relid)?;

    let Some(assign) = column_assignment(relid, colname.clone(), policy.clone()) else {
        warning!(
            "There is no masking rule for column {:?} in table {}",
            colname.clone(),
            tablename
        );
        return Some(false);
    };

    let where_clause = match Table::get_when(relid, &policy) {
        Some(when) => format!("WHERE {when}"),
        None => "".to_string(),
    };

    let sql = format!(
        "
        SET CONSTRAINTS ALL DEFERRED;
        UPDATE {tablename}
        SET {assign}
        {where_clause};
    "
    );
    log::debug1!("Anon: {sql}");

    Spi::run(&sql).expect("Failed to anonymize column");

    Some(true)
}

/// Apply a masking policy to a relation
pub fn anonymize_table(relid: pg_sys::Oid, policy: String) -> Option<bool> {
    use crate::rule::table::Table;

    if !guc::ANON_STATIC_MASKING.get() {
        error::feature_not_enabled(
            "Static Masking",
            Some("Check the anon.static_masking parameter".to_string()),
        )
        .ereport();
    }

    if guc::ANON_NOSUPERUSER.get() && unsafe { pg_sys::superuser() } {
        error::should_not_be_superuser().ereport();
    }

    let p = policy.clone();
    let mut ratio = Table::get_ratio(relid, &p);
    let tablename = utils::get_relation_qualified_name(relid)?;

    // A sampling ratio rebuilds the relation (CREATE TABLE AS with TABLESAMPLE,
    // then TRUNCATE + INSERT). That is only safe on a plain ordinary table: on
    // a view, a foreign table or a materialized view the rewrite fails, and on
    // a partitioned or inheritance parent the TRUNCATE would cascade and wipe
    // the child rows. In those cases ignore the ratio (like anonymize_column
    // does) and fall back to a plain in-place masking UPDATE.
    if ratio.is_some() && !Table::supports_sampling(relid) {
        notice!(
            "The TABLESAMPLE rule will be ignored on {tablename}. \
            Sampling is only applied to plain tables, not to views, foreign \
            tables, materialized views or partitioned/inherited tables"
        );
        ratio = None;
    }

    let sql: String = if ratio.is_some() {
        // If there's a tablesample ratio then we can't simply update the table.
        // we have to rewrite it completely.
        //
        // /!\ If the table has a foreign key, this will likely fail
        //
        let Some(masking_subquery) = masking::subquery(relid, false, policy) else {
            return Some(false);
        };
        let relint: u32 = relid.into();

        use fake::{Fake, Faker};
        let swap_table = format!("anon_swap_{relint}_{}", Faker.fake::<u32>());

        format!(
            "
            CREATE TEMPORARY TABLE {swap_table}
                AS {masking_subquery};
            TRUNCATE TABLE {tablename};
            INSERT INTO {tablename} SELECT * FROM {swap_table};
            DROP TABLE {swap_table};
        "
        )
    } else {
        let where_clause = match Table::get_when(relid, &policy) {
            Some(when) => format!("WHERE {when}"),
            None => "".to_string(),
        };

        // For compatibility with version 1, instead of returning `Some(false)`
        // we return None/NULL when no rule is found for the table
        //
        let masking_assignments = table_assignments(relid, policy)?;
        format!(
            "
            SET CONSTRAINTS ALL DEFERRED;
            UPDATE {tablename}
            SET {masking_assignments}
            {where_clause}
        "
        )
    };

    // Optionally drop the plain indexes before masking and rebuild them
    // afterwards. The drop, mask and rebuild are concatenated into a single
    // Spi::run: the masking `sql` is already multi-statement, and running them
    // as one statement string keeps them in the caller's single transaction, so
    // a failed mask rolls the DROP back as well.
    let indexes = indexes_to_drop_and_rebuild(relid, &tablename);
    let full_sql = match &indexes {
        Some((drops, creates)) => format!("{drops};\n{sql};\n{creates}"),
        None => sql.clone(),
    };

    log::debug1!("Anon: {full_sql}");
    Spi::run(&full_sql).expect("Failed to anonymize table");

    Some(true)
}

pub fn dispatch_tables_oid(
    group_count: i32,
    group_id: i32,
    oids: &[pg_sys::Oid],
    policy: String,
) -> spi::Result<Option<Vec<pg_sys::Oid>>> {
    let query = "SELECT list_oid FROM anon.dispatch($1, $3, $4) WHERE group_id=$2";
    Spi::connect(|client| {
        client
            .select(
                query,
                None,
                &[
                    group_count.into(),
                    group_id.into(),
                    oids.into(),
                    policy.clone().into(),
                ],
            )?
            .first()
            .get_one()
    })
}

/// Helper to get all OIDs from pg_masking_rules
pub fn get_masked_table_oids(policy: String) -> Result<Vec<pg_sys::Oid>, spi::Error> {
    masked_table_oids(policy, None)
}

/// Same as get_masked_table_oids, restricted to the tables of one schema
pub fn get_masked_table_oids_in_schema(
    schemaname: String,
    policy: String,
) -> Result<Vec<pg_sys::Oid>, spi::Error> {
    masked_table_oids(policy, Some(schemaname))
}

/// A NULL schema means every schema
fn masked_table_oids(
    policy: String,
    schema: Option<String>,
) -> Result<Vec<pg_sys::Oid>, spi::Error> {
    let query = "
        SELECT DISTINCT s.objoid
        FROM pg_catalog.pg_seclabel s
        JOIN pg_catalog.pg_class c ON c.oid = s.objoid
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE s.classoid = 'pg_class'::regclass
        AND s.provider = $1
        AND c.relkind IN ('r', 'p', 'm')
        AND ($2 IS NULL OR n.nspname = $2)
    ";
    Spi::connect(|client| {
        let mut oids = Vec::new();
        for row in client.select(query, None, &[policy.into(), schema.into()])? {
            let oid_opt = row.get::<pg_sys::Oid>(1)?;
            if let Some(oid) = oid_opt {
                oids.push(oid);
            }
        }
        Ok(oids)
    })
}

#[derive(Debug, Serialize, Deserialize)]
pub struct ParallelMaskingWorkerData {
    pub database: pg_sys::Oid,
    pub user: pg_sys::Oid,
    pub policy: String,
    pub tables: Vec<pg_sys::Oid>,
}

// The function is the dbgw function. It iterates over the list of table OIDs.
// The oid list is given through the get_extra() function.
// For all in each list, it executes a transaction using BackgroundWorker::transaction.
// The pid is used to signal its ending to the main caller process.
#[pg_guard]
#[unsafe(no_mangle)]
pub extern "C-unwind" fn bgw_anon(pid: pg_sys::Datum) {
    let _pid = unsafe { i32::from_polymorphic_datum(pid, false, pg_sys::INT4OID) }
        .expect("This argument was set at worker invocation");
    let worker_data = BackgroundWorker::get_extra();
    let worker_data: ParallelMaskingWorkerData =
        serde_json::from_str(worker_data).expect("Failed to deserialize bgworker extra data");

    BackgroundWorker::connect_worker_to_spi_by_oid(
        Some(worker_data.database),
        Some(worker_data.user),
    );

    info!(
        "Background worker {} (PID: {:?}) started with tables oids: {:?}",
        BackgroundWorker::get_name(),
        _pid,
        worker_data.tables
    );

    // Start a single transaction for all tables in the list.
    let result = BackgroundWorker::transaction(|| {
        Spi::connect_mut(|client| {
            // This worker is already one of several parallel jobs, so disable
            // nested parallelism: a parallel index build during the rebuild done
            // by anon.static_masking.drop_indexes would compete with the sibling
            // workers for max_worker_processes and can deadlock. A session SET
            // overrides any ALTER DATABASE/SYSTEM value and lasts for the whole
            // life of the worker.
            client.update("SET max_parallel_maintenance_workers = 0", None, &[])?;
            // Set all deferrable constraints to be checked at the end of the transaction.
            client.update("SET CONSTRAINTS ALL DEFERRED", None, &[])?;
            Ok::<(), pgrx::spi::Error>(())
        })?;

        for table_oid in worker_data.tables.iter() {
            let table_name = match utils::get_relation_qualified_name(*table_oid) {
                Some(name) => name,
                None => {
                    warning!("Could not get table name for OID {}, skipping", table_oid);
                    continue;
                }
            };

            info!(
                "Worker {} processing table: {} (OID: {})",
                BackgroundWorker::get_name(),
                table_name,
                table_oid
            );

            // Anonymize the table directly using anonymize_table function
            match anonymize_table(*table_oid, worker_data.policy.clone()) {
                Some(true) => {
                    info!("Successfully anonymized table: {}", table_name);
                }
                Some(false) => {
                    error!("Failed to anonymize table: {}", table_name);
                }
                None => {
                    warning!("No masking rules found for table: {}", table_name);
                    // Continue processing other tables even if this one has no rules
                }
            }
        }

        Ok::<(), pgrx::spi::Error>(())
    });

    // Handle the result and exit with appropriate code
    match result {
        Ok(_) => {
            info!(
                "Worker {} completed successfully",
                BackgroundWorker::get_name()
            );
            std::process::exit(0);
        }
        Err(e) => {
            error!("Worker {} failed: {}", BackgroundWorker::get_name(), e);
        }
    }
    // No code should follow std::process::exit()
}

//----------------------------------------------------------------------------
// Tests
//----------------------------------------------------------------------------

#[cfg(any(test, feature = "pg_test"))]
#[pg_schema]
mod tests {
    use crate::fixture;
    use crate::label_providers::ANON_DEFAULT_MASKING_POLICY;
    use crate::static_masking::*;

    fn assert_dispatch_result(result: Option<Vec<pg_sys::Oid>>, group: i32, expected: usize) {
        assert!(result.is_some());
        if let Some(ref oids) = result {
            assert_eq!(
                oids.len(),
                expected,
                "Expected {} OIDs in group {}, got {}",
                expected,
                group,
                oids.len()
            );
        }
    }

    #[pg_test]
    fn test_column_assignment() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_person();
        assert_eq!(
            None,
            column_assignment(relid, "firstname".to_string(), anon.clone())
        );
        assert_eq!(
            Some("\"lastname\" = CAST(NULL AS text)".to_string()),
            column_assignment(relid, "lastname".to_string(), anon.clone())
        );
    }

    #[pg_test]
    fn test_column_assignment_with_quotes() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_user();
        assert_eq!(
            column_assignment(relid, "Email".to_string(), anon),
            Some("\"Email\" = CAST(anon.fake_email() AS text)".into())
        );
    }

    #[pg_test]
    fn test_table_assignments() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_person();
        assert_eq!(table_assignments(relid, "does_not_exits".into()), None);
        assert_eq!(
            table_assignments(relid, anon.clone()),
            Some("\"lastname\" = CAST(NULL AS text)".into())
        );
    }

    #[pg_test]
    fn test_table_assignments_with_quotes() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_user();
        assert_eq!(
            table_assignments(relid, anon),
            Some("\"Email\" = CAST(anon.fake_email() AS text)".into())
        );
    }

    #[pg_test]
    fn test_droppable_indexes_ddl_keeps_constraints() {
        let relid = fixture::create_table_employee_with_masked_column();
        assert_eq!(None, droppable_indexes_ddl(relid));
    }

    #[pg_test]
    fn test_relation_has_deferrable_constraint() {
        let employee = fixture::create_table_employee_with_masked_column();
        assert!(!relation_has_deferrable_constraint(employee));
        fixture::create_table_call_history_with_masked_column();
        assert!(relation_has_deferrable_constraint(employee));
    }

    #[pg_test]
    fn test_droppable_indexes_ddl_selects_plain_index() {
        let relid = fixture::create_table_book_with_masked_column();
        let (drops, creates) = droppable_indexes_ddl(relid).unwrap();
        assert!(drops.contains("DROP INDEX") && drops.contains("book_author_idx"));
        assert!(creates.contains("CREATE INDEX book_author_idx"));
        assert!(!drops.contains("book_pkey"));
        // the rebuild pins default_tablespace so indexes keep their tablespace
        assert!(creates.starts_with("SET LOCAL default_tablespace = ''"));
    }

    #[pg_test]
    fn test_indexes_to_drop_and_rebuild_disabled() {
        // book has a droppable index, so None here proves the option gate
        let relid = fixture::create_table_book_with_masked_column();
        assert_eq!(None, indexes_to_drop_and_rebuild(relid, "book"));
    }

    #[pg_test(error = "Anon: Static Masking is not enabled")]
    fn test_anonymize_column_not_enabled() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_person();
        fixture::disable_static_masking();
        anonymize_column(relid, "lastname".to_string(), anon);
    }

    #[pg_test(error = "Anon: Static Masking is not enabled")]
    fn test_anonymize_table_not_enabled() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_person();
        fixture::disable_static_masking();
        anonymize_table(relid, anon);
    }

    #[pg_test]
    fn test_get_tables_oid_should_exists() {
        //given 2 tables person and user with masking rules
        //when dispatch(2,[oids]) is called
        //then it should return a list of OIDs for each group
        //because  person and User are not linked together by a masked key
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_table_person();
        let _relid2 = fixture::create_table_user();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(2, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 1);

        let result = dispatch_tables_oid(2, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 1);

        //if njob = 3 and the number of tables to anonymize is 2
        //then it should return an empty list for the last job
        let result = dispatch_tables_oid(3, 3, &oids, anon.clone());
        assert!(
            result.is_err(),
            "Expected get_tables_oid to return an error"
        );

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_tables_oid_should_not_exists() {
        //given a table without masking rules
        //when dispatch is called
        //then it should return an empty list
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_table_with_defaults();

        let oids = get_masked_table_oids(anon.clone()).unwrap();
        let result = dispatch_tables_oid(2, 2, &oids, anon);
        assert!(
            result.is_err(),
            "Expected get_tables_oid to return an error"
        );
        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_parent_tables_oid_should_exists() {
        //given a table orders and its child orders_details with masking rules
        //when dispatch is called, with 2 parallel jobs
        //then all tables should be dispatch in all groups.
        //because even if both tables are linked through foreign keys
        //the keys are not masked

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_table_orders_with_masked_column();
        let _relid2 = fixture::create_table_orders_details_with_masked_column();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(2, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 1);

        let result = dispatch_tables_oid(2, 2, &[_relid1, _relid2], anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 1);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_parent_only_tables_oid_should_exists() {
        //given a table orders only with masking rules, and tble person with masking rules
        //when dispatch is called, with 2 parallel jobs
        //then both groups are filled.
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_table_orders_with_masked_column();
        let _relid2 = fixture::create_table_orders_details_without_masked_column();
        let _relid3 = fixture::create_table_person();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(2, 1, &oids, anon.clone()).unwrap();
        assert!(result.is_some());
        if let Some(ref oids) = result {
            assert_eq!(
                oids.len(),
                1,
                "Expected 1 OIDs in group 1, got {}",
                oids.len()
            );
        }

        let result = dispatch_tables_oid(2, 2, &[_relid1, _relid2, _relid3], anon.clone()).unwrap();
        assert!(result.is_some());
        if let Some(ref oids) = result {
            assert_eq!(
                oids.len(),
                1,
                "Expected 1 OIDs in group 2, got {}",
                oids.len()
            );
        }
        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_parent_and_child_only_tables_oid_should_exists() {
        //given a table employee only with masking rules, and table call_history both with masking rules
        //tables are linked through foreign keys when dispatch is called, with 2 parallel jobs
        //then one group is filled.
        //because both tables are linked through foreign keys and the key is a masked columns (phone_number)

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_table_employee_with_masked_column();
        let _relid2 = fixture::create_table_call_history_with_masked_column();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(2, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 2);

        let result = dispatch_tables_oid(2, 2, &[_relid1, _relid2], anon.clone());
        assert!(
            result.is_err(),
            "Expected dispatch_tables_oid to return an error"
        );
        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_self_joined_tables_oid_should_exists() {
        //given a table employee with masking rules, and a self join on employee_id
        //given a table call_history also with masking rules
        //tables are not linked together, so when dispatch is called, with 2 parallel jobs
        //then 2 groups are filled.
        //dispatch_tables_oid(2,1) should return a list of OIDs
        //dispatch_tables_oid(2,2) should return a list of OIDs
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_table_employee_with_self_join_and_masked_column();
        let _relid2 = fixture::create_table_call_history_without_fk_with_masked_column();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(2, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 1);

        let result = dispatch_tables_oid(2, 2, &[_relid1, _relid2], anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 1);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_10_linked_tables_and_one_table_alone_should_exists() {
        //given 10  tables customers,products,orders,order_items, with masking rules,
        //given a table employee not linked to any other table with masking rules
        //when get_tables_oid is called, with 5 parallel jobs
        //then 4 groups are filled, all linked tables in the same group, and the employee table in an other group.
        //get_tables_oid(5,1) should return a list of OIDs without NULL values
        //get_tables_oid(5,2) should return a list of OIDs without NULL values
        //get_tables_oid(5,3) should return a list of OIDs without NULL values
        //get_tables_oid(5,4) should return a list of OIDs without NULL values
        //get_tables_oid(5,5) should return a list of OIDs without NULL values
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_table_employee_with_self_join_and_masked_column();
        let _relid2 = fixture::create_4_linked_tables_and_masked_column();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(5, 1, &oids, anon.clone()).unwrap();
        assert!(result.is_some());
        if let Some(ref oids) = result {
            assert!(!oids.is_empty(), "Should have at least one OID");
        }

        let result = dispatch_tables_oid(5, 2, &oids, anon.clone()).unwrap();
        assert!(result.is_some());
        if let Some(ref oids) = result {
            assert!(!oids.is_empty(), "Should have at least one OID");
        }

        let result = dispatch_tables_oid(5, 3, &oids, anon.clone()).unwrap();
        assert!(result.is_some());
        if let Some(ref oids) = result {
            assert!(!oids.is_empty(), "Should have at least one OID");
        }

        let result = dispatch_tables_oid(5, 4, &oids, anon.clone()).unwrap();
        assert!(result.is_some());
        if let Some(ref oids) = result {
            assert!(!oids.is_empty(), "Should have at least one OID");
        }

        let result = dispatch_tables_oid(5, 5, &oids, anon.clone()).unwrap();
        assert!(result.is_some());
        if let Some(ref oids) = result {
            assert!(!oids.is_empty(), "Should have at least one OID");
        }

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_10_linked_tables_by_masked_fk_2_groups() {
        //given 8 linked tables with masking rules on fk,
        // 2 tables with masking rules but not linked,
        //then linked tables with their fk anon should be in the same group.

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_10_tables_with_fk_masked();

        // i want to be sure that for 2 groups, tables are well distributed
        //          group_id |                tables                | sum_rows
        // ----------+--------------------------------------+----------
        //         1 | {235763,235770,235782,235794,235806...} |      320
        //         2 | {235811,235842} |      320
        // (2 rows)
        // in group 1 i expect 8 tables and oid are valid
        // in group 2 i expect 2 tables and oid are valid
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(2, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 8);

        let result = dispatch_tables_oid(2, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 2);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_10_linked_tables_by_masked_fk_3_groups() {
        //given 8 linked tables with masking rules on fk,
        // 2 tables with masking rules but not linked,
        //then linked tables with their fk anon should be in the same group.

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_10_tables_with_fk_masked();

        // for 3 groups
        //  group_id |                tables                | sum_rows
        // ----------+--------------------------------------+----------
        //         1 | {235763,235770,235782,235794,235854} |      320
        //         2 | {235811,235818,235830,235842}        |      220
        //         3 | {235806}                             |      100
        // (3 rows)
        let oids = get_masked_table_oids(anon.clone()).unwrap();
        let result = dispatch_tables_oid(3, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 8);

        let result = dispatch_tables_oid(3, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 1);

        let result = dispatch_tables_oid(3, 3, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 3, 1);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_10_linked_tables_by_masked_fk_4_groups() {
        // given 8 linked tables with masking rules on fk,
        // 2 tables with masking rules but not linked,
        //then linked tables with their fk anon should be in the same group.
        //         test=# with c1 as (
        //     SELECT array_agg(attrelid) as array_agg FROM anon.pg_masking_rules
        //     )
        // select anon.dispatch(4,c1.array_agg) from c1;
        //             dispatch
        // ---------------------------------
        //  (1,"{33948,33955,33967,33979}")
        //  (2,"{33996,34003,34015,34027}")
        //  (3,{33991})
        //  (4,{34039})
        // (4 rows)

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_10_tables_with_fk_masked();

        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(4, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 4);

        let result = dispatch_tables_oid(4, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 4);

        let result = dispatch_tables_oid(4, 3, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 3, 1);

        let result = dispatch_tables_oid(4, 4, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 4, 1);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_10_linked_tables_by_masked_fk_5_groups() {
        //given 10 linked tables with masking rules on fk,
        //then linked tables should be in the same group.
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_10_tables_with_fk_masked();

        // for 5 groups only 4 exists. so the last one should return an error
        //  group_id |            tables             | sum_rows
        // ----------+-------------------------------+----------
        //         1 | {235763,235770,235782,235794} |      220
        //         2 | {235811,235818,235830,235842} |      220
        //         3 | {235806}                      |      100
        //         4 | {235854}                      |      100
        // (4 rows)
        let oids = get_masked_table_oids(anon.clone()).unwrap();
        let result = dispatch_tables_oid(5, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 4);

        let result = dispatch_tables_oid(5, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 4);

        let result = dispatch_tables_oid(5, 3, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 3, 1);

        let result = dispatch_tables_oid(5, 4, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 4, 1);

        let result = dispatch_tables_oid(5, 5, &oids, anon.clone());
        assert!(
            result.is_err(),
            "Expected dispatch_tables_oid(5, 5, &oids, anon) to return an error"
        );

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_5_linked_tables_but_fk_is_not_masked_2_groups() {
        //given 5 linked tables without masking rules on fk, but on other columns (t),
        //then linked tables should not be in the same group.
        // i want to be sure that for 2 groups, tables are well distributed

        // (2 rows)        //  group_id |         tables         | sum_rows
        // ----------+------------------------+----------
        //         1 | {237648,237679,237691} |      210
        //         2 | {237655,237667}        |      110

        // in group 1 i expect 3 tables and oid are valid
        // in group 2 i expect 2 tables and oid are valid

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_5_tables_with_fk_not_masked();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(2, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 3);

        let result = dispatch_tables_oid(2, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 2);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_5_linked_tables_but_fk_is_not_masked_3_groups() {
        //given 5 linked tables without masking rules on fk, but on other columns (t),
        //then linked tables should not be in the same group.

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_5_tables_with_fk_not_masked();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        // i want to be sure that for 3 groups, tables are well distributed
        //  group_id |     tables      | sum_rows
        // ----------+-----------------+----------
        //         1 | {237648,237655} |      110
        //         2 | {237667,237679} |      110
        //         3 | {237691}        |      100

        // in group 1 i expect 2 tables and oid are valid
        // in group 2 i expect 2 tables and oid are valid
        // in group 3 i expect 1 table and oid are valid
        let result = dispatch_tables_oid(3, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 2);

        let result = dispatch_tables_oid(3, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 2);

        let result = dispatch_tables_oid(3, 3, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 3, 1);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_5_linked_tables_with_cycling_fk() {
        //given 5 linked tables with cycling foreign keys with masking rules on fk,
        //then linked tables with their fk anon should be in the same group.

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_5_tables_with_fk_not_anon_but_with_cycling_fk();

        // test=# with c1 as (
        //     SELECT array_agg(attrelid) as array_agg FROM anon.pg_masking_rules
        //     )
        // select anon.dispatch(4,c1.array_agg) from c1;
        //       dispatch
        // ---------------------
        //  (1,"{34548,34555}")
        //  (2,{34567})
        //  (3,{34579})
        //  (4,{34596})
        // (4 rows)

        let oids = get_masked_table_oids(anon.clone()).unwrap();
        let result = dispatch_tables_oid(4, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 2);

        let result = dispatch_tables_oid(4, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 1);

        let result = dispatch_tables_oid(4, 3, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 3, 1);

        let result = dispatch_tables_oid(4, 4, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 4, 1);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_masked_table_oids_in_schema() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let ((sch_a, ta), (sch_b, tb)) = fixture::create_masked_tables_in_two_schemas();

        // The whole database enumeration sees both tables
        let all = get_masked_table_oids(anon.clone()).unwrap();
        assert!(all.contains(&ta) && all.contains(&tb));

        // Each schema enumeration sees only its own table
        assert_eq!(
            get_masked_table_oids_in_schema(sch_a, anon.clone()).unwrap(),
            vec![ta]
        );
        assert_eq!(
            get_masked_table_oids_in_schema(sch_b, anon.clone()).unwrap(),
            vec![tb]
        );

        // An unknown schema yields nothing
        assert!(
            get_masked_table_oids_in_schema("does_not_exist".to_string(), anon)
                .unwrap()
                .is_empty()
        );
    }

    #[pg_test]
    fn test_anonymize_schema() {
        // The test runs as a superuser, lift the default nosuperuser restriction
        Spi::run("SET anon.nosuperuser TO off").unwrap();
        fixture::create_masked_tables_in_two_schemas();

        // Only the target schema is anonymized, the other one is left untouched
        assert_eq!(
            Some(true),
            Spi::get_one::<bool>("SELECT anon.anonymize_schema('sch_a')").unwrap()
        );
        assert_eq!(
            Some(true),
            Spi::get_one::<bool>("SELECT val IS NULL FROM sch_a.ta").unwrap()
        );
        assert_eq!(
            Some(true),
            Spi::get_one::<bool>("SELECT val = 'secret' FROM sch_b.tb").unwrap()
        );
    }

    #[pg_test]
    fn test_anonymize_schema_unknown_returns_null() {
        // A schema with no masked table returns NULL (bool_or over an empty set)
        assert_eq!(
            None,
            Spi::get_one::<bool>("SELECT anon.anonymize_schema('does_not_exist')").unwrap()
        );
    }
}
