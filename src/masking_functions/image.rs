use image::*;
use nutype::nutype;
///
/// Masking images
///
use pgrx::*;

// Gaussian blur has no max value, we think 200 is largely enough
#[nutype(
    validate(finite, greater = 0.0, less_or_equal = 200.0),
    derive(Debug, Clone, Copy, PartialEq, PartialOrd, AsRef, Into)
)]
struct Sigma(f32);

#[pg_extern(schema = "anon", stable)]
fn image_blur(data: &[u8], sigma: default!(f32, 10.0)) -> Vec<u8> {
    let bounded_sigma =
        Sigma::try_new(sigma).unwrap_or_else(|e| pgrx::error!("Anon: Invalid sigma {sigma} : {e}"));

    let format = image::guess_format(data)
        .unwrap_or_else(|e| pgrx::error!("Anon: Failed to guess image format : {e}"));

    // 4096x4096 and 256Mo seems sufficient
    let mut limits = Limits::default();
    limits.max_image_width = Some(4096);
    limits.max_image_height = Some(4096);
    limits.max_alloc = Some(256 * 1024 * 1024);

    let mut reader = ImageReader::with_format(std::io::Cursor::new(data), format);
    reader.limits(limits);

    let img = match reader.decode() {
        Ok(img) => img,
        Err(ImageError::Limits(e)) => {
            pgrx::error!("Anon: Image rejected, limit exceeded: {:?}", e.kind());
        }
        Err(e) => pgrx::error!("Anon: Failed to load image : {e}"),
    };

    let mut output = std::io::Cursor::new(Vec::new());
    img.blur(bounded_sigma.into_inner())
        .write_to(&mut output, format)
        .expect("Failed to write image");
    output.into_inner()
}

//----------------------------------------------------------------------------
// Tests
//----------------------------------------------------------------------------

#[cfg(any(test, feature = "pg_test"))]
#[pg_schema]
mod tests {
    use super::*;

    #[pg_test]
    fn test_image_blur() {
        let mut file = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        file.push("tests/data/barcode1.jpg");
        let data = std::fs::read(file).unwrap();
        image_blur(&data, 99.9);
    }

    #[pg_test(error = "Anon: Image rejected, limit exceeded: DimensionError")]
    fn test_image_blur_too_wide() {
        let mut file = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        file.push("tests/data/too_wide.png");
        let data = std::fs::read(file).unwrap();
        image_blur(&data, 99.9);
    }
}
