use fake::Fake;
use fake::faker::chrono::raw::*;
use fake::faker::number::raw::*;
use fake::locales::EN;

use pgrx::Range;
#[allow(unused_imports)]
use pgrx::prelude::*;
use rand::Rng;
use std::str::FromStr;

// Random functions must be marked PARALLEL RESTRICTED because they access
// a backend-local state that the system cannot synchronize across workers.
// https://www.postgresql.org/docs/current/parallel-safety.html#PARALLEL-LABELING

//----------------------------------------------------------------------------
// Range Conversions
//----------------------------------------------------------------------------

/// Convert a pgrx::Range<AnyNumeric> into a Rust Range::<f32>
/// /!\ unbounded range are not allowed
fn range_f32(r: Range<pgrx::AnyNumeric>) -> Option<core::ops::Range<f32>> {
    let s = &r.lower()?;
    let e = &r.upper()?;
    if r.is_infinite() {
        return None;
    }
    let s_f32 = f32::try_from((*s.get()?).clone()).expect("Conversion error");
    let e_f32 = f32::try_from((*e.get()?).clone()).expect("Conversion error");
    Some(core::ops::Range::<f32> {
        start: s_f32,
        end: e_f32,
    })
}

/// Convert a pgrx::Range<AnyNumeric> into a Rust Range::<f64>
/// /!\ unbounded range are not allowed
fn range_f64(r: Range<pgrx::AnyNumeric>) -> Option<core::ops::Range<f64>> {
    let s = &r.lower()?;
    let e = &r.upper()?;
    if r.is_infinite() {
        return None;
    }
    let s_f64 = f64::try_from((*s.get()?).clone()).expect("Conversion error");
    let e_f64 = f64::try_from((*e.get()?).clone()).expect("Conversion error");
    Some(core::ops::Range::<f64> {
        start: s_f64,
        end: e_f64,
    })
}

/// Convert a pgrx::Range<i32> into a Rust Range::<usize>
/// /!\ unbounded range are not allowed
fn range_usize(r: Range<i32>) -> Option<core::ops::Range<usize>> {
    if r.is_infinite() {
        return None;
    }
    Some(core::ops::Range::<usize> {
        start: *r.lower()?.get()? as usize,
        end: *r.upper()?.get()? as usize,
    })
}

/// Convert a pgrx::Range<i32> into a Rust Range::<usize>
/// /!\ unbounded range are not allowed
fn range_isize(r: Range<i32>) -> Option<core::ops::Range<isize>> {
    if r.is_infinite() {
        return None;
    }
    Some(core::ops::Range::<isize> {
        start: *r.lower()?.get()? as isize,
        end: *r.upper()?.get()? as isize,
    })
}

/// Convert a pgrx::Range<i64> into a Rust Range::<isize>
/// /!\ unbounded range are not allowed
fn range_isize_from_i64(r: Range<i64>) -> Option<core::ops::Range<isize>> {
    if r.is_infinite() {
        return None;
    }
    Some(core::ops::Range::<isize> {
        start: *r.lower()?.get()? as isize,
        end: *r.upper()?.get()? as isize,
    })
}

//----------------------------------------------------------------------------
// Time
//----------------------------------------------------------------------------

// Currently there's no way to simply convert a chrono date into a
// pgrx::datum::Date. So we use the String representation of the date as an
// intermediary format.
// but this may change in the near future
// https://github.com/pgcentralfoundation/pgrx/pull/1603
//

// We can't use `fake::faker::chrono::raw::Date(EN).fake()`
// because fake-rs generates dates with year 0 (e.g. 0000-10-14)
// and Postgres does not accept that
// https://github.com/cksac/fake-rs/issues/177
#[pg_extern(schema = "anon", parallel_restricted)]
fn random_date() -> pgrx::datum::TimestampWithTimeZone {
    let day_one = "1900-01-01T00:00:00+00:00";
    let d = chrono::DateTime::parse_from_rfc3339(day_one).unwrap();
    let val: String = DateTimeAfter(EN, d.into()).fake();
    pgrx::datum::TimestampWithTimeZone::from_str(&val).unwrap()
}

