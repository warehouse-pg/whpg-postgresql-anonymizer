use crate::compat;
use crate::guc;
use pgrx::PgRelation;
use pgrx::datum::FromDatum;
use pgrx::prelude::*;
use std::collections::HashMap;
use std::collections::hash_map::DefaultHasher;
use std::hash::{Hash, Hasher};
use std::sync::OnceLock;

fn find_attnum(tupdesc: &pgrx::PgTupleDesc, name: &str) -> i32 {
    tupdesc
        .iter()
        .find(|att| att.name() == name)
        .unwrap_or_else(|| panic!("Anon: expected column `{name}` not found in tupdesc"))
        .num()
        .into()
}

//
// Extract custom data from the extension's tables
//
// Returns a hashmap containing a vector of fake values for each locale
//
fn load_custom_fake_data(table_name: &str) -> HashMap<&'static str, Vec<&'static str>> {
    let Ok(relation) = (unsafe { PgRelation::open_with_name(&format!("anon.{table_name}")) })
    else {
        panic!("Anon: cannot access table `anon.{table_name}`");
    };

    let mut map: HashMap<&'static str, Vec<&'static str>> = HashMap::new();

    unsafe {
        let snapshot = pg_sys::GetActiveSnapshot();
        let tupdesc = relation.tuple_desc();
        let scan = compat::table_beginscan(relation.as_ptr(), snapshot, 0, std::ptr::null_mut(), 0);

        // A new fake table format was introduced in v3.2
        let locale_attnum = find_attnum(&tupdesc, "locale");
        let val_attnum = find_attnum(&tupdesc, "val");

        loop {
            let tuple = pg_sys::heap_getnext(scan, pg_sys::ScanDirection::ForwardScanDirection);
            if tuple.is_null() {
                break;
            }

            // The locale and val columns are declared NOT NULL
            // So the is_null tests here are purely rethorical
            let mut is_null = false;

            let locale_datum =
                pg_sys::heap_getattr(tuple, locale_attnum, tupdesc.as_ptr(), &mut is_null);
            if is_null {
                panic!("Anon: The `locale` column should not be NULL");
            }
            let Some(locale) = String::from_datum(locale_datum, false) else {
                panic!("Anon: Conversion error on the `locale` column");
            };

            let val_datum = pg_sys::heap_getattr(tuple, val_attnum, tupdesc.as_ptr(), &mut is_null);
            if is_null {
                panic!("Anon: The `locale` column should not be NULL");
            }
            let Some(val) = String::from_datum(val_datum, false) else {
                panic!("Anon: Conversion error on the `val` column");
            };

            let locale_str: &'static str = Box::leak(locale.into_boxed_str());
            let val_str: &'static str = Box::leak(val.into_boxed_str());
            map.entry(locale_str).or_default().push(val_str);
        }

        pg_sys::table_endscan(scan);
        // PgRelation handles table_close via Drop
    }

    map
}

//
// define_fn_seeded!(FIRST_NAMES, "first_name", NAME_FIRST_NAME) will
//
//   * declare a SQL function named anon.seeded_first_name(seed, salt, locale)
//   * declare a Rust global variable named FIRST_NAMES
//   * load that variable using the `anon.first_name` table
//
//
macro_rules! define_fn_seeded {
    ($once_cell:ident, $table:expr, $fn_name:ident, $default_locale: tt) => {
        static $once_cell: OnceLock<HashMap<&'static str, Vec<&'static str>>> = OnceLock::new();

        #[pg_extern(schema = "anon", stable)]
        fn $fn_name(
            seed: Option<&str>,
            locale: default!(Option<&str>, $default_locale),
            salt: default!(Option<&str>, "NULL"),
        ) -> Option<&'static str> {
            let map = $once_cell.get_or_init(|| load_custom_fake_data($table));
            let requested_locale = locale?;
            let Some(list) = map.get(requested_locale) else {
                error!("Anon: locale '{requested_locale}' not found in the fake data table");
            };
            // if no salt is provided, use the GUC
            // if the GUC is not defined, use an empty string
            let salt: String = match salt {
                Some(s) if !s.is_empty() => s.to_owned(),
                _ => guc::ANON_SALT
                    .get() // Option<CString>
                    .map(|c| c.to_string_lossy().into_owned())
                    .unwrap_or_default(),
            };
            let mut hasher = DefaultHasher::new();
            seed?.hash(&mut hasher);
            salt.hash(&mut hasher);

            Some(list[hasher.finish() as usize % list.len()])
        }
    };
}

define_fn_seeded!(ADDRESS, "address", seeded_address, "'en_US'");
define_fn_seeded!(CITY, "city", seeded_city, "'en_US'");
define_fn_seeded!(COMPANY, "company", seeded_company, "'en_US'");
define_fn_seeded!(COUNTRY, "country", seeded_country, "'en_US'");
define_fn_seeded!(EMAILS, "email", seeded_email, "'en_US'");
define_fn_seeded!(FIRST_NAMES, "first_name", seeded_first_name, "'en_US'");
define_fn_seeded!(IBAN, "iban", seeded_iban, "'en_US'");
define_fn_seeded!(LAST_NAMES, "last_name", seeded_last_name, "'en_US'");
define_fn_seeded!(POSTCODE, "postcode", seeded_postcode, "'en_US'");
define_fn_seeded!(SIRET, "siret", seeded_siret, "'fr_FR'");
define_fn_seeded!(STREET_NAME, "street_name", seeded_street_name, "'en_US'");

//
// For each seeded function above we :
//      1. Ensure the function is RESTRICTED
//      2. Create an "ANYELEMENT" variant
//
// There's probably a way to write some tricky macro to avoid redundancy
// but as of now we chose this ugly but simple approach
//

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_address IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_address(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_address(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_address_wrappers",
requires=[seeded_address]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_city IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_city(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_city(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_city_wrappers",
requires=[seeded_city]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_company IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_company(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_company(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_company_wrappers",
requires=[seeded_company]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_country IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_country(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_country(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_country_wrappers",
requires=[seeded_country]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_email IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_email(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_email(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_email_wrappers",
requires=[seeded_email]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_first_name IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_first_name(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_first_name(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_first_name_wrappers",
requires=[seeded_first_name]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_iban IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_iban(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_iban(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_iban_wrappers",
requires=[seeded_iban]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_last_name IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_last_name(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_last_name(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_last_name_wrappers",
requires=[seeded_last_name]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_postcode IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_postcode(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_postcode(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_postcode_wrappers",
requires=[seeded_postcode]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_siret IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_siret(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_siret(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="seeded_siret_wrappers",
requires=[seeded_siret]);

extension_sql!("
SECURITY LABEL FOR anon ON FUNCTION anon.seeded_street_name IS 'RESTRICTED';
CREATE OR REPLACE FUNCTION anon.seeded_street_name(s ANYELEMENT,l TEXT DEFAULT 'en_US', n TEXT DEFAULT NULL)
RETURNS TEXT AS $$ SELECT anon.seeded_street_name(s::TEXT,l,n); $$ LANGUAGE SQL IMMUTABLE;
",
name="street_name_wrappers",
requires=[seeded_street_name]);
