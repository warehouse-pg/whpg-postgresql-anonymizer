///
/// # Pseudonymization of primary keys
///
/// Both hide an id behind the secret `anon.shift` distance. The GUC is
/// SUPERUSER_ONLY, which is why the SQL ancestors needed SECURITY DEFINER to
/// read it through current_setting().
///
use crate::guc;
use pgrx::prelude::*;

extension_sql_file!("../../sql/pseudo.sql", requires = ["init"]);

// Their SQL ancestors were SECURITY DEFINER only to reach `anon.shift`
// through current_setting(), which refuses a SUPERUSER_ONLY parameter.
// Reading the GUC variable directly needs no privilege of its own, so the
// clause is gone and these functions now run as their caller.

#[pg_extern(schema = "anon", parallel_safe, cost = 100)]
fn pseudo_shift(i: i64) -> i64 {
    // NUMERIC in the SQL version, i128 here, to dodge the BIGINT overflow of
    // `i + shift`. Both truncate toward zero, so a negative id keeps its sign.
    ((i as i128 + guc::ANON_SHIFT.get() as i128) % (i64::MAX as i128)) as i64
}

#[pg_extern(schema = "anon", parallel_safe, cost = 100)]
fn pseudo_xor(i: i64) -> i64 {
    i ^ guc::ANON_SHIFT.get() as i64
}

extension_sql!(
    r#"
    SECURITY LABEL FOR anon ON FUNCTION anon.pseudo_shift(BIGINT) IS 'RESTRICTED';
    SECURITY LABEL FOR anon ON FUNCTION anon.pseudo_xor(BIGINT) IS 'RESTRICTED';
    "#,
    name = "restrict_pseudo_functions",
    requires = [pseudo_shift, pseudo_xor]
);

//----------------------------------------------------------------------------
// Tests
//----------------------------------------------------------------------------

#[cfg(any(test, feature = "pg_test"))]
#[pg_schema]
mod tests {
    use super::*;

    fn set_shift(v: i32) {
        Spi::run(&format!("SET anon.shift TO {v}")).unwrap();
    }

    #[pg_test]
    fn test_shift() {
        set_shift(10);
        assert_eq!(pseudo_shift(0), 10);
        assert_eq!(pseudo_shift(-10), 0);
        // the sum leaves the BIGINT range and the modulo brings it back,
        // which is also why the function is not injective on the bounds
        assert_eq!(pseudo_shift(i64::MAX), 10);
        assert_eq!(pseudo_shift(i64::MIN), i64::MIN + 10);
    }

    #[pg_test]
    fn test_xor() {
        set_shift(10);
        assert_eq!(pseudo_xor(0), 10);
        assert_eq!(pseudo_xor(pseudo_xor(1234)), 1234);
    }
}