/*
pub fn date_after(t: pgrx::datum::TimestampWithTimeZone)
    -> pgrx::datum::TimestampWithTimeZone
{
    let s: String = t.to_string();
    let d = chrono::DateTime::parse_from_rfc3339(&s)
            .expect("DateTime conversion failed");
    let val: String = DateTimeAfter(EN,d.into()).fake();
    pgrx::datum::TimestampWithTimeZone::from_str(&val).unwrap()
}

pub fn date_before(t: pgrx::datum::TimestampWithTimeZone)
    -> pgrx::datum::TimestampWithTimeZone
{
    let s: String = t.to_string();
    let d = chrono::DateTime::parse_from_rfc3339(&s)
            .expect("DateTime conversion failed");
    let val: String = DateTimeBefore(EN,d.into()).fake();
    pgrx::datum::TimestampWithTimeZone::from_str(&val).unwrap()
}
*/

#[pg_extern(schema = "anon", parallel_restricted)]
fn random_time() -> pgrx::datum::Time {
    let val: String = fake::faker::chrono::raw::Time(EN).fake();
    pgrx::datum::Time::from_str(&val).unwrap()
}

//----------------------------------------------------------------------------
// Numbers
//----------------------------------------------------------------------------

// BIGINT

#[pg_extern(schema = "anon", parallel_restricted)]
fn random_in_int8range(r: Range<i64>) -> Option<i64> {
    Some(i64::try_from(range_isize_from_i64(r)?.fake::<isize>()).expect("Out of Bound"))
}

// +1 because the stop parameter is inclusive
// but the range upper bound is exclusive
#[pg_extern(schema = "anon", parallel_restricted)]
fn random_bigint_between(start: i64, stop: i64) -> Option<i64> {
    random_in_int8range(Range::<i64>::new(start, stop + 1))
}

// INT
#[pg_extern(schema = "anon", parallel_restricted)]
fn random_in_int4range(r: Range<i32>) -> Option<i32> {
    Some(i32::try_from(range_isize(r)?.fake::<isize>()).expect("Out of Bound"))
}

// +1 because the stop parameter is inclusive
// but the range upper bound is exclusive
#[pg_extern(schema = "anon", parallel_restricted)]
fn random_int_between(start: i32, stop: i32) -> Option<i32> {
    random_in_int4range(Range::<i32>::new(start, stop + 1))
}

// numbers
// String representations of a number

#[pg_extern(schema = "anon", parallel_restricted)]
fn random_number_with_format(format: String) -> String {
    NumberWithFormat(EN, &format).fake()
}

// PHONE
#[pg_extern(schema = "anon", parallel_restricted)]
fn random_phone() -> String {
    random_number_with_format("0#########".to_string())
}

#[pg_extern(schema = "anon", parallel_restricted)]
fn random_phone_with_format(format: String) -> String {
    random_number_with_format(format)
}

// Return `prefix` followed by 9 random digits
#[pg_extern(
    schema = "anon",
    name = "random_phone",
    parallel_restricted,
    cost = 100
)]
fn random_phone_with_prefix(prefix: String) -> String {
    random_number_with_format(format!("{prefix}#########"))
}

#[pg_extern(schema = "anon", parallel_restricted)]
fn random_zip() -> String {
    random_number_with_format("#####".to_string())
}

//
// FLOATS
//

#[pg_extern(schema = "anon", parallel_restricted)]
pub fn random_double_precision(r: Range<pgrx::AnyNumeric>) -> Option<f64> {
    Some(range_f64(r)?.fake::<f64>())
}

#[pg_extern(schema = "anon", name = "random_double_precision", parallel_restricted)]
fn random_double_precision_between(start: f64, stop: f64) -> Option<f64> {
    let range = Range::<AnyNumeric>::new(
        AnyNumeric::try_from(start).unwrap(),
        AnyNumeric::try_from(stop).unwrap(),
    );
    random_double_precision(range)
}

#[pg_extern(schema = "anon", parallel_restricted)]
fn random_in_numrange(r: Range<pgrx::AnyNumeric>) -> Option<pgrx::AnyNumeric> {
    Some(pgrx::AnyNumeric::try_from(range_f64(r)?.fake::<f64>()).expect("Out of Bound"))
}

#[pg_extern(schema = "anon", parallel_restricted)]
fn random_real(r: Range<pgrx::AnyNumeric>) -> Option<f32> {
    Some(range_f32(r)?.fake::<f32>())
}

#[pg_extern(schema = "anon", name = "random_real", parallel_restricted)]
fn random_real_between(start: f32, stop: f32) -> Option<f32> {
    let range = Range::<AnyNumeric>::new(
        AnyNumeric::try_from(start).unwrap(),
        AnyNumeric::try_from(stop).unwrap(),
    );
    random_real(range)
}

