use pgrx::pgrx_macros::extension_sql_file;
use pgrx::prelude::*;
#[allow(unused_imports)]
use std::ffi::CString;

mod compat;
mod error;
mod fixture;
mod guc;
mod hooks;
mod impexp;
mod input;
mod label_providers;
mod log;
mod macros;
mod masking;
mod masking_functions;
mod pseudo;
pub mod re;
mod rule;
mod utils;
mod walker;

// Load the SQL functions AFTER the rust functions
// GCOVR_EXCL_START
extension_sql_file!("../sql/anon.sql", name = "anon", finalize);

extension_sql!(
    r#"
    CREATE SCHEMA IF NOT EXISTS anon;
    "#,
    name = "schema",
    bootstrap
);

extension_sql_file!(
    "../sql/fake_data_tables.sql",
    name = "fake_data_tables",
    requires = ["anon"]
);
extension_sql_file!(
    "../sql/init.sql",
    name = "init",
    requires = ["fake_data_tables"]
);

extension_sql_file!("../sql/fake.sql", requires = ["init"]);
extension_sql_file!("../sql/hash.sql", requires = ["init"]);
extension_sql_file!("../sql/pseudo.sql", requires = ["init"]);

extension_sql_file!("../sql/bindings.sql", requires = ["anon"]);
extension_sql_file!("../sql/random.sql", requires = ["anon"]);
extension_sql_file!("../sql/static_masking.sql", requires = ["anon"]);
extension_sql_file!("../sql/parallel_static_masking.sql", requires = ["anon"]);
extension_sql_file!("../sql/replica_masking.sql", requires = ["anon"]);
extension_sql_file!("../sql/custom_values.sql", requires = ["anon"]);
extension_sql_file!("../sql/array.sql", requires = ["anon"]);

// GCOVR_EXCL_STOP

pgrx::pg_module_magic!();

//----------------------------------------------------------------------------
// External Functions
//----------------------------------------------------------------------------

// All external functions are defined in the anon schema

#[pg_schema]
mod anon {
    use crate::impexp;
    use pgrx::prelude::*;

    //------------------------------------------------------------------------
    // Pseudonymization of primary keys
    //------------------------------------------------------------------------
    use crate::pseudo;

    // Their SQL ancestors were SECURITY DEFINER only to reach `anon.shift`
    // through current_setting(), which refuses a SUPERUSER_ONLY parameter.
    // Reading the GUC variable directly needs no privilege of its own, so the
    // clause is gone and these functions now run as their caller.

    #[pg_extern(parallel_safe, cost = 100)]
    pub fn pseudo_shift(i: i64) -> i64 {
        pseudo::shift(i)
    }

    #[pg_extern(parallel_safe, cost = 100)]
    pub fn pseudo_xor(i: i64) -> i64 {
        pseudo::xor(i)
    }

    extension_sql!(
        r#"
    SECURITY LABEL FOR anon ON FUNCTION anon.pseudo_shift(BIGINT) IS 'RESTRICTED';
    SECURITY LABEL FOR anon ON FUNCTION anon.pseudo_xor(BIGINT) IS 'RESTRICTED';
    "#,
        name = "restrict_pseudo_functions",
        requires = [pseudo_shift, pseudo_xor]
    );

    //------------------------------------------------------------------------
    // Utils
    //------------------------------------------------------------------------
    use crate::utils;

    /// Used by the V1 masking engine
    #[pg_extern]
    pub fn get_function_schema(f: String) -> String {
        utils::get_function_schema(f)
    }

    #[pg_extern]
    pub fn export_current_database_rules(provider: default!(String, "'anon'")) -> pgrx::JsonB {
        impexp::export_current_database_rules(provider.as_ref())
    }

    #[pg_extern]
    pub fn export_roles_rules(provider: default!(String, "'anon'")) -> pgrx::JsonB {
        impexp::export_role_rules(provider.as_ref())
    }

    #[pg_extern(volatile, parallel_unsafe)]
    pub fn import_roles_rules(role_rules: pgrx::JsonB, provider: default!(String, "'anon'")) {
        impexp::import_role_rules(role_rules, provider.as_ref())
    }

    #[pg_extern(volatile, parallel_unsafe)]
    pub fn import_database_rules(
        database_rules: pgrx::JsonB,
        provider: default!(String, "'anon'"),
    ) {
        impexp::import_database_rules(database_rules, provider.as_ref())
    }
}

//----------------------------------------------------------------------------
// Initialization
//----------------------------------------------------------------------------

const ANON: &core::ffi::CStr = c"anon";

/// _PG_init() is called when the module is loaded, not when the extension
/// is created. There is presently no way to unload a loaded module.
///
/// # Safety
///
/// The `#[pg_guard]` macro ensures that Rust `panic!()` and Postgres
/// `elog(ERROR)` are properly handled by PGRX. So even if the `extern 'C'
/// functions are declared `unsafe`, they are actually "less unsafe"  than some
/// C functions because of this guard.
///
#[pg_guard]
pub unsafe extern "C-unwind" fn _PG_init() {
    #[allow(static_mut_refs, deprecated)]
    unsafe {
        hooks::register_hooks();
    }
    guc::register_gucs();
    label_providers::register_label_providers();
    log::debug1!("Anon: extension initialized");
}

//----------------------------------------------------------------------------
// Unit tests
//----------------------------------------------------------------------------

#[cfg(any(test, feature = "pg_test"))]
#[pg_schema]
mod tests {
    use crate::anon::*;
    use pgrx::prelude::*;

    #[pg_test]
    #[ignore]
    fn test_pg_init() {
        // not sure how to handle the _PG_init() tests at this level
        // This function is tested via `make installcheck`
    }

    #[pg_test]
    fn test_anon_get_function_schema() {
        assert_eq!(
            get_function_schema("pg_catalog.now()".into()),
            "pg_catalog".to_string()
        );

        assert_eq!(get_function_schema("now()".into()), "".to_string());
    }
}

/// This module is required by `cargo pgrx test` invocations.
/// It must be visible at the root of your extension crate.
#[cfg(test)]
pub mod pg_test {
    pub fn setup(_options: Vec<&str>) {
        // perform one-off initialization when the pg_test framework starts
    }

    pub fn postgresql_conf_options() -> Vec<&'static str> {
        // return any postgresql.conf settings that are required for your tests
        vec![]
    }
}
