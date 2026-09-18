///
/// # Pseudonymization of primary keys
///
/// Both hide an id behind the secret `anon.shift` distance. The GUC is
/// SUPERUSER_ONLY, which is why the SQL ancestors needed SECURITY DEFINER to
/// read it through current_setting().
///
use crate::guc;

#[allow(unused_imports)]
use pgrx::prelude::*;

pub fn shift(i: i64) -> i64 {
    // NUMERIC in the SQL version, i128 here, to dodge the BIGINT overflow of
    // `i + shift`. Both truncate toward zero, so a negative id keeps its sign.
    ((i as i128 + guc::ANON_SHIFT.get() as i128) % (i64::MAX as i128)) as i64
}

pub fn xor(i: i64) -> i64 {
    i ^ guc::ANON_SHIFT.get() as i64
}

//----------------------------------------------------------------------------
// Tests
//----------------------------------------------------------------------------

#[cfg(any(test, feature = "pg_test"))]
#[pg_schema]
mod tests {
    use crate::pseudo::*;

    fn set_shift(v: i32) {
        Spi::run(&format!("SET anon.shift TO {v}")).unwrap();
    }

    #[pg_test]
    fn test_shift() {
        set_shift(10);
        assert_eq!(shift(0), 10);
        assert_eq!(shift(-10), 0);
        // the sum leaves the BIGINT range and the modulo brings it back,
        // which is also why the function is not injective on the bounds
        assert_eq!(shift(i64::MAX), 10);
        assert_eq!(shift(i64::MIN), i64::MIN + 10);
    }

    #[pg_test]
    fn test_xor() {
        set_shift(10);
        assert_eq!(xor(0), 10);
        assert_eq!(xor(xor(1234)), 1234);
    }
}