//----------------------------------------------------------------------------
// Strings
//----------------------------------------------------------------------------

#[pg_extern(schema = "anon", parallel_restricted)]
fn random_string(r: Range<i32>) -> Option<String> {
    Some(range_usize(r)?.fake::<String>())
}

/// Return a string of exactly `l` characters
///
/// Until version 3.2.2 this was a SQL wrapper calling string() with
/// `int4range(l,l+1)`. The bounds are built the same way, including the int4
/// overflow that l = INT_MAX used to raise.
#[pg_extern(
    schema = "anon",
    name = "random_string",
    parallel_restricted,
    cost = 100
)]
fn random_string_of_length(l: i32) -> Option<String> {
    if l == i32::MAX {
        pgrx::ereport!(
            ERROR,
            pgrx::PgSqlErrorCode::ERRCODE_NUMERIC_VALUE_OUT_OF_RANGE,
            "integer out of range"
        );
    }
    let r = core::ops::Range::<usize> {
        start: l as usize,
        end: (l + 1) as usize,
    };
    Some(r.fake::<String>())
}

//----------------------------------------------------------------------------
// GPS Coordinates using the Point type
//----------------------------------------------------------------------------

#[pg_extern(schema = "anon", parallel_restricted)]
pub fn random_gps_coordinates() -> pgrx::pg_sys::Point {
    // This rounding method has problems with big and tiny numbers. For GPS
    // coordinates, it shouldn't matter since it's clamped between (-180° and
    // 180°) and GPS don't have infinite precision. It also has lots of rounding
    // errors but we don't care since we're creating random points.
    let x = (rand::thread_rng().gen_range(-90.0..90.0) * 1e6_f64).round() / 1e6;
    let y = (rand::thread_rng().gen_range(-180.00..180.0) * 1e6_f64).round() / 1e6;
    pgrx::pg_sys::Point { x, y }
}

//----------------------------------------------------------------------------
// Points
//----------------------------------------------------------------------------

#[pg_extern(schema = "anon", parallel_restricted)]
pub fn random_point_in_box(rect: pgrx::pg_sys::BOX) -> pgrx::pg_sys::Point {
    // Any two opposite corners can be supplied on input of a box, but the values
    // will be reordered by PostgreSQL as needed to store the upper right and lower
    // left corners, in that order.
    let x = rand::thread_rng().gen_range(rect.low.x..rect.high.x);
    let y = rand::thread_rng().gen_range(rect.low.y..rect.high.y);
    pgrx::pg_sys::Point { x, y }
}

//----------------------------------------------------------------------------
// Tests
//----------------------------------------------------------------------------

#[allow(unused_imports)]
use pgrx::prelude::*;

#[cfg(any(test, feature = "pg_test"))]
#[pg_schema]
mod tests {
    use super::*;

    #[pg_test]
    fn test_random_time() {
        assert!(random_time().into_datum().is_some());
    }

    #[pg_test]
    fn test_random_date() {
        assert!(random_date().into_datum().is_some());
    }

    #[pg_test]
    fn test_random_in_int8range() {
        let range = Range::<i64>::new(1, 10);
        assert!(random_in_int8range(range).is_some());
    }

    #[pg_test]
    fn test_random_bigint_between() {
        assert!(random_bigint_between(1, 10).is_some());
    }

    #[pg_test]
    fn test_random_in_int4range() {
        let range = Range::<i32>::new(1, 10);
        assert!(random_in_int4range(range).is_some());
    }

    #[pg_test]
    fn test_random_int_between() {
        assert!(random_int_between(1, 10).is_some());
    }

    #[pg_test]
    fn test_random_number_with_format() {
        let format = "###-###".to_string();
        assert!(random_number_with_format(format).into_datum().is_some());
    }

    #[pg_test]
    fn test_random_double_precision() {
        assert!(random_double_precision_between(111.1, 999.9).unwrap() > 0.0);
        assert!(random_double_precision_between(111.1, 999.9).unwrap() < 1000.0);
    }

    #[pg_test]
    fn test_random_in_numrange() {
        let range = Range::<AnyNumeric>::new(AnyNumeric::from(1), AnyNumeric::from(10));
        assert!(random_in_numrange(range).is_some());
    }

