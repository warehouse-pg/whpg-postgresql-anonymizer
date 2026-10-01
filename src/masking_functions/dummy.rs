use pgrx::prelude::*;

//
// Loading custom fake data
//
extension_sql_file!(
    "../../sql/data/street_name.sql",
    requires = ["anon", dummy_street_name]
);

///
/// Call a faking function based on its name and locale
///
/// For instance:
///  dummy!(Firstname,"ar_SA") will call FirstName<AR_SA>.fake()
///
/// The list of supported locales is here
/// https://docs.rs/fake/latest/fake/locales/
///
/// We use the ISO codes for the locale instead of the fake-rs codes
///
#[macro_export]
macro_rules! dummy {
    ($struct: ident, $locale: ident ) => {
        match $locale.as_ref() {
            "ar_SA" => $struct(AR_SA).fake(),
            "en_US" => $struct(EN).fake(),
            "fr_FR" => $struct(FR_FR).fake(),
            "ja_JP" => $struct(JA_JP).fake(),
            "pt_BR" => $struct(PT_BR).fake(),
            "zh_CN" => $struct(ZH_CN).fake(),
            "zh_TW" => $struct(ZH_TW).fake(),
            _ => panic!(
                "Anon: {} is not a supported locale for {}",
                $locale,
                stringify!($struct),
            ),
        }
    };
}

/// Convert a i32 Range into a usize Range
#[macro_export]
macro_rules! range_usize {
    ( $range_i32: ident ) => {
        core::ops::Range::<usize> {
            start: *$range_i32.lower().unwrap().get().unwrap() as usize,
            end: *$range_i32.upper().unwrap().get().unwrap() as usize,
        }
    };
}

#[macro_export]
macro_rules! dummy_with_range {
    ($struct: ident, $locale: ident, $range_i32: ident ) => {
        match &$locale as &str{
//            "ar_SA" => $struct(AR_SA,crate::range_usize!($range_i32)).fake::<Vec<String>>().join(" "),
            "en_US" => $struct(EN,$crate::range_usize!($range_i32)).fake::<Vec<String>>().join(" "),
            "fr_FR" => $struct(FR_FR,$crate::range_usize!($range_i32)).fake::<Vec<String>>().join(" "),
            "ja_JP" => $struct(JA_JP,$crate::range_usize!($range_i32)).fake::<Vec<String>>().join(" "),
            "pt_BR" => $struct(PT_BR,$crate::range_usize!($range_i32)).fake::<Vec<String>>().join(" "),
            "zh_CN" => $struct(ZH_CN,$crate::range_usize!($range_i32)).fake::<Vec<String>>().join(" "),
            "zh_TW" => $struct(ZH_TW,$crate::range_usize!($range_i32)).fake::<Vec<String>>().join(" "),
            _       => panic!(  "Anon: {} is not a supported locale",
                                $locale
                        ),
        }
    }
}

/// Create a Rust binding for a function that has only a French locale
#[macro_export]
macro_rules! declare_french_fn_String {
    ($name: tt, $struct: ident ) => {
        #[pg_extern(schema = "anon")]
        pub fn $name() -> String {
            $struct(FR_FR).fake()
        }
    };
}

/// Create a simple Rust binding function for a given fake-rs Struct
#[macro_export]
macro_rules! declare_fn_String {
    ($name: tt, $struct: ident) => {
        #[pg_extern(schema = "anon")]
        pub fn $name() -> String {
            $struct.fake()
        }
    };
}

///
/// Create 2 Rust functions for a given **localized** fake-rs Struct
///
/// For instance:
///    the macro declare_fn_String!(dummy_first_name,Firstname)
///    will create 2 PGRX external functions:
///         * `dummy_first_name_locale(locale: &str)`
///         * `dummy_first_name()`
///    and those 2 functions will be linked to 2 SQL functions by PGRX
///         * SELECT anon.dummy_first_name_locale(locale TEXT)
///         * SELECT anon.dummy_first_name()
///
#[macro_export]
macro_rules! declare_l10n_fn_String {
    ($name: tt, $struct: ident) => {
        paste::paste! {
            #[pg_extern(schema="anon")]
            pub fn [ < $name _locale > ](locale: String) -> String {
                dummy!($struct,locale)
            }
        }

        #[pg_extern(schema = "anon")]
        pub fn $name() -> String {
            let locale = &$crate::guc::ANON_DUMMY_LOCALE
                .get()
                .unwrap_or(c"en_us".into())
                .into_string()
                .expect("should be a string");
            dummy!($struct, locale)
        }
    };
}

