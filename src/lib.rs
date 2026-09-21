use pgrx::pgrx_macros::extension_sql_file;
use pgrx::prelude::*;
#[allow(unused_imports)]
use std::ffi::CString;

mod compat;
mod dummy;
mod error;
mod fixture;
mod guc;
mod hooks;
mod impexp;
mod input;
mod label_providers;
mod ldp;
mod log;
mod macros;
mod masking;
mod noise;
mod pseudo;
mod random;
pub mod re;
mod replica_masking;
mod rule;
mod seeded;
mod static_masking;
mod utils;
mod walker;

// Load the SQL functions AFTER the rust functions
// GCOVR_EXCL_START
extension_sql_file!("../sql/anon.sql", name = "anon", finalize);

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

extension_sql_file!(
    "../sql/data/street_name.sql",
    requires = ["anon", anon::dummy_street_name]
);

// GCOVR_EXCL_STOP

pgrx::pg_module_magic!();

//----------------------------------------------------------------------------
// External Functions
//----------------------------------------------------------------------------

// All external functions are defined in the anon schema

#[pg_schema]
mod anon {
    use pgrx::prelude::*;

    //------------------------------------------------------------------------
    // Dummy Functions
    //------------------------------------------------------------------------
    use crate::dummy;
    use crate::impexp;
    use crate::noise;
    use crate::static_masking::ParallelMaskingWorkerData;
    use fake::Fake;
    use fake::locales::*;

    // Address
    use fake::faker::address::raw::*;
    dummy::declare_l10n_fn_String!(dummy_city_prefix, CityPrefix);
    dummy::declare_l10n_fn_String!(dummy_city_suffix, CitySuffix);
    dummy::declare_l10n_fn_String!(dummy_city_name, CityName);
    dummy::declare_l10n_fn_String!(dummy_country_name, CountryName);
    dummy::declare_l10n_fn_String!(dummy_country_code, CountryCode);
    dummy::declare_l10n_fn_String!(dummy_street_suffix, StreetSuffix);
    dummy::declare_l10n_fn_String!(dummy_street_name, StreetName);
    dummy::declare_l10n_fn_String!(dummy_timezone, TimeZone);
    dummy::declare_l10n_fn_String!(dummy_state_name, StateName);
    dummy::declare_l10n_fn_String!(dummy_state_abbr, StateAbbr);
    dummy::declare_l10n_fn_String!(dummy_secondary_address_type, SecondaryAddressType);
    dummy::declare_l10n_fn_String!(dummy_secondary_address, SecondaryAddress);
    dummy::declare_l10n_fn_String!(dummy_zip_code, ZipCode);
    dummy::declare_l10n_fn_String!(dummy_post_code, PostCode);
    dummy::declare_l10n_fn_String!(dummy_building_number, BuildingNumber);
    dummy::declare_l10n_fn_String!(dummy_latitude, Latitude);
    dummy::declare_l10n_fn_String!(dummy_longitude, Longitude);
    //dummy::declare_l10n_fn_String!(dummy_Geohash(precision: u8);

    // Administrative
    use fake::faker::administrative::raw::*;
    dummy::declare_french_fn_String!(dummy_health_insurance_code, HealthInsuranceCode);

    // Automotive
    use fake::faker::automotive::raw::*;
    dummy::declare_french_fn_String!(dummy_licence_plate, LicencePlate);

    // Barcode
    use fake::faker::barcode::raw::*;
    dummy::declare_l10n_fn_String!(dummy_isbn, Isbn);
    dummy::declare_l10n_fn_String!(dummy_isbn13, Isbn13);

    // Color
    use fake::faker::color::raw::*;
    dummy::declare_l10n_fn_String!(dummy_hex_color, HexColor);
    dummy::declare_l10n_fn_String!(dummy_rgb_color, RgbColor);
    dummy::declare_l10n_fn_String!(dummy_rgba_color, RgbaColor);
    dummy::declare_l10n_fn_String!(dummy_hsl_color, HslColor);
    dummy::declare_l10n_fn_String!(dummy_hsla_color, HslaColor);
    dummy::declare_l10n_fn_String!(dummy_color, Color);