    #[pg_test]
    fn test_random_real() {
        assert!(random_real_between(1.1, 10.333).unwrap() > 0.0);
        assert!(random_real_between(1.1, 10.333).unwrap() < 11.0);
    }

    #[pg_test]
    fn test_random_phone() {
        assert!(random_phone().into_datum().is_some());
    }

    #[pg_test]
    fn test_random_phone_with_format() {
        let format = "###-###-####".to_string();
        assert!(random_phone_with_format(format).into_datum().is_some());
    }

    #[pg_test]
    fn test_random_phone_with_prefix() {
        let phone = random_phone_with_prefix("0033".to_string());
        assert_eq!(phone.len(), 13);
        assert!(phone.starts_with("0033"));
        assert!(phone.chars().all(|c| c.is_ascii_digit()));
    }

    #[pg_test]
    fn test_random_zip() {
        assert!(random_zip().into_datum().is_some());
    }

    #[pg_test]
    fn test_random_string() {
        let range = Range::<i32>::new(5, 10);
        assert!(random_string(range).is_some());
        assert!(random_string(pgrx::Range::<i32>::new(1, 10)).is_some());
        assert!(random_string(pgrx::Range::<i32>::new(None, 10)).is_none());
        assert!(random_string(pgrx::Range::<i32>::new(1, None)).is_none());
        assert!(random_string(pgrx::Range::<i32>::new(None, None)).is_none());
    }

    #[pg_test]
    fn test_random_string_of_length() {
        assert_eq!(random_string_of_length(0), Some("".to_string()));
        assert_eq!(random_string_of_length(10).unwrap().len(), 10);
    }

    #[pg_test]
    fn test_int() {
        assert_eq!(random_in_int4range(pgrx::Range::<i32>::new(1, 2)), Some(1));
        assert!(random_in_int4range(pgrx::Range::<i32>::new(1, 10)).is_some());
        assert!(random_in_int4range(pgrx::Range::<i32>::new(-10, -1)).is_some());
        assert!(random_in_int4range(pgrx::Range::<i32>::new(None, 10)).is_none());
        assert!(random_in_int4range(pgrx::Range::<i32>::new(1, None)).is_none());
        assert!(random_in_int4range(pgrx::Range::<i32>::new(None, None)).is_none());
    }

    #[pg_test]
    fn test_bigint() {
        assert!(random_in_int8range(pgrx::Range::<i64>::new(1, 10)).is_some());
        assert!(random_in_int8range(pgrx::Range::<i64>::new(-10, -1)).is_some());
        assert!(random_in_int8range(pgrx::Range::<i64>::new(None, 10)).is_none());
        assert!(random_in_int8range(pgrx::Range::<i64>::new(1, None)).is_none());
        assert!(random_in_int8range(pgrx::Range::<i64>::new(None, None)).is_none());
    }

    #[pg_test]
    fn test_range_f32() {
        let one = pgrx::AnyNumeric::from(1);
        let two = pgrx::AnyNumeric::from(2);
        let six = pgrx::AnyNumeric::from(6);
        let ten = pgrx::AnyNumeric::from(10);
        let minus_one = pgrx::AnyNumeric::from(-1);
        let minus_ten = pgrx::AnyNumeric::from(-10);
        assert!(range_f32(pgrx::Range::<pgrx::AnyNumeric>::new(one, ten)).is_some());
        assert!(range_f32(pgrx::Range::<pgrx::AnyNumeric>::new(minus_one, minus_ten)).is_some());
        assert!(range_f32(pgrx::Range::<pgrx::AnyNumeric>::new(None, six)).is_none());
        assert!(range_f32(pgrx::Range::<pgrx::AnyNumeric>::new(two, None)).is_none());
        assert!(
            random_double_precision(pgrx::Range::<pgrx::AnyNumeric>::new(None, None)).is_none()
        );
    }

    #[pg_test]
    fn test_range_f64() {
        let one = pgrx::AnyNumeric::from(1);
        let two = pgrx::AnyNumeric::from(2);
        let six = pgrx::AnyNumeric::from(6);
        let ten = pgrx::AnyNumeric::from(10);
        let minus_one = pgrx::AnyNumeric::from(-1);
        let minus_ten = pgrx::AnyNumeric::from(-10);
        assert!(range_f64(pgrx::Range::<pgrx::AnyNumeric>::new(one, ten)).is_some());
        assert!(range_f64(pgrx::Range::<pgrx::AnyNumeric>::new(minus_one, minus_ten)).is_some());
        assert!(range_f64(pgrx::Range::<pgrx::AnyNumeric>::new(None, six)).is_none());
        assert!(range_f64(pgrx::Range::<pgrx::AnyNumeric>::new(two, None)).is_none());
        assert!(range_f64(pgrx::Range::<pgrx::AnyNumeric>::new(None, None)).is_none());
    }

