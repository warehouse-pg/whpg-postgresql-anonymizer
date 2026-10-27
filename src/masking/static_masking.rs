use crate::error;
use crate::guc;
use crate::log;
use crate::masking::subquery;
use crate::masking::value_for_att;
use crate::utils;
use pgrx::PgRelation;
use pgrx::prelude::*;
use std::ffi::CString;
use std::ffi::c_char;

//------------------------------------------------------------------------
// User facing function
//------------------------------------------------------------------------

extension_sql_file!("../../sql/static_masking.sql", requires = ["anon"]);
extension_sql_file!("../../sql/static_noise.sql", requires = ["anon"]);

//NOTE:
// Here we need to declare manually the SQL mapping function because
// currently (july 2024), PGRX does not support the REGCLASS type
//    https://github.com/pgcentralfoundation/pgrx/issues/1773
//
#[pg_extern(
    schema = "anon",
    sql = "
        CREATE FUNCTION anon.anonymize_column(tablename OID, colname TEXT, policy TEXT)
        RETURNS BOOLEAN
        AS 'MODULE_PATHNAME', 'anonymize_column_wrapper'
        LANGUAGE C STRICT;

        CREATE FUNCTION anon.anonymize_column(tablename TEXT, colname TEXT, policy TEXT)
        RETURNS BOOLEAN
        AS $$ SELECT anon.anonymize_column(tablename::REGCLASS::OID, colname, policy); $$
        LANGUAGE SQL STRICT;

        CREATE FUNCTION anon.anonymize_column(tablename TEXT, colname NAME, policy TEXT)
        RETURNS BOOLEAN
        AS $$ SELECT anon.anonymize_column(tablename::REGCLASS::OID, colname::TEXT, policy); $$
        LANGUAGE SQL STRICT;

        CREATE FUNCTION anon.anonymize_column(tablename TEXT, colname NAME)
        RETURNS BOOLEAN
        AS $$ SELECT anon.anonymize_column(tablename::REGCLASS::OID, colname::TEXT, 'anon'::TEXT); $$
        LANGUAGE SQL STRICT;
    "
)]
/// Apply a masking policy to a column
///
//NOTE:
// `anonymize_colum()` used to live in `lib.rs`, separate from it's rust
// implementation. The old parameter named are kept for backward compatibility
// in cas someone uses the `p => VALUE` syntax in PostgreSQL
//
fn anonymize_column(r: pg_sys::Oid, c: String, p: String) -> Option<bool> {
    use crate::rule::table::Table;
    let (relid, colname, policy) = (r, c, p);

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

    if let Err(e) = eligible(relid) {
        e.ereport();
    };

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

    // We analyze the whole table because there might be multivariate statistics
    // on it. We would miss them if we only analyze the column.
    let sql = format!(
        "
        SET CONSTRAINTS ALL DEFERRED;
        SET row_security TO 'off';
        UPDATE {tablename}
        SET {assign}
        {where_clause};
        RESET row_security;
        ANALYZE {tablename};
    "
    );
    log::debug1!("Anon: {sql}");

    Spi::run(&sql).expect("Failed to anonymize column");

    Some(true)
}

#[pg_extern(sql = "
        CREATE FUNCTION anon.anonymize_table(tablename OID, policy TEXT)
        RETURNS BOOLEAN
        AS 'MODULE_PATHNAME', 'anonymize_table_wrapper'
        LANGUAGE C STRICT;

        CREATE FUNCTION anon.anonymize_table(tablename TEXT, policy TEXT)
        RETURNS BOOLEAN
        AS $$ SELECT anon.anonymize_table(tablename::REGCLASS::OID, policy); $$
        LANGUAGE SQL STRICT;

        CREATE FUNCTION anon.anonymize_table(tablename REGCLASS)
        RETURNS BOOLEAN
        AS $$ SELECT anon.anonymize_table(tablename::OID, 'anon'); $$
        LANGUAGE SQL STRICT;

        CREATE FUNCTION anon.anonymize_table(tablename TEXT)
        RETURNS BOOLEAN
        AS $$ SELECT anon.anonymize_table(tablename::REGCLASS::OID, 'anon'); $$
        LANGUAGE SQL STRICT;
    ")]
