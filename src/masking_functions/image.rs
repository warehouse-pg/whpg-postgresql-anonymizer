///
/// Masking images
///
use pgrx::*;

#[pg_extern(schema = "anon", stable)]
fn image_blur(data: Vec<u8>, sigma: default!(f32, 10.0)) -> Vec<u8> {
    let format = image::guess_format(&data).expect("Failed to guess image format");
    let img = image::load_from_memory_with_format(&data, format).expect("Failed to load image");
    let mut output = std::io::Cursor::new(Vec::new());
    img.blur(sigma)
        .write_to(&mut output, format)
        .expect("Failed to write image");
    output.into_inner()
}

//----------------------------------------------------------------------------
// Tests
//----------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_image_blur() {
        let mut file = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        file.push("tests/data/barcode1.jpg");
        let data = std::fs::read(file).unwrap();
        image_blur(data.clone(), 99.9);
    }
}
