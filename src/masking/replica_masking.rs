///
/// # Replica Masking
///
use crate::guc;
use crate::log;
use crate::masking;
use crate::utils;
use pgrx::PgRelation;
use pgrx::prelude::*;

//------------------------------------------------------------------------
// User facing functions
//------------------------------------------------------------------------

extension_sql_file!("../../sql/replica_masking.sql", requires = ["anon"]);

#[pg_extern(schema = "anon")]
/// Remove the masking trigger from a table
///
//NOTE:
// `drop_replica_trigger_for_table()` used to live in `lib.rs`, separate
// from it's rust implementation. The old parameter named are kept for backward
// compatibility in cas someone uses the `r => VALUE` syntax in PostgreSQL.
//
fn drop_replica_trigger_for_table(r: pg_sys::Oid) -> Option<bool> {
    let relid = r;
    let tablename = utils::get_relation_qualified_name(relid)?;
    let relint: u32 = relid.into();

    if guc::ANON_NOSUPERUSER.get() && unsafe { pg_sys::superuser() } {
        crate::error::should_not_be_superuser().ereport();
    }

    let fct_schema = guc::ANON_REPLICA_MASKING_SCHEMA
        .get()
        .expect("anon.replica_masking_schema must be configured");

    let sql: String = format_args!(
        include_str!("../templates/sql/drop_replica_trigger.sql"),
        fct_schema = fct_schema.to_string_lossy(),
        relint = relint,
        tablename = tablename,
    )
    .to_string();

    log::debug1!("Anon: {sql}");
    Spi::run(&sql)
        .unwrap_or_else(|_| panic!("Failed to drop replica masking triggers for {tablename}"));

    Some(true)
}

#[pg_extern(schema = "anon")]
/// Create the masking trigger for a given table in a given policy
///
/// IMPORTANT: this function is no t transactionnal !
///
/// The spi::run call will open a new session which means that when the
/// refresh is launched within a transaction, all objects created previously
/// in that transaction (especially tables and security labels) are NOT visible
/// yet for the `create_replica_trigger` script.
///
//NOTE:
// `refresh_repli_trigger_for_tables()` used to live in `lib.rs`, separate
// from it's rust implementation. The old parameter named are kept for backward
// compatibility in cas someone uses the `p => VALUE` syntax in PostgreSQL.
//
fn refresh_replica_trigger_for_table(r: pg_sys::Oid, p: String) -> Option<bool> {
    let (relid, policy) = (r, p);
    if !guc::ANON_REPLICA_MASKING.get() {
        return Some(false);
    }

    if guc::ANON_NOSUPERUSER.get() && unsafe { pg_sys::superuser() } {
        crate::error::should_not_be_superuser().ereport();
    }

    let fct_schema = guc::ANON_REPLICA_MASKING_SCHEMA
        .get()
        .expect("anon.replica_masking_schema must be configured");

    let tablename = utils::get_relation_qualified_name(relid)?;

    let sql: String = format_args!(
        include_str!("../templates/sql/create_replica_trigger.sql"),
        fct_schema = fct_schema.to_string_lossy(),
        relint = relid,
        tablename = tablename,
        new_assignments = trigger_new_assignments(relid, policy.clone())?,
        random = fastrand::u128(..),
    )
    .to_string();

    log::debug1!("Anon: {sql}");

    Spi::run(&sql)
        .unwrap_or_else(|_| panic!("Failed to refresh replica masking triggers for {tablename}"));

    Some(true)
}

//
// The replica masking functions should not be used as masking filters
//
extension_sql!(
    r#"
    SECURITY LABEL FOR anon ON FUNCTION anon.drop_replica_trigger_for_table(OID) IS 'UNTRUSTED';
    SECURITY LABEL FOR anon ON FUNCTION anon.refresh_replica_trigger_for_table(OID,TEXT) IS 'UNTRUSTED';
    "#,
    name = "unstrust_replica_masking_functions",
    requires = ["anon"]
);

/// Return the SQL assignments which will mask the data in a trigger
///
/// ## Example:
///
/// * if a column `fk_user` is masked with `pg_catalog.md5(fk_user)`
/// * the assignment will look like this
///
/// NEW.fk_user = (SELECT CAST(pg_catalog.md5(fk_user) AS text) FROM (SELECT NEW.* ) AS n);
///
fn trigger_new_assignments(relid: pg_sys::Oid, policy: String) -> Option<String> {
    use crate::rule::table::Table;

    // SAFETY: `pg_sys::relation_open()` will raise XX000 if the specified oid
    // isn't a valid relation
    let relation = unsafe { PgRelation::with_lock(relid, pg_sys::AccessShareLock as i32) };
    let when = Table::get_when(relid, &policy);

    let mut assignments = Vec::new();
    for attribute in relation.tuple_desc().iter() {
        if attribute.attisdropped {
            continue;
        }

        let (filter_value, att_is_masked) =
            masking::value_for_att(&relation, attribute, when.clone(), policy.clone());

        // Typically in a for a NEW assignment (INSERT or UPDATE),
        // we only want to overwrite the value of the masked columns
        if att_is_masked {
            assignments.push(format!(
                "NEW.{:?} = (SELECT {} FROM (SELECT NEW.* ) AS n);",
                name_data_to_str(&attribute.attname),
                filter_value
            ));
        }
    }

    if assignments.is_empty() {
        return None;
    }
    Some(assignments.join(" ").to_string())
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

    #[pg_test]
    fn test_trigger_new_assignments() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_person();
        fixture::enable_replica_masking();
        assert_eq!(
            trigger_new_assignments(relid, "does_not_exits".into()),
            None
        );
        assert_eq!(
            trigger_new_assignments(relid, anon.clone()),
            Some(
                "NEW.\"lastname\" = (SELECT CAST(NULL AS text) FROM (SELECT NEW.* ) AS n);".into()
            )
        );
    }

    #[pg_test]
    fn test_trigger_new_assignments_with_quotes() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_user();
        fixture::enable_replica_masking();
        assert_eq!(
            trigger_new_assignments(relid, anon),
            Some(
                "NEW.\"Email\" = (SELECT CAST(anon.fake_email() AS text) FROM (SELECT NEW.* ) AS n);"
                .into()
            )
        );
    }
}
