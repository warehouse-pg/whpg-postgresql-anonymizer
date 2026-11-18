use crate::error;
use crate::guc;
use crate::masking::static_masking;
use crate::utils;
use pgrx::bgworkers::*;
use pgrx::prelude::*;
use serde::Deserialize;
use serde::Serialize;

const MAX_BG_WORKERS: i32 = 4;
use pgrx::pg_sys::MyProcPid;

//------------------------------------------------------------------------
// User facing function
//------------------------------------------------------------------------

extension_sql_file!("../../sql/parallel_static_masking.sql", requires = ["anon"]);

#[pg_extern(schema = "anon")]
fn anonymize_database_parallel(jobs: i32, policy: default!(String, "'anon'")) -> Option<bool> {
    let oids = get_masked_table_oids(policy.clone()).unwrap();
    anonymize_tables_parallel(jobs, policy, oids)
}

#[pg_extern(schema = "anon")]
fn anonymize_schema_parallel(
    schemaname: String,
    jobs: i32,
    policy: default!(String, "'anon'"),
) -> Option<bool> {
    let oids = get_masked_table_oids_in_schema(schemaname, policy.clone()).unwrap();
    anonymize_tables_parallel(jobs, policy, oids)
}

/// Dispatch the given masked table OIDs to background workers and wait for
/// them.
fn anonymize_tables_parallel(jobs: i32, policy: String, oids: Vec<pg_sys::Oid>) -> Option<bool> {
    if crate::guc::ANON_NOSUPERUSER.get() && unsafe { pg_sys::superuser() } {
        crate::error::should_not_be_superuser().ereport();
    }

    // Nothing to mask (unknown or empty schema, or no masking rule): return
    // NULL like the non-parallel functions, so a typo does not look like a
    // successful run.
    if oids.is_empty() {
        return None;
    }

    let nworkers = jobs.clamp(1, MAX_BG_WORKERS);
    let notify_pid = unsafe { MyProcPid };
    let current_db = unsafe { pg_sys::MyDatabaseId };
    let current_user = unsafe { pg_sys::GetUserId() };

    let mut workers = Vec::new(); // Store background workers

    let nworkers = nworkers.min(oids.len() as i32);

    // A materialized view cannot be masked in place: a worker would fail to
    // UPDATE it and abort. wait_for_shutdown() cannot report that failure to
    // the coordinator, so the run would look successful while the data stays
    // in cleartext (#668). Reject it up front, before launching any worker.
    for oid in oids.iter() {
        if let Err(e) = static_masking::eligible(*oid) {
            e.ereport();
        }
    }

    let oid_list = oids
        .iter()
        .map(|o| {
            let n: u32 = (*o).into();
            n.to_string()
        })
        .collect::<Vec<_>>()
        .join(",");
    let unmaskable = Spi::get_one::<String>(&format!(
        "SELECT string_agg(oid::regclass::text, ', ' ORDER BY oid::regclass::text) \
         FROM pg_catalog.pg_class \
         WHERE oid = ANY(ARRAY[{oid_list}]::oid[]) AND relkind = 'm'"
    ))
    .ok()
    .flatten();
    if let Some(names) = unmaskable {
        error!(
            "Anon: {names} cannot be masked \
             (a materialized view cannot be masked in place)"
        );
    }

    for group_idx in 0..nworkers {
        let tables = dispatch_tables_oid(nworkers, group_idx + 1, &oids, policy.clone())
            .expect("Failed to get split table groups");
        debug1!(
            "The full list of tables: {:?} was dispatched for group{} as: {:?}",
            oids,
            group_idx + 1,
            tables
        );
        if let Some(tables) = tables {
            // Mask only the requested tables. dispatch()'s foreign-key
            // grouping can pull in related tables from other schemas; those
            // stay out of scope (anonymize_schema_parallel is schema-bounded).
            let tables: Vec<pg_sys::Oid> =
                tables.into_iter().filter(|t| oids.contains(t)).collect();
            if tables.is_empty() {
                continue;
            }
            let worker_data = ParallelMaskingWorkerData {
                database: current_db,
                user: current_user,
                policy: policy.clone(),
                tables,
                guc_privacy_by_default: crate::guc::ANON_PRIVACY_BY_DEFAULT.get(),
            };
            let worker_data = serde_json::to_string(&worker_data)
                .expect("Failed to serialize bgwriter extra data");

            assert!(
                worker_data.len() < 128,
                "Worker init failed: The exta data sent to the worker is too big (>127 chars)"
            );

            let worker = BackgroundWorkerBuilder::new(&format!("worker_{}", group_idx))
                .set_function("bgw_anon")
                .set_library("anon")
                .set_notify_pid(notify_pid)
                .set_argument(notify_pid.into_datum())
                .set_extra(&worker_data)
                .enable_shmem_access(None)
                .enable_spi_access()
                .load_dynamic();
            let worker: DynamicBackgroundWorker = worker.expect("Failed to load bg worker");
            worker
                .wait_for_startup()
                .expect("Failed to wait for startup");
            workers.push(worker);
        }
    }

    // Wait for all workers to complete and handle their results
    for (idx, worker) in workers.into_iter().enumerate() {
        // Get the PID before waiting (while worker is still running)
        let worker_pid = match worker.pid() {
            Ok(pid) => {
                debug1!("Background worker worker_{} has PID: {}", idx, pid);
                Some(pid)
            }
            Err(_e) => {
                debug1!("Could not get PID for worker worker_{}", idx);
                None
            }
        };

        // Wait for the worker to finish and handle the result
        match worker.wait_for_shutdown() {
            Ok(()) => {
                debug1!(
                    "Background worker worker_{} (PID: {:?}) completed successfully",
                    idx,
                    worker_pid
                );
            }
            Err(_e) => {
                debug1!(
                    "Background worker worerk_{} (PID: {:?}) failed",
                    idx,
                    worker_pid
                );
            }
        }
    }
    Some(true)
}