    // Company
    use fake::faker::company::raw::*;
    dummy::declare_l10n_fn_String!(dummy_company_suffix, CompanySuffix);
    dummy::declare_l10n_fn_String!(dummy_company_name, CompanyName);
    dummy::declare_l10n_fn_String!(dummy_buzzword, Buzzword);
    dummy::declare_l10n_fn_String!(dummy_buzzword_middle, BuzzwordMiddle);
    dummy::declare_l10n_fn_String!(dummy_buzzword_tail, BuzzwordTail);
    dummy::declare_l10n_fn_String!(dummy_catchphrase, CatchPhrase);
    dummy::declare_l10n_fn_String!(dummy_bs_verb, BsVerb);
    dummy::declare_l10n_fn_String!(dummy_bs_adj, BsAdj);
    dummy::declare_l10n_fn_String!(dummy_bs_noun, BsNoun);
    dummy::declare_l10n_fn_String!(dummy_bs, Bs);
    dummy::declare_l10n_fn_String!(dummy_profession, Profession);
    dummy::declare_l10n_fn_String!(dummy_industry, Industry);

    // Creditcard
    use fake::faker::creditcard::raw::*;
    dummy::declare_l10n_fn_String!(dummy_credit_card_number, CreditCardNumber);

    // Currency
    use fake::faker::currency::raw::*;
    dummy::declare_l10n_fn_String!(dummy_currency_code, CurrencyCode);
    dummy::declare_l10n_fn_String!(dummy_currency_name, CurrencyName);
    dummy::declare_l10n_fn_String!(dummy_currency_symbol, CurrencySymbol);

    // Filesystem
    use fake::faker::filesystem::raw::*;
    dummy::declare_l10n_fn_String!(dummy_file_path, FilePath);
    dummy::declare_l10n_fn_String!(dummy_file_name, FileName);
    dummy::declare_l10n_fn_String!(dummy_file_extension, FileExtension);
    dummy::declare_l10n_fn_String!(dummy_dir_path, DirPath);

    // Finance
    use fake::faker::finance::raw::*;
    dummy::declare_l10n_fn_String!(dummy_bic, Bic);
    dummy::declare_l10n_fn_String!(dummy_isin, Isin);

    // HTTP
    use fake::faker::http::raw::*;
    dummy::declare_l10n_fn_String!(dummy_rfc_status_code, RfcStatusCode);
    dummy::declare_l10n_fn_String!(dummy_valid_statux_code, ValidStatusCode);

    // Internet
    use fake::faker::internet::raw::*;
    dummy::declare_l10n_fn_String!(dummy_free_email_provider, FreeEmailProvider);
    dummy::declare_l10n_fn_String!(dummy_domain_suffix, DomainSuffix);
    dummy::declare_l10n_fn_String!(dummy_free_email, FreeEmail);
    dummy::declare_l10n_fn_String!(dummy_safe_email, SafeEmail);
    dummy::declare_l10n_fn_String!(dummy_username, Username);
    //dummy::declare_l10n_fn_with_range_to_string!(dummy_password,Password);
    //dummy::declare_l10n_fn_String!(dummy_Password(len_range: Range<usize>);
    dummy::declare_l10n_fn_String!(dummy_ipv4, IPv4);
    dummy::declare_l10n_fn_String!(dummy_ipv6, IPv6);
    dummy::declare_l10n_fn_String!(dummy_ip, IP);
    dummy::declare_l10n_fn_String!(dummy_mac_address, MACAddress);
    dummy::declare_l10n_fn_String!(dummy_user_agent, UserAgent);

    // Lorem
    use fake::faker::lorem::raw::*;
    dummy::declare_l10n_fn_String!(dummy_word, Word);
    dummy::declare_l10n_fn_with_range_to_string!(dummy_words, Words);
    //dummy::declare_l10n_fn_with_range_to_string!(dummy_sentence,Sentence);
    //dummy::declare_l10n_fn_with_range_to_string!(dummy_sentences,Sentences);