    #[pg_test]
    fn test_double_precision() {
        let one = pgrx::AnyNumeric::from(1);
        let two = pgrx::AnyNumeric::from(2);
        let six = pgrx::AnyNumeric::from(6);
        let ten = pgrx::AnyNumeric::from(10);
        let minus_one = pgrx::AnyNumeric::from(-1);
        let minus_ten = pgrx::AnyNumeric::from(-10);
        assert!(random_double_precision(pgrx::Range::<pgrx::AnyNumeric>::new(one, ten)).is_some());
        assert!(
            random_double_precision(pgrx::Range::<pgrx::AnyNumeric>::new(minus_ten, minus_one))
                .is_some()
        );
        assert!(random_double_precision(pgrx::Range::<pgrx::AnyNumeric>::new(None, six)).is_none());
        assert!(random_double_precision(pgrx::Range::<pgrx::AnyNumeric>::new(two, None)).is_none());
        assert!(
            random_double_precision(pgrx::Range::<pgrx::AnyNumeric>::new(None, None)).is_none()
        );
    }

    #[pg_test]
    fn test_numeric() {
        let one = pgrx::AnyNumeric::from(1);
        let two = pgrx::AnyNumeric::from(2);
        let six = pgrx::AnyNumeric::from(6);
        let ten = pgrx::AnyNumeric::from(10);
        let minus_one = pgrx::AnyNumeric::from(-1);
        let minus_ten = pgrx::AnyNumeric::from(-10);
        assert!(random_in_numrange(pgrx::Range::<pgrx::AnyNumeric>::new(one, ten)).is_some());
        assert!(
            random_in_numrange(pgrx::Range::<pgrx::AnyNumeric>::new(minus_ten, minus_one))
                .is_some()
        );
        assert!(random_in_numrange(pgrx::Range::<pgrx::AnyNumeric>::new(None, six)).is_none());
        assert!(random_in_numrange(pgrx::Range::<pgrx::AnyNumeric>::new(two, None)).is_none());
        assert!(random_in_numrange(pgrx::Range::<pgrx::AnyNumeric>::new(None, None)).is_none());
    }

    #[pg_test]
    fn test_real() {
        let one = pgrx::AnyNumeric::from(1);
        let two = pgrx::AnyNumeric::from(2);
        let six = pgrx::AnyNumeric::from(6);
        let ten = pgrx::AnyNumeric::from(10);
        let minus_one = pgrx::AnyNumeric::from(-1);
        let minus_ten = pgrx::AnyNumeric::from(-10);
        assert!(random_real(pgrx::Range::<pgrx::AnyNumeric>::new(one, ten)).is_some());
        assert!(random_real(pgrx::Range::<pgrx::AnyNumeric>::new(minus_ten, minus_one)).is_some());
        assert!(random_real(pgrx::Range::<pgrx::AnyNumeric>::new(None, six)).is_none());
        assert!(random_real(pgrx::Range::<pgrx::AnyNumeric>::new(two, None)).is_none());
        assert!(random_real(pgrx::Range::<pgrx::AnyNumeric>::new(None, None)).is_none());
    }

    #[pg_test]
    fn test_date() {
        assert!(!random_date().to_string().is_empty());
    }

    /*
        #[pg_test]
        #[ignore]
        fn test_date_after() {
            let t = pgrx::datum::TimestampWithTimeZone::from_str("1977-03-20 04:42:00 PDT").unwrap();
            assert!(!date_after(t).to_string().is_empty());
        }

        #[pg_test]
        #[ignore]
        fn test_date_before() {
            let t = pgrx::datum::TimestampWithTimeZone::from_str("1977-03-20 04:42:00 PDT").unwrap();
            assert!(!date_before(t).to_string().is_empty());
        }
    */

    #[pg_test]
    fn test_time() {
        assert!(!random_time().to_string().is_empty());
    }

    #[pg_test]
    fn test_number_with_format() {
        assert_eq!(random_number_with_format("###-###".to_string()).len(), 7);
    }
}