//------------------------------------------------------------------------
// Internal function
//------------------------------------------------------------------------

fn dispatch_tables_oid(
    group_count: i32,
    group_id: i32,
    oids: &[pg_sys::Oid],
    policy: String,
) -> spi::Result<Option<Vec<pg_sys::Oid>>> {
    let query = r#"SELECT list_oid FROM anon.dispatch($1, $3, $4) WHERE "group_id"=$2"#;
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
fn get_masked_table_oids(policy: String) -> Result<Vec<pg_sys::Oid>, spi::Error> {
    masked_table_oids(policy, None)
}

/// Same as get_masked_table_oids, restricted to the tables of one schema
fn get_masked_table_oids_in_schema(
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
    let query = if !guc::ANON_PRIVACY_BY_DEFAULT.get() {
        "
            SELECT DISTINCT s.objoid
            FROM pg_catalog.pg_seclabel s
            JOIN pg_catalog.pg_class c ON c.oid = s.objoid
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE s.classoid = 'pg_class'::regclass
            AND s.provider = $1
            -- restrict to tables, partitions, fdw, matviews
            -- matviews will be rejected later in the process with a proper error
            AND c.relkind IN ('r', 'p', 'f', 'm')
            AND n.nspname NOT IN ('pg_catalog', 'information_schema', 'anon', 'gp_toolkit')
            AND n.nspname NOT LIKE 'pg\\_toast%'
            AND ($2 IS NULL OR n.nspname = $2)
        "
    } else {
        // in anon.seclabels table and partition share the table tag
        "
            SELECT DISTINCT objoid
            FROM anon.seclabels s
            JOIN pg_catalog.pg_class c ON c.oid = s.objoid
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE s.objtype IN ('table', 'materialized view')
            -- restrict to tables, partitions, fdw, matviews
            -- matviews will be rejected later in the process with a proper error
            AND c.relkind IN ('r', 'p', 'f', 'm')
            AND s.provider = $1
            AND n.nspname NOT IN ('pg_catalog', 'information_schema', 'anon', 'gp_toolkit')
            AND n.nspname NOT LIKE 'pg\\_toast%'
            AND ($2 IS NULL OR n.nspname = $2)
        "
    };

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

//------------------------------------------------------------------------
// Background worker
//------------------------------------------------------------------------

/// The parallel masking worker data sent by the leader
///
/// The parallel worker starts a new session, all parameters set in
/// the leader's environment must be sent via this struct to be
/// initialised in the workers's session.
///
/// This area is limited to 128 chars including the null terminator. To
/// save space we serialize with small name. IT DOESN'T SOLVE THE PROBLEM.
#[derive(Debug, Serialize, Deserialize)]
struct ParallelMaskingWorkerData {
    #[serde(rename = "d")]
    pub database: pg_sys::Oid,
    #[serde(rename = "u")]
    pub user: pg_sys::Oid,
    #[serde(rename = "p")]
    pub policy: String,
    #[serde(rename = "g")]
    pub guc_privacy_by_default: bool,
    #[serde(rename = "t")]
    pub tables: Vec<pg_sys::Oid>,
}

// The function is the dbgw function. It iterates over the list of table OIDs.
// The oid list is given through the get_extra() function.
// For all in each list, it executes a transaction using BackgroundWorker::transaction.
// The pid is used to signal its ending to the main caller process.
#[pg_guard]
#[unsafe(no_mangle)]
extern "C-unwind" fn bgw_anon(pid: pg_sys::Datum) {
    let _pid = unsafe { i32::from_polymorphic_datum(pid, false, pg_sys::INT4OID) }
        .expect("The process pid was sent during worker invocation");
    let worker_data = BackgroundWorker::get_extra();
    let worker_data: ParallelMaskingWorkerData =
        serde_json::from_str(worker_data).expect("Failed to deserialize bgworker extra data");

    BackgroundWorker::connect_worker_to_spi_by_oid(
        Some(worker_data.database),
        Some(worker_data.user),
    );

    // We set the privacy_by_default to on if it was set in the leader's session
    if worker_data.guc_privacy_by_default {
        unsafe {
            pg_sys::SetConfigOption(
                c"anon.privacy_by_default".as_ptr(),
                c"true".as_ptr(),
                pg_sys::GucContext::PGC_SUSET,
                pg_sys::GucSource::PGC_S_SESSION,
            )
        };
    };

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
            match static_masking::anonymize_table(*table_oid, worker_data.policy.clone()) {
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
    use super::*;
    use crate::fixture;
    use crate::label_providers::ANON_DEFAULT_MASKING_POLICY;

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

        // 3 tables over 2 workers: both groups are filled and every table is
        // dispatched. The exact split depends on the schedule, so we don't pin it.
        let g1 = dispatch_tables_oid(2, 1, &[_relid1, _relid2, _relid3], anon.clone()).unwrap();
        let g2 = dispatch_tables_oid(2, 2, &[_relid1, _relid2, _relid3], anon.clone()).unwrap();
        let n1 = g1.map_or(0, |o| o.len());
        let n2 = g2.map_or(0, |o| o.len());
        assert!(n1 > 0, "group 1 should be filled, got {}", n1);
        assert!(n2 > 0, "group 2 should be filled, got {}", n2);
        assert_eq!(
            n1 + n2,
            3,
            "all 3 tables should be dispatched, got {}",
            n1 + n2
        );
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
    fn test_dispatch_balances_big_tables_across_workers() {
        // Two big and two small independent tables over 2 workers: the two big
        // tables must land on DIFFERENT workers. The old contiguous split piled
        // both of them onto worker 1.
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        pgrx::Spi::run(
            "CREATE TABLE bal_big1(v text);   INSERT INTO bal_big1   SELECT 'x' FROM generate_series(1,1000);
             CREATE TABLE bal_big2(v text);   INSERT INTO bal_big2   SELECT 'x' FROM generate_series(1,1000);
             CREATE TABLE bal_small1(v text); INSERT INTO bal_small1 SELECT 'x' FROM generate_series(1,10);
             CREATE TABLE bal_small2(v text); INSERT INTO bal_small2 SELECT 'x' FROM generate_series(1,10);
             ANALYZE bal_big1, bal_big2, bal_small1, bal_small2;
             SECURITY LABEL FOR anon ON COLUMN bal_big1.v   IS 'MASKED WITH VALUE ''m''';
             SECURITY LABEL FOR anon ON COLUMN bal_big2.v   IS 'MASKED WITH VALUE ''m''';
             SECURITY LABEL FOR anon ON COLUMN bal_small1.v IS 'MASKED WITH VALUE ''m''';
             SECURITY LABEL FOR anon ON COLUMN bal_small2.v IS 'MASKED WITH VALUE ''m''';",
        )
        .unwrap();

        let big1: pg_sys::Oid = pgrx::Spi::get_one("SELECT 'bal_big1'::regclass::oid")
            .unwrap()
            .unwrap();
        let big2: pg_sys::Oid = pgrx::Spi::get_one("SELECT 'bal_big2'::regclass::oid")
            .unwrap()
            .unwrap();

        let oids = get_masked_table_oids(anon.clone()).unwrap();
        let group1 = dispatch_tables_oid(2, 1, &oids, anon.clone())
            .unwrap()
            .unwrap_or_default();

        // Exactly one of the two big tables is in group 1 iff they are split.
        assert_ne!(
            group1.contains(&big1),
            group1.contains(&big2),
            "the two big tables should be balanced across different workers"
        );

        pgrx::Spi::run("DROP TABLE bal_big1, bal_big2, bal_small1, bal_small2;").unwrap();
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

        // Two FK chains of 4 tables (equal weight) plus two standalone tables:
        // LPT puts one chain on each worker, then one standalone on each.
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(2, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 5);

        let result = dispatch_tables_oid(2, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 5);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_10_linked_tables_by_masked_fk_3_groups() {
        //given 8 linked tables with masking rules on fk,
        // 2 tables with masking rules but not linked,
        //then linked tables with their fk anon should be in the same group.

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_10_tables_with_fk_masked();

        // Two FK chains of 4 tables (equal weight) plus two standalone tables:
        // LPT puts one chain on each of the first two workers and both
        // standalone tables on the third.
        let oids = get_masked_table_oids(anon.clone()).unwrap();
        let result = dispatch_tables_oid(3, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 4);

        let result = dispatch_tables_oid(3, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 4);

        let result = dispatch_tables_oid(3, 3, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 3, 2);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_10_linked_tables_by_masked_fk_4_groups() {
        // given 8 linked tables with masking rules on fk,
        // 2 tables with masking rules but not linked,
        // then linked tables with their fk anon should be in the same group.
        //
        // The expected repartition is;
        // * grp 1: 4 tables
        // * grp 2: 4 tables
        // * grp 3: 1 table
        // * grp 4: 1 table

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

        // The FK columns are not masked, so the 5 tables stay ungrouped and
        // LPT spreads them by weight across the two workers.
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_5_tables_with_fk_not_masked();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        let result = dispatch_tables_oid(2, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 2);

        let result = dispatch_tables_oid(2, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 3);

        fixture::clean_tables();
    }

    #[pg_test]
    fn test_get_5_linked_tables_but_fk_is_not_masked_3_groups() {
        //given 5 linked tables without masking rules on fk, but on other columns (t),
        //then linked tables should not be in the same group.

        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let _relid1 = fixture::create_5_tables_with_fk_not_masked();
        let oids = get_masked_table_oids(anon.clone()).unwrap();

        // The FK columns are not masked, so the 5 tables stay ungrouped: the two
        // heaviest go to their own worker, the rest pile on the third.
        let result = dispatch_tables_oid(3, 1, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 1, 1);

        let result = dispatch_tables_oid(3, 2, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 2, 1);

        let result = dispatch_tables_oid(3, 3, &oids, anon.clone()).unwrap();
        assert_dispatch_result(result, 3, 3);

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
