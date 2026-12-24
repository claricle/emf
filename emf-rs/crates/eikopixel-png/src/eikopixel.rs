//! `eikopixel` projection for the Eikogram PNG model: the decoded RGBA-8
//! surface, the native-layout surface, the libpng-faithful RGBA-8 encoder,
//! and the embedded ICC profile carriage.
//!
//! Multi-frame framing projects through [`eikopixel::ToAnimation`], which is
//! implemented alongside the animation chunk decoding.

use crate::zlib::zlib_decompress;
use crate::{encode_rgba8, surface as png_surface, Error, Png};
use eikopixel::{
    ColorSpace, FromSurface, IccProfile, LossReport, Surface, ToNativeSurface, ToSurface,
};

impl ToSurface for Png {
    fn to_surface(&self) -> Result<Surface, LossReport> {
        let decoded = png_surface::surface(self)
            .map_err(|error| LossReport::single(format!("PNG pixel decode failed: {error}")))?;
        Surface::from_rgba8(decoded.width, decoded.height, decoded.rgba)
    }
}

impl FromSurface for Png {
    fn from_surface(surface: &Surface) -> Result<Self, LossReport> {
        let pixels = surface.rgba8_pixels()?;
        let bytes = encode_rgba8(surface.width, surface.height, pixels)
            .map_err(|error| LossReport::single(format!("PNG encode failed: {error}")))?;
        Png::decode(&bytes).map_err(|error| {
            LossReport::single(format!("PNG encode produced an invalid stream: {error}"))
        })
    }
}

impl ToNativeSurface for Png {
    fn to_native_surface(&self) -> Result<Surface, LossReport> {
        let mut surface = png_surface::native_surface(self).map_err(|error| {
            LossReport::single(format!("PNG native surface decode failed: {error}"))
        })?;
        if let Some(profile) = icc_profile(self).map_err(|error| {
            LossReport::single(format!("PNG ICC profile decode failed: {error}"))
        })? {
            surface = surface.with_icc_profile(profile);
        }
        Ok(surface)
    }
}

/// The `eikopixel` colour space implied by a PNG colour type.
pub(crate) fn color_space_for(color_type: u8) -> ColorSpace {
    match color_type {
        0 | 4 => ColorSpace::Gray,
        _ => ColorSpace::Srgb,
    }
}

/// The embedded ICC colour profile carried by an `iCCP` chunk, if present.
///
/// The chunk holds a 1..79 byte Latin-1 profile name, a zero separator, a
/// compression method (0 = zlib), and the zlib-compressed profile bytes.
pub(crate) fn icc_profile(png: &Png) -> Result<Option<IccProfile>, Error> {
    let Some(chunk) = png.chunks.iter().find(|chunk| chunk.kind == *b"iCCP") else {
        return Ok(None);
    };
    let Some(separator) = chunk.data.iter().position(|&byte| byte == 0) else {
        return Err(Error::Format("iCCP profile name not terminated"));
    };
    if separator == 0 || separator > 79 {
        return Err(Error::Format("iCCP profile name length invalid"));
    }
    let name: String = chunk.data[..separator]
        .iter()
        .map(|&byte| char::from(byte))
        .collect();
    match chunk.data.get(separator + 1).copied() {
        Some(0) => {}
        Some(_) => return Err(Error::Format("iCCP unknown compression method")),
        None => return Err(Error::Format("iCCP missing compression method")),
    }
    let data = zlib_decompress(&chunk.data[separator + 2..])?;
    Ok(Some(IccProfile {
        data,
        name: Some(name),
    }))
}

#[cfg(test)]
mod tests {
    use super::icc_profile;
    use crate::zlib::zlib_compress;
    use crate::{Chunk, Ihdr, Png};
    use eikopixel::{ColorSpace, ColorType, ToNativeSurface, ToSurface};

    fn rgba8_png(extra: Vec<Chunk>) -> Png {
        let header = Ihdr {
            width: 1,
            height: 1,
            bit_depth: 8,
            color_type: 6,
            compression_method: 0,
            filter_method: 0,
            interlace_method: 0,
        };
        let compressed = zlib_compress(&[0, 1, 2, 3, 4], 6, 15).expect("compress scanline");
        let mut chunks = vec![Chunk {
            kind: *b"IHDR",
            data: header.serialize().to_vec(),
        }];
        chunks.extend(extra);
        chunks.push(Chunk {
            kind: *b"IDAT",
            data: compressed,
        });
        chunks.push(Chunk {
            kind: *b"IEND",
            data: Vec::new(),
        });
        let bytes = Png {
            chunks,
            ihdr: header,
        }
        .serialize();
        Png::decode(&bytes).expect("built stream decodes")
    }

    fn iccp_chunk(name: &[u8], profile: &[u8]) -> Chunk {
        let mut data = name.to_vec();
        data.push(0);
        data.push(0);
        data.extend_from_slice(&zlib_compress(profile, 6, 15).expect("compress profile"));
        Chunk {
            kind: *b"iCCP",
            data,
        }
    }

    #[test]
    fn native_surface_carries_the_icc_profile() {
        let profile = vec![1, 2, 3, 4, 5, 6, 7, 8, 9];
        let model = rgba8_png(vec![iccp_chunk(b"Test profile", &profile)]);
        let native = model.to_native_surface().expect("native surface");
        assert_eq!(native.color_type, ColorType::Rgba8);
        assert_eq!(native.color_space, ColorSpace::Srgb);
        let carried = native.icc_profile.expect("profile carried");
        assert_eq!(carried.name.as_deref(), Some("Test profile"));
        assert_eq!(carried.data, profile);
        // The RGBA-8 projection keeps its original shape and contract.
        let legacy = model.to_surface().expect("rgba8 surface");
        assert_eq!(
            legacy.rgba8_pixels().expect("rgba8"),
            [1, 2, 3, 4].as_slice()
        );
        assert_eq!(legacy.icc_profile, None);
    }

    #[test]
    fn malformed_icc_profiles_are_reported() {
        let unterminated = Chunk {
            kind: *b"iCCP",
            data: b"no name separator".to_vec(),
        };
        let model = rgba8_png(vec![unterminated]);
        let error = model.to_native_surface().expect_err("unterminated name");
        assert!(error.to_string().contains("iCCP profile name"), "{error}");

        let mut bad_method = b"profile".to_vec();
        bad_method.push(0);
        bad_method.push(7);
        let model = rgba8_png(vec![Chunk {
            kind: *b"iCCP",
            data: bad_method,
        }]);
        let error = model.to_native_surface().expect_err("unknown method");
        assert!(error.to_string().contains("compression method"), "{error}");
    }

    #[test]
    fn icc_profile_helper_ignores_streams_without_a_profile() {
        let model = rgba8_png(Vec::new());
        assert_eq!(icc_profile(&model).expect("no profile"), None);
    }
}
