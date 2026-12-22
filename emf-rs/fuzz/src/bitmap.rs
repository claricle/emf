//! Real fuzz entries for the bitmap parsers, shared with the stable corpus
//! driver: DIB pixel decode plus structural parse/serialize, and PNG strict
//! decode plus pixel surface and re-encode.
use eikopixel_dib;
use eikopixel_png;

/// Input cap for bitmap fuzzing.
pub const MAX_BITMAP_INPUT: usize = 1024 * 1024;

/// Pixel-surface budget: header-declared dimensions beyond this are
/// allocation-hostile and add no parser coverage.
const MAX_PIXEL_BYTES: usize = 16 * 1024 * 1024;

fn within_pixel_budget(data: &[u8]) -> bool {
    if data.len() < 40 {
        return true;
    }
    let header = eikopixel_dib::BitmapInfoHeader::parse(data);
    // i128: two extreme i32 dimensions multiply past i64's range.
    i128::from(header.width.unsigned_abs()) * i128::from(header.height.unsigned_abs()) * 4
        <= MAX_PIXEL_BYTES as i128
}

pub fn dib(data: &[u8]) {
    // Every header-dimension-driven decoder stays behind the pixel budget;
    // the structural parse allocates only stream-sized vectors and runs
    // regardless.
    if within_pixel_budget(data) {
        let _ = eikopixel_dib::decode(data, None, None);
        let _ = eikopixel_dib::decode(data, Some(data.len() / 2), None);
        let _ = eikopixel_dib::decode_rle8(data, None);
        let _ = eikopixel_dib::decode_rle4(data, None);
        let _ = eikopixel_dib::decode_bitfields(data, None);
    }
    if let Ok(image) = eikopixel_dib::DibImage::parse(data) {
        let bytes = eikopixel_dib::serialize_image(&image);
        let reparsed = eikopixel_dib::DibImage::parse(&bytes).expect("serialized DIB reparses");
        assert_eq!(reparsed, image);
    }
}

pub fn png(data: &[u8]) {
    if data.len() > MAX_BITMAP_INPUT {
        return;
    }
    if let Ok(model) = eikopixel_png::Png::decode(data) {
        assert_eq!(model.serialize(), data);
        if let Ok(surface) = eikopixel_png::surface::surface(&model) {
            if surface.width <= 1024 && surface.height <= 1024 {
                let encoded = eikopixel_png::encode_rgba8(surface.width, surface.height, &surface.rgba);
                if let Ok(bytes) = encoded {
                    let reparsed = eikopixel_png::Png::decode(&bytes).expect("encoded PNG reparses");
                    let round = eikopixel_png::surface::surface(&reparsed).expect("encoded decodes");
                    assert_eq!(round.rgba, surface.rgba);
                }
            }
        }
    }
}