    // Person
    use fake::faker::name::raw::*;
    dummy::declare_l10n_fn_String!(dummy_first_name, FirstName);
    dummy::declare_l10n_fn_String!(dummy_last_name, LastName);
    dummy::declare_l10n_fn_String!(dummy_title, Title);
    dummy::declare_l10n_fn_String!(dummy_suffix, Suffix);
    dummy::declare_l10n_fn_String!(dummy_name, Name);
    dummy::declare_l10n_fn_String!(dummy_name_with_title, NameWithTitle);

    // Phone Number
    use fake::faker::phone_number::raw::*;
    dummy::declare_l10n_fn_String!(dummy_phone_number, PhoneNumber);
    dummy::declare_l10n_fn_String!(dummy_cell_number, CellNumber);

    // UUID
    use fake::uuid::*;
    dummy::declare_fn_String!(dummy_uuidv1, UUIDv1);
    dummy::declare_fn_String!(dummy_uuidv3, UUIDv3);
    dummy::declare_fn_String!(dummy_uuidv4, UUIDv4);
    dummy::declare_fn_String!(dummy_uuidv5, UUIDv5);

    //------------------------------------------------------------------------
    // Random Functions
    //------------------------------------------------------------------------
    use crate::random;

    // Time

    // Random functions must be marked PARALLEL RESTRICTED because they access
    // a backend-local state that the system cannot synchronize across workers.
    // https://www.postgresql.org/docs/current/parallel-safety.html#PARALLEL-LABELING

    #[pg_extern(parallel_restricted)]
    pub fn random_time() -> pgrx::datum::Time {
        random::time()
    }

    #[pg_extern(parallel_restricted)]
    pub fn random_date() -> pgrx::datum::TimestampWithTimeZone {
        random::date()
    }

    // Random Numbers

    // BIGINT

    #[pg_extern(parallel_restricted)]
    pub fn random_in_int8range(r: Range<i64>) -> Option<i64> {
        random::bigint(r)
    }

    // +1 because the stop parameter is inclusive
    // but the range upper bound is exclusive
    #[pg_extern(parallel_restricted)]
    pub fn random_bigint_between(start: i64, stop: i64) -> Option<i64> {
        random::bigint(Range::<i64>::new(start, stop + 1))
    }

    // INT
    #[pg_extern(parallel_restricted)]
    pub fn random_in_int4range(r: Range<i32>) -> Option<i32> {
        random::int(r)
    }

    // +1 because the stop parameter is inclusive
    // but the range upper bound is exclusive
    #[pg_extern(parallel_restricted)]
    pub fn random_int_between(start: i32, stop: i32) -> Option<i32> {
        random::int(Range::<i32>::new(start, stop + 1))
    }

    #[pg_extern(parallel_restricted)]
    pub fn random_number_with_format(format: String) -> String {
        random::number_with_format(format)
    }

    // FLOATS

    #[pg_extern(parallel_restricted)]
    pub fn random_double_precision(start: f64, stop: f64) -> Option<f64> {
        let range = Range::<AnyNumeric>::new(
            AnyNumeric::try_from(start).unwrap(),
            AnyNumeric::try_from(stop).unwrap(),
        );
        random::double_precision(range)
    }

    #[pg_extern(parallel_restricted)]
    pub fn random_in_numrange(r: Range<AnyNumeric>) -> Option<AnyNumeric> {
        random::numeric(r)
    }

    #[pg_extern(parallel_restricted)]
    pub fn random_real(start: f32, stop: f32) -> Option<f32> {
        let range = Range::<AnyNumeric>::new(
            AnyNumeric::try_from(start).unwrap(),
            AnyNumeric::try_from(stop).unwrap(),
        );
        random::real(range)
    }

    // PHONE
    #[pg_extern(parallel_restricted)]
    pub fn random_phone() -> String {
        random::number_with_format("0#########".to_string())
    }

    #[pg_extern(parallel_restricted)]
    pub fn random_phone_with_format(format: String) -> String {
        random::number_with_format(format)
    }