/// Apply a masking policy to a relation
///
//NOTE:
// `anonymize_table()` used to live in `lib.rs`, separate from it's rust
// implementation. The old parameter named are kept for backward compatibility
// in cas someone uses the `p => VALUE` syntax in PostgreSQL
//
pub fn anonymize_table(r: pg_sys::Oid, p: String) -> Option<bool> {
    use crate::rule::table::Table;
    let (relid, policy) = (r, p);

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

    if let Err(e) = eligible(relid) {
        e.ereport();
    };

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
        if unsafe {
            pg_sys::check_enable_rls(relid, pg_sys::GetUserId(), true)
                == pg_sys::CheckEnableRlsResult::RLS_ENABLED as i32
                && !pg_sys::has_bypassrls_privilege(pg_sys::GetUserId())
        } {
            error!(
                "The relation {tablename} has a RLS policy and a TABLESAMPLE \
                anonymization rule. The anonymization role has to have the \
                BYPASSRLS attribute or be the owner of the relation with NO \
                FORCE ROW LEVEL SECURITY to perform anonymization on such a \
                relation."
            );
        }

        // If there's a tablesample ratio then we can't simply update the table.
        // we have to rewrite it completely.
        //
        // /!\ If the table has a foreign key, this will likely fail
        //
        // INSERT ... SELECT * is rejected for a GENERATED ALWAYS identity
        // column and for a stored generated column. List every non-generated
        // attribute so identity values are kept and generated columns are
        // recomputed. OVERRIDING SYSTEM VALUE is valid even with no identity.
        let Some(masking_subquery) = subquery(relid, false, policy) else {
            return Some(false);
        };
        let relint: u32 = relid.into();

        use fake::{Fake, Faker};
        let swap_table = format!("anon_swap_{relint}_{}", Faker.fake::<u32>());
        let columns = insertable_columns(relid);

        format!(
            "
            CREATE TEMPORARY TABLE {swap_table}
                AS {masking_subquery};
            TRUNCATE TABLE {tablename};
            INSERT INTO {tablename} ({columns}) OVERRIDING SYSTEM VALUE
            SELECT {columns} FROM {swap_table};
            DROP TABLE {swap_table};
            ANALYZE {tablename};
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
            SET row_security TO 'off';
            UPDATE {tablename}
            SET {masking_assignments}
            {where_clause};
            RESET row_security;
            ANALYZE {tablename};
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

#[pg_extern(schema = "anon")]
//FIXME: this declaration should be removed when anon.pg_masking_rules is
//removed
fn masking_value_for_column(r: pg_sys::Oid, c: i32, p: String) -> Option<String> {
    Some(super::masking_value_for_column(r, c, p)?.0)
}

//NOTE:
// Static masking function should not be used as masking filters, because they could
// create infinite loops!
extension_sql!(
    r#"
    SECURITY LABEL FOR anon ON FUNCTION anon.anonymize_column(TEXT,NAME) IS 'UNTRUSTED';
    SECURITY LABEL FOR anon ON FUNCTION anon.anonymize_table(TEXT) IS 'UNTRUSTED';
    SECURITY LABEL FOR anon ON FUNCTION anon.masking_value_for_column IS 'UNTRUSTED';
    "#,
    name = "unstrust_static_masking_functions",
    requires = ["anon"]
);

//------------------------------------------------------------------------
// Internal function
//------------------------------------------------------------------------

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
        super::masking_value_for_column(relid, attnum.into(), policy)?;

    if !att_is_masked {
        return None;
    }

    let quoted_colname = pgrx::spi::quote_identifier(&colname);
    Some(format!("{quoted_colname} = {masking_filter}"))
}

/// Non-generated, non-dropped attributes, in tuple-descriptor order.
///
/// Identity columns have `attgenerated == 0` and stay in the list. Stored
/// and virtual generated columns are left out so PostgreSQL recomputes them.
///
fn insertable_columns(relid: pg_sys::Oid) -> String {
    // SAFETY: `pg_sys::relation_open()` will raise XX000 if the specified oid
    // isn't a valid relation
    let relation = unsafe { PgRelation::with_lock(relid, pg_sys::AccessShareLock as i32) };

    let mut columns = Vec::new();
    for attribute in relation.tuple_desc().iter() {
        if attribute.attisdropped || attribute.attgenerated != 0 {
            continue;
        }
        columns.push(utils::quote_name_data(&attribute.attname).to_string());
    }
    columns.join(", ")
}

/// Relation kinds eligible for static masking
const ALLOWED_RELKINDS: &[c_char] = &[
    pg_sys::RELKIND_RELATION as c_char,          // 'r' ordinary table
    pg_sys::RELKIND_FOREIGN_TABLE as c_char,     // 'f' foreign table (FDW)
    pg_sys::RELKIND_PARTITIONED_TABLE as c_char, // 'p' partitioned parent
];

/// Check if relation is eligible to static masking
///
pub fn eligible(relid: pg_sys::Oid) -> Result<(), error::AnonError> {
    let Some(kind) = utils::relkind_of(relid) else {
        return Err(error::relation_does_not_exists(relid));
    };
    if !ALLOWED_RELKINDS.contains(&kind) {
        let Some(relname) = utils::get_relation_qualified_name(relid) else {
            return Err(error::relation_does_not_exists(relid));
        };
        return Err(error::not_eligible_for(&relname, "static masking"));
    }
    Ok(())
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
            value_for_att(&relation, attribute, None, policy.clone());

        let quoted_attname = utils::quote_name_data(&attribute.attname);
        if att_is_masked {
            assignments.push(format!("{quoted_attname} = {filter_value}"));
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
    fn test_column_assignment() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_person();
        assert_eq!(
            None,
            column_assignment(relid, "firstname".to_string(), anon.clone())
        );
        assert_eq!(
            Some("lastname = CAST(NULL AS text)".to_string()),
            column_assignment(relid, "lastname".to_string(), anon.clone())
        );
    }

    #[pg_test]
    fn test_column_assignement_weird_names() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_with_weird_columns();
        assert_eq!(
            Some("\"-\" = CAST('x' AS text)".to_string()),
            column_assignment(relid, "-".to_string(), anon.clone())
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
    fn test_insertable_columns_skips_generated_and_dropped() {
        let relid = fixture::create_table_with_defaults();
        assert_eq!(
            insertable_columns(relid),
            "id, col_with_default, col_with_complex_default, col_without_default"
        );
    }

    #[pg_test]
    fn test_table_assignments() {
        let anon = ANON_DEFAULT_MASKING_POLICY.to_string();
        let relid = fixture::create_table_person();
        assert_eq!(table_assignments(relid, "does_not_exits".into()), None);
        assert_eq!(
            table_assignments(relid, anon.clone()),
            Some("lastname = CAST(NULL AS text)".into())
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
    fn test_anon_masking_value_for_column() {
        let oid = fixture::create_table_person();
        // dropped column
        assert_eq!(masking_value_for_column(oid, 1, "anon".into()), None);
        // column without a mask
        assert_eq!(
            masking_value_for_column(oid, 2, "anon".into()),
            Some("firstname".into())
        );
        assert_eq!(
            masking_value_for_column(oid, 2, "does_not_exist".into()),
            Some("firstname".into())
        );
        // masked_column
        assert_eq!(
            masking_value_for_column(oid, 3, "anon".into()),
            Some("CAST(NULL AS text)".into())
        );
        assert_eq!(
            masking_value_for_column(oid, 3, "does_not_exist".into()),
            Some("lastname".into())
        );
    }

    #[pg_test(error = "could not open relation with OID 0")]
    fn test_anon_masking_value_for_column_invalid_oid() {
        masking_value_for_column(pg_sys::InvalidOid, 2, "anon".into());
    }
}
