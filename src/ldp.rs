use pgrx::prelude::*;
use rand::Rng;

/// Convert epsilon to PTTT (kept percentage: q - p)
fn pttt_from_epsilon(epsilon: f64, max_v: i32) -> f64 {
    let k = max_v as f64;
    let x = epsilon.exp();
    (x - 1.0) / (x + k - 1.0)
}

/// Convert PTTT (kept percentage) to epsilon
fn epsilon_from_pttt(pttt: f64, max_v: i32) -> Result<f64, String> {
    if max_v < 2 {
        return Err("MAX_V must be >= 2".to_string());
    }
    if pttt < 0.0 || pttt >= 1.0 {
        return Err("PTTT must be in [0, 1)".to_string());
    }

    let k = max_v as f64;
    let x = (1.0 + pttt * (k - 1.0)) / (1.0 - pttt);
    Ok(x.ln())
}

/// Apply LDP GRRM using epsilon parameter
#[pg_extern(schema = "anon")]
fn ldp_grrm(value: i32, epsilon: f64, max_v: i32) -> i32 {
    if epsilon <= 0.0 {
        error!("Epsilon must be greater than 0");
    }
    if max_v < 2 {
        error!("MAX_V must be >= 2");
    }

    let exp_epsilon = epsilon.exp();
    let q = exp_epsilon / (exp_epsilon + max_v as f64 - 1.0);
    let p = 1.0 / (exp_epsilon + max_v as f64 - 1.0);
    let threshold = q - p;

    let mut rng = rand::thread_rng();
    let rand_val: f64 = rng.gen();

    if rand_val <= threshold {
        // Keep the true value
        value
    } else {
        // Generate a random non-truth value
        let offset: i32 = rng.gen_range(1..max_v);
        ((value - 1 + offset) % max_v) + 1
    }
}

/// Apply LDP GRRM using kept percentage (PTTT) parameter
#[pg_extern(schema = "anon")]
fn ldp_grrm_pttt(value: i32, kept_percentage: f64, max_v: i32) -> i32 {
    let epsilon = match epsilon_from_pttt(kept_percentage, max_v) {
        Ok(eps) => eps,
        Err(e) => error!("{}", e),
    };
    
    ldp_grrm(value, epsilon, max_v)
}

#[cfg(any(test, feature = "pg_test"))]
#[pg_schema]
mod tests {
    use pgrx::prelude::*;

    #[pg_test]
    fn test_ldp_grrm_bounds() {
        for _ in 0..100 {
            let result = crate::ldp::ldp_grrm(5, 1.0, 10);
            assert!(result >= 1 && result <= 10);
        }
    }

    #[pg_test]
    fn test_ldp_grrm_pttt_bounds() {
        for _ in 0..100 {
            let result = crate::ldp::ldp_grrm_pttt(5, 0.65, 10);
            assert!(result >= 1 && result <= 10);
        }
    }

    #[pg_test]
    #[should_panic(expected = "Epsilon must be greater than 0")]
    fn test_invalid_epsilon() {
        crate::ldp::ldp_grrm(5, 0.0, 10);
    }

    #[pg_test]
    #[should_panic(expected = "MAX_V must be >= 2")]
    fn test_invalid_max_v() {
        crate::ldp::ldp_grrm(5, 1.0, 1);
    }

    #[pg_test]
    fn test_conversion_consistency() {
        let epsilon = 1.0;
        let max_v = 10;
        let pttt = crate::ldp::pttt_from_epsilon(epsilon, max_v);
        let back_to_epsilon = crate::ldp::epsilon_from_pttt(pttt, max_v).unwrap();
        assert!((epsilon - back_to_epsilon).abs() < 1e-9);
    }
}