    // Return `prefix` followed by 9 random digits
    #[pg_extern(name = "random_phone", parallel_restricted, cost = 100)]
    pub fn random_phone_with_prefix(prefix: String) -> String {
        random::number_with_format(format!("{prefix}#########"))
    }

    #[pg_extern(parallel_restricted)]
    pub fn random_zip() -> String {
        random::number_with_format("#####".to_string())
    }

    // Strings

    #[pg_extern(parallel_restricted)]
    pub fn random_string(r: Range<i32>) -> Option<String> {
        random::string(r)
    }

    // Return a string of exactly `l` characters, or an empty string when l = 0
    #[pg_extern(name = "random_string", parallel_restricted, cost = 100)]
    pub fn random_string_of_length(l: i32) -> Option<String> {
        random::string_of_length(l)
    }

    // GPS coordinates

    #[pg_extern()]
    pub fn noisy_gps_coordinates(
        origin: pgrx::pg_sys::Point,
        radius: default!(f64, "10.0"),
        is_metric: default!(bool, "true"),
    ) -> pgrx::pg_sys::Point {
        noise::noisy_gps_coordinates(origin, radius, is_metric)
    }

    #[pg_extern()]
    pub fn random_gps_coordinates() -> pgrx::pg_sys::Point {
        random::random_gps_coordinates()
    }

    // Points

    #[pg_extern]
    pub fn random_point_in_box(rect: pgrx::pg_sys::BOX) -> pgrx::pg_sys::Point {
        random::random_point_in_box(rect)
    }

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
    // Masking engine
    //------------------------------------------------------------------------
    use crate::masking;

    #[pg_extern]
    pub fn masking_value_for_column(r: pg_sys::Oid, c: i32, p: String) -> Option<String> {
        let (val, _) = masking::masking_value_for_column(r, c, p)?;
        Some(val)
    }

    //
    // The masking engine functions are used by the V1 dynamic masking engine
    // They are exposed for backward compat' and may be made private in
    // further versions
    // Anyway they should not be used as masking filters !
    //
    extension_sql!(
        r#"
    SECURITY LABEL FOR anon ON FUNCTION anon.masking_value_for_column IS 'UNTRUSTED';
    "#,
        name = "unstrust_masking_engine_functions",
        requires = ["anon"]
    );

    //------------------------------------------------------------------------
    // Replica Masking
    //------------------------------------------------------------------------
    use crate::replica_masking;

    #[pg_extern]
    pub fn drop_replica_trigger_for_table(r: pg_sys::Oid) -> Option<bool> {
        replica_masking::drop_replica_trigger_for_table(r)
    }

