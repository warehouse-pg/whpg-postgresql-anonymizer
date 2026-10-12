use pgrx::pg_extern;
use regex::Regex;
use std::sync::LazyLock;

// Scramble part of an input string
//
// ```rust,ignore
// assert_eq!(partial("abcdefgh",1,"xxxx",3), "axxxxfgh");
// ```
//
// # Panics
//
// * when prefix in is not convertible from i32 to usize
// * when suffix in is not convertible from i32 to usize
#[pg_extern(schema = "anon")]
fn partial(ov: Option<&str>, prefix: i32, padding: &str, suffix: i32) -> Option<String> {
    let prefix: usize = prefix.try_into().expect("prefix must be positive");
    let suffix: usize = suffix.try_into().expect("suffix must be positive");

    let ov = ov?; // return None if ov is None
    let chars: Vec<char> = ov.chars().collect();

    // avoid addition to prevent i32 overflow
    if prefix >= chars.len() || suffix >= chars.len() || prefix >= chars.len() - suffix {
        Some(padding.to_owned())
    } else {
        // prefix and suffix have been checked so theses reads a safe
        let start: String = chars[..prefix].iter().collect();
        let end: String = chars[chars.len() - suffix..].iter().collect();

        Some(format!("{start}{padding}{end}"))
    }
}

static EMAIL_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^([^@]+)@([^@]+)[.]([[:alnum:]-]+)$").expect("Hardcoded valid email regex")
});

// Simplistic scrambling of an email adress
//
// ```rust,ignore
// assert_eq!(partial_email("daamien@gmail.com"), "da******@gm******.com");
// ```
//
#[pg_extern(schema = "anon")]
pub fn partial_email(ov: Option<&str>) -> Option<String> {
    let ov = ov?; // return None if ov is None
    let Some(caps) = EMAIL_RE.captures(ov) else {
        return Some("******@******".to_owned());
    };

    let local = &caps[1];
    let domain = &caps[2];
    let top_level_domain = &caps[3];

    Some(format!(
        "{}******@{}******.{}",
        local.chars().take(2).collect::<String>(),
        domain.chars().take(2).collect::<String>(),
        top_level_domain,
    ))
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn test_partial() {
        assert_eq!(
            partial(Some("0609110911"), 2, "******", 2),
            Some("06******11".to_string())
        );
        assert_eq!(
            partial(Some("911"), 2, "******", 2),
            Some("******".to_string())
        );
        assert_eq!(
            partial(Some("12345"), 2, "******", 2),
            Some("12******45".to_string())
        );
        assert_eq!(
            partial(Some("abcdefgh"), 1, "xxxxxx", 1),
            Some("axxxxxxh".to_string())
        );
        assert_eq!(partial(None, 1, "xxxxxx", 1), None);
        assert_eq!(
            partial(Some("1234567890"), 3, "*", 3),
            Some("123*890".to_string())
        );
        assert_eq!(
            partial(
                Some("dnfjdnvljdnvjsdn"),
                1,
                "ZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZ",
                0
            ),
            Some("dZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZ".to_string())
        );

        // sanity checks on suffix and prefixes
        assert_eq!(partial(Some("dnf"), 100, "ZZZ", 0), Some("ZZZ".to_string()));
        assert_eq!(partial(Some("dnf"), 0, "ZZZ", 100), Some("ZZZ".to_string()));
        assert_eq!(partial(Some("dnf"), 2, "ZZZ", 1), Some("ZZZ".to_string()));

        assert_eq!(
            partial(Some("dnf"), i32::MAX, "ZZZ", i32::MAX),
            Some("ZZZ".to_string())
        );
    }

    #[test]
    #[should_panic(expected = "prefix must be positive")]
    fn test_partial_invalid_prefix() {
        let _ = partial(Some("0609110911"), -2, "******", 2);
    }

    #[test]
    #[should_panic(expected = "suffix must be positive")]
    fn test_partial_invalid_suffix() {
        let _ = partial(Some("0609110911"), 2, "******", -2);
    }

    #[test]
    fn test_partial_email() {
        assert_eq!(
            partial_email(Some("sarah.connor@gmail.com")),
            Some("sa******@gm******.com".to_string())
        );
        assert_eq!(
            partial_email(Some("x@y.com")),
            Some("x******@y******.com".to_string())
        );
        assert_eq!(
            partial_email(Some("daamien@gmail.com")),
            Some("da******@gm******.com".to_string())
        );
        assert_eq!(
            partial_email(Some("big@ben.co.uk")),
            Some("bi******@be******.uk".to_string())
        );

        assert_eq!(partial_email(None), None);

        // Invalid email (according to our simplistic regex)
        assert_eq!(
            partial_email(Some("x@y.secret value")),
            Some("******@******".to_string())
        );
        assert_eq!(
            partial_email(Some("invalid-email")),
            Some("******@******".to_string())
        );
        assert_eq!(
            partial_email(Some("john.connor")),
            Some("******@******".to_string())
        );
        assert_eq!(
            partial_email(Some("kyle.localhost")),
            Some("******@******".to_string())
        );

        // UTF-8 safe
        assert_eq!(
            partial_email(Some("éloi@example.com")),
            Some("él******@ex******.com".to_string())
        );
    }
}