#[macro_export]
macro_rules! declare_l10n_fn_with_range_to_string {
    ($name: tt, $struct: ident) => {
        paste::paste! {
            #[pg_extern(schema="anon")]
            pub fn [ < $name _locale > ](
                    locale: String,
                    r: pgrx::Range<i32>)
                -> String {
                return $crate::dummy_with_range!($struct,locale,r);
            }
        }

        #[pg_extern(schema = "anon")]
        pub fn $name(r: pgrx::Range<i32>) -> String {
            let locale = $crate::guc::ANON_DUMMY_LOCALE
                .get()
                .unwrap_or(c"en_us".into())
                .into_string()
                .expect("should be a string");
            return $crate::dummy_with_range!($struct, locale, r);
        }
    };
}

use fake::Fake;
use fake::locales::*;

// Address
use fake::faker::address::raw::*;

declare_l10n_fn_String!(dummy_city_prefix, CityPrefix);
declare_l10n_fn_String!(dummy_city_suffix, CitySuffix);
declare_l10n_fn_String!(dummy_city_name, CityName);
declare_l10n_fn_String!(dummy_country_name, CountryName);
declare_l10n_fn_String!(dummy_country_code, CountryCode);
declare_l10n_fn_String!(dummy_street_suffix, StreetSuffix);
declare_l10n_fn_String!(dummy_street_name, StreetName);
declare_l10n_fn_String!(dummy_timezone, TimeZone);
declare_l10n_fn_String!(dummy_state_name, StateName);
declare_l10n_fn_String!(dummy_state_abbr, StateAbbr);
declare_l10n_fn_String!(dummy_secondary_address_type, SecondaryAddressType);
declare_l10n_fn_String!(dummy_secondary_address, SecondaryAddress);
declare_l10n_fn_String!(dummy_zip_code, ZipCode);
declare_l10n_fn_String!(dummy_post_code, PostCode);
declare_l10n_fn_String!(dummy_building_number, BuildingNumber);
declare_l10n_fn_String!(dummy_latitude, Latitude);
declare_l10n_fn_String!(dummy_longitude, Longitude);
//declare_l10n_fn_String!(dummy_Geohash(precision: u8);

// Administrative
use fake::faker::administrative::raw::*;
declare_french_fn_String!(dummy_health_insurance_code, HealthInsuranceCode);

// Automotive
use fake::faker::automotive::raw::*;
declare_french_fn_String!(dummy_licence_plate, LicencePlate);

// Barcode
use fake::faker::barcode::raw::*;
declare_l10n_fn_String!(dummy_isbn, Isbn);
declare_l10n_fn_String!(dummy_isbn13, Isbn13);

// Color
use fake::faker::color::raw::*;
declare_l10n_fn_String!(dummy_hex_color, HexColor);
declare_l10n_fn_String!(dummy_rgb_color, RgbColor);
declare_l10n_fn_String!(dummy_rgba_color, RgbaColor);
declare_l10n_fn_String!(dummy_hsl_color, HslColor);
declare_l10n_fn_String!(dummy_hsla_color, HslaColor);
declare_l10n_fn_String!(dummy_color, Color);