    #[pg_extern]
    pub fn refresh_replica_trigger_for_table(r: pg_sys::Oid, p: String) -> Option<bool> {
        replica_masking::refresh_replica_trigger_for_table(r, p)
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

    //------------------------------------------------------------------------
    // Masking engine
    //------------------------------------------------------------------------
    use crate::static_masking;

    //
    // Here way need to declare manually the SQL mapping function because
    // currently (july 2024), PGRX does not support the REGCLASS type
    //
    //    https://github.com/pgcentralfoundation/pgrx/issues/1773
    //
    #[pg_extern(sql = "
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
    ")]

    pub fn anonymize_column(r: pg_sys::Oid, c: String, p: String) -> Option<bool> {
        static_masking::anonymize_column(r, c, p)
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
    pub fn anonymize_table(r: pg_sys::Oid, p: String) -> Option<bool> {
        static_masking::anonymize_table(r, p)
    }

    //
    // The static masking should not be used as masking filters, otherwise
    // it would create infinite loops !
    //
    extension_sql!(
        r#"
    SECURITY LABEL FOR anon ON FUNCTION anon.anonymize_column(TEXT,NAME) IS 'UNTRUSTED';
    SECURITY LABEL FOR anon ON FUNCTION anon.anonymize_table(TEXT) IS 'UNTRUSTED';
    "#,
        name = "unstrust_static_masking_functions",
        requires = ["anon"]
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
    pub fn list_masking_policies() -> Vec<String> {
        masking::list_masking_policies()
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

    //------------------------------------------------------------------------
    // DEBUG
    //
    // The functions below are not useful for the end user.
    // However they can provide priceless information when we need to fix a bug
    // or develop a new feature.
    // All functions below are NOT exposed when the extension is compiled
    // with `cargo pgrx run --release`
    //
    //------------------------------------------------------------------------
    #[cfg(debug_assertions)]
    #[pg_extern]
    pub fn get_masking_policy(roleid: pg_sys::Oid) -> Option<String> {
        masking::get_masking_policy(roleid)
    }

    use image::guess_format;
    #[pg_extern]
    pub fn image_blur(data: Vec<u8>, sigma: default!(f32, 10.0)) -> Vec<u8> {
        let format = guess_format(&data).expect("Failed to guess image format");
        let img = image::load_from_memory_with_format(&data, format).expect("Failed to load image");
        let mut output = std::io::Cursor::new(Vec::new());
        img.blur(sigma)
            .write_to(&mut output, format)
            .expect("Failed to write image");
        output.into_inner()
    }

    use pgrx::bgworkers::*;
    const MAX_BG_WORKERS: i32 = 4;
    use pgrx::pg_sys::MyProcPid;

    #[pg_extern]
    pub fn anonymize_database_parallel(
        jobs: i32,
        policy: default!(String, "'anon'"),
    ) -> Option<bool> {
        let oids = static_masking::get_masked_table_oids(policy.clone()).unwrap();
        anonymize_tables_parallel(jobs, policy, oids)
    }

    #[pg_extern]
    pub fn anonymize_schema_parallel(
        schemaname: String,
        jobs: i32,
        policy: default!(String, "'anon'"),
    ) -> Option<bool> {
        let oids =
            static_masking::get_masked_table_oids_in_schema(schemaname, policy.clone()).unwrap();
        anonymize_tables_parallel(jobs, policy, oids)
    }

    /// Dispatch the given masked table OIDs to background workers and wait for
    /// them.
    fn anonymize_tables_parallel(
        jobs: i32,
        policy: String,
        oids: Vec<pg_sys::Oid>,
    ) -> Option<bool> {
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
            let tables =
                static_masking::dispatch_tables_oid(nworkers, group_idx + 1, &oids, policy.clone())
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
                };
                let worker_data = serde_json::to_string(&worker_data)
                    .expect("Failed to serialize bgwriter extra data");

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
    use crate::fixture;
    use pgrx::prelude::*;

    #[pg_test]
    #[ignore]
    fn test_pg_init() {
        // not sure how to handle the _PG_init() tests at this level
        // This function is tested via `make installcheck`
    }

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
        assert!(random_double_precision(111.1, 999.9).unwrap() > 0.0);
        assert!(random_double_precision(111.1, 999.9).unwrap() < 1000.0);
    }

    #[pg_test]
    fn test_random_in_numrange() {
        let range = Range::<AnyNumeric>::new(AnyNumeric::from(1), AnyNumeric::from(10));
        assert!(random_in_numrange(range).is_some());
    }

    #[pg_test]
    fn test_random_real() {
        assert!(random_real(1.1, 10.333).unwrap() > 0.0);
        assert!(random_real(1.1, 10.333).unwrap() < 11.0);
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
    }

    #[pg_test]
    fn test_random_string_of_length() {
        assert_eq!(random_string_of_length(0), Some("".to_string()));
        assert_eq!(random_string_of_length(10).unwrap().len(), 10);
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

    #[pg_test]
    fn test_anon_get_function_schema() {
        assert_eq!(
            get_function_schema("pg_catalog.now()".into()),
            "pg_catalog".to_string()
        );

        assert_eq!(get_function_schema("now()".into()), "".to_string());
    }

    #[pg_test]
    fn test_image_blur() {
        let mut file = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        file.push("tests/data/barcode1.jpg");
        let data = std::fs::read(file).unwrap();
        image_blur(data.clone(), 99.9);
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
