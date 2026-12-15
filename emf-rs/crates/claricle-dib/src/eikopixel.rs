//! `eikopixel` projection for the claricle DIB model.
//!
//! The pixel decode mirrors the Ruby ground truth (`DibDecoder`) exactly;
//! `bits_offset` and `mono_palette` carry the EMF-record context the
//! structural model does not retain.

use crate::{
    decode::{decode, Decoded},
    encode_rgba_as_bgra_rgb32, serialize_image, DibImage,
};
use eikopixel::{FromSurface, LossReport, Surface, ToSurface};

/// Decode raw DIB bytes to a pixel surface under record-level context.
///
/// * `bits_offset` — the record's padded pixel start (the Ruby chain's
///   `cb_bmi`); `None` derives it from the header and palette.
/// * `mono_palette` — the 1-bpp brush text/background override.
pub fn decode_surface(
    dib: &[u8],
    bits_offset: Option<usize>,
    mono_palette: Option<[[u8; 4]; 2]>,
) -> Result<Surface, LossReport> {
    match decode(dib, bits_offset, mono_palette) {
        Some(Decoded::Rgba(decoded)) => {
            let width = u32::try_from(decoded.width).map_err(|_| {
                LossReport::single(format!("DIB width {} is negative", decoded.width))
            })?;
            let height = u32::try_from(decoded.height).map_err(|_| {
                LossReport::single(format!("DIB height {} is negative", decoded.height))
            })?;
            Surface::from_rgba8(width, height, decoded.rgba)
        }
        Some(Decoded::Png(payload)) => Err(LossReport::single(format!(
            "DIB carries an embedded PNG payload ({} bytes); its pixels need the PNG model",
            payload.len()
        ))),
        Some(Decoded::Jpeg(payload)) => Err(LossReport::single(format!(
            "DIB carries an embedded JPEG payload ({} bytes); no JPEG pixel model exists",
            payload.len()
        ))),
        None => Err(LossReport::single(
            "DIB pixel decode is not supported for this header or compression",
        )),
    }
}

impl DibImage {
    /// Project the model to a pixel surface under record-level decode context.
    pub fn to_surface_with(
        &self,
        bits_offset: Option<usize>,
        mono_palette: Option<[[u8; 4]; 2]>,
    ) -> Result<Surface, LossReport> {
        decode_surface(&serialize_image(self), bits_offset, mono_palette)
    }
}

impl ToSurface for DibImage {
    fn to_surface(&self) -> Result<Surface, LossReport> {
        self.to_surface_with(None, None)
    }
}

impl FromSurface for DibImage {
    fn from_surface(surface: &Surface) -> Result<Self, LossReport> {
        let pixels = surface.rgba8_pixels()?;
        let width = i32::try_from(surface.width)
            .map_err(|_| LossReport::single("surface width does not fit a DIB header"))?;
        let height = i32::try_from(surface.height)
            .map_err(|_| LossReport::single("surface height does not fit a DIB header"))?;
        let bytes = encode_rgba_as_bgra_rgb32(width, height, pixels);
        if bytes.is_empty() {
            return Err(LossReport::single(format!(
                "DIB cannot encode a {}x{} surface",
                surface.width, surface.height
            )));
        }
        DibImage::parse(&bytes).map_err(|error| {
            LossReport::single(format!("DIB encode produced an invalid image: {error}"))
        })
    }
}