// Company
use fake::faker::company::raw::*;
declare_l10n_fn_String!(dummy_company_suffix, CompanySuffix);
declare_l10n_fn_String!(dummy_company_name, CompanyName);
declare_l10n_fn_String!(dummy_buzzword, Buzzword);
declare_l10n_fn_String!(dummy_buzzword_middle, BuzzwordMiddle);
declare_l10n_fn_String!(dummy_buzzword_tail, BuzzwordTail);
declare_l10n_fn_String!(dummy_catchphrase, CatchPhrase);
declare_l10n_fn_String!(dummy_bs_verb, BsVerb);
declare_l10n_fn_String!(dummy_bs_adj, BsAdj);
declare_l10n_fn_String!(dummy_bs_noun, BsNoun);
declare_l10n_fn_String!(dummy_bs, Bs);
declare_l10n_fn_String!(dummy_profession, Profession);
declare_l10n_fn_String!(dummy_industry, Industry);

// Creditcard
use fake::faker::creditcard::raw::*;
declare_l10n_fn_String!(dummy_credit_card_number, CreditCardNumber);

// Currency
use fake::faker::currency::raw::*;
declare_l10n_fn_String!(dummy_currency_code, CurrencyCode);
declare_l10n_fn_String!(dummy_currency_name, CurrencyName);
declare_l10n_fn_String!(dummy_currency_symbol, CurrencySymbol);

// Filesystem
use fake::faker::filesystem::raw::*;
declare_l10n_fn_String!(dummy_file_path, FilePath);
declare_l10n_fn_String!(dummy_file_name, FileName);
declare_l10n_fn_String!(dummy_file_extension, FileExtension);
declare_l10n_fn_String!(dummy_dir_path, DirPath);

// Finance
use fake::faker::finance::raw::*;
declare_l10n_fn_String!(dummy_bic, Bic);
declare_l10n_fn_String!(dummy_isin, Isin);

// HTTP
use fake::faker::http::raw::*;
declare_l10n_fn_String!(dummy_rfc_status_code, RfcStatusCode);
declare_l10n_fn_String!(dummy_valid_statux_code, ValidStatusCode);

// Internet
use fake::faker::internet::raw::*;
declare_l10n_fn_String!(dummy_free_email_provider, FreeEmailProvider);
declare_l10n_fn_String!(dummy_domain_suffix, DomainSuffix);
declare_l10n_fn_String!(dummy_free_email, FreeEmail);
declare_l10n_fn_String!(dummy_safe_email, SafeEmail);
declare_l10n_fn_String!(dummy_username, Username);
//declare_l10n_fn_with_range_to_string!(dummy_password,Password);
//declare_l10n_fn_String!(dummy_Password(len_range: Range<usize>);
declare_l10n_fn_String!(dummy_ipv4, IPv4);
declare_l10n_fn_String!(dummy_ipv6, IPv6);
declare_l10n_fn_String!(dummy_ip, IP);
declare_l10n_fn_String!(dummy_mac_address, MACAddress);
declare_l10n_fn_String!(dummy_user_agent, UserAgent);

// Lorem
use fake::faker::lorem::raw::*;
declare_l10n_fn_String!(dummy_word, Word);
declare_l10n_fn_with_range_to_string!(dummy_words, Words);
//declare_l10n_fn_with_range_to_string!(dummy_sentence,Sentence);
//declare_l10n_fn_with_range_to_string!(dummy_sentences,Sentences);

// Person
use fake::faker::name::raw::*;
declare_l10n_fn_String!(dummy_first_name, FirstName);
declare_l10n_fn_String!(dummy_last_name, LastName);
declare_l10n_fn_String!(dummy_title, Title);
declare_l10n_fn_String!(dummy_suffix, Suffix);
declare_l10n_fn_String!(dummy_name, Name);
declare_l10n_fn_String!(dummy_name_with_title, NameWithTitle);

// Phone Number
use fake::faker::phone_number::raw::*;
declare_l10n_fn_String!(dummy_phone_number, PhoneNumber);
declare_l10n_fn_String!(dummy_cell_number, CellNumber);

// UUID
use fake::uuid::*;
declare_fn_String!(dummy_uuidv1, UUIDv1);
declare_fn_String!(dummy_uuidv3, UUIDv3);
declare_fn_String!(dummy_uuidv4, UUIDv4);
declare_fn_String!(dummy_uuidv5, UUIDv5);
