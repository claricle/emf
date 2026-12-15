//! Eikogram Pixel Model (the raster super-model).
//!
//! A [`Surface`] is a decoded, format-free pixel surface. Format models
//! project to and from it through [`ToSurface`] and [`FromSurface`]; the
//! vocabulary here contains no concrete image format and this crate performs
//! no format I/O.

use std::fmt;

/// Pixel layout of a [`Surface`]'s `pixels` buffer.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ColorType {
    /// Four 8-bit channels per pixel: red, green, blue, alpha.
    Rgba8,
    /// Three 8-bit channels per pixel: red, green, blue.
    Rgb8,
    /// One 8-bit palette index per pixel into [`Surface::palette`].
    Indexed8,
    /// One 8-bit luminance channel per pixel.
    Gray8,
    /// Two 8-bit channels per pixel: luminance, alpha.
    GrayAlpha8,
}

/// Colour space of a [`Surface`]'s pixel values.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ColorSpace {
    /// Device RGB / sRGB, the default for decoded surfaces.
    Srgb,
    /// Unspecified or device-dependent colour space.
    Unspecified,
}

/// A palette entry, stored in channel order.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PaletteEntry {
    pub red: u8,
    pub green: u8,
    pub blue: u8,
    pub alpha: u8,
}

/// A decoded, format-free pixel surface.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Surface {
    pub width: u32,
    pub height: u32,
    /// Bytes between the starts of consecutive rows in `pixels`.
    pub stride: usize,
    /// Row-major pixel data (`stride * height` bytes for a full surface).
    pub pixels: Vec<u8>,
    /// Palette entries when `color_type` is indexed; empty otherwise.
    pub palette: Vec<PaletteEntry>,
    pub color_type: ColorType,
    pub color_space: ColorSpace,
}

impl Surface {
    /// Build a tightly packed RGBA-8 surface.
    pub fn from_rgba8(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        let stride = rgba8_stride(width)?;
        let expected = stride
            .checked_mul(height as usize)
            .ok_or_else(|| LossReport::single("surface pixel buffer size overflows"))?;
        if pixels.len() != expected {
            return Err(LossReport::single(format!(
                "RGBA-8 surface of {width}x{height} expects {expected} bytes, got {}",
                pixels.len()
            )));
        }
        Ok(Self {
            width,
            height,
            stride,
            pixels,
            palette: Vec::new(),
            color_type: ColorType::Rgba8,
            color_space: ColorSpace::Srgb,
        })
    }

    /// The tightly packed RGBA-8 pixel bytes, if this surface is RGBA-8.
    pub fn rgba8_pixels(&self) -> Result<&[u8], LossReport> {
        if self.color_type != ColorType::Rgba8 {
            return Err(LossReport::single(format!(
                "surface colour type {:?} is not RGBA-8",
                self.color_type
            )));
        }
        let expected_stride = rgba8_stride(self.width)?;
        if self.stride != expected_stride {
            return Err(LossReport::single(format!(
                "RGBA-8 surface stride {} does not match row width {expected_stride}",
                self.stride
            )));
        }
        let expected = self
            .stride
            .checked_mul(self.height as usize)
            .ok_or_else(|| LossReport::single("surface pixel buffer size overflows"))?;
        if self.pixels.len() != expected {
            return Err(LossReport::single(format!(
                "RGBA-8 surface of {}x{} expects {expected} bytes, got {}",
                self.width,
                self.height,
                self.pixels.len()
            )));
        }
        Ok(&self.pixels)
    }
}

fn rgba8_stride(width: u32) -> Result<usize, LossReport> {
    let width = usize::try_from(width)
        .map_err(|_| LossReport::single("surface width does not fit usize"))?;
    width
        .checked_mul(4)
        .ok_or_else(|| LossReport::single("surface row stride overflows"))
}

/// What a projection lost or refused.
///
/// An empty report is faithful. Projection traits return a non-empty report
/// when a conversion cannot be performed without loss.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LossReport {
    losses: Vec<String>,
}

impl LossReport {
    pub fn new() -> Self {
        Self::default()
    }

    /// A report holding one loss message.
    pub fn single(loss: impl Into<String>) -> Self {
        Self {
            losses: vec![loss.into()],
        }
    }

    /// Append one loss message.
    pub fn push(&mut self, loss: impl Into<String>) {
        self.losses.push(loss.into());
    }

    /// Whether the projection was faithful (no recorded losses).
    pub fn is_faithful(&self) -> bool {
        self.losses.is_empty()
    }

    pub fn losses(&self) -> &[String] {
        &self.losses
    }

    pub fn into_losses(self) -> Vec<String> {
        self.losses
    }
}

impl fmt::Display for LossReport {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        if self.losses.is_empty() {
            write!(f, "no loss")
        } else {
            write!(f, "{}", self.losses.join("; "))
        }
    }
}

impl std::error::Error for LossReport {}

impl From<String> for LossReport {
    fn from(loss: String) -> Self {
        Self::single(loss)
    }
}

impl From<&str> for LossReport {
    fn from(loss: &str) -> Self {
        Self::single(loss)
    }
}

/// Project a format model into the raster super-model.
pub trait ToSurface {
    fn to_surface(&self) -> Result<Surface, LossReport>;
}

/// Build a format model from the raster super-model.
pub trait FromSurface: Sized {
    fn from_surface(surface: &Surface) -> Result<Self, LossReport>;
}

#[cfg(test)]
mod tests {
    use super::{ColorType, FromSurface, LossReport, Surface, ToSurface};

    struct Solid(u8);

    impl ToSurface for Solid {
        fn to_surface(&self) -> Result<Surface, LossReport> {
            Surface::from_rgba8(2, 1, vec![self.0, 0, 0, 255, self.0, 0, 0, 255])
        }
    }

    impl FromSurface for Solid {
        fn from_surface(surface: &Surface) -> Result<Self, LossReport> {
            let pixels = surface.rgba8_pixels()?;
            Ok(Self(pixels[0]))
        }
    }

    #[test]
    fn rgba8_surface_round_trips_through_the_traits() {
        let model = Solid(7);
        let surface = model.to_surface().expect("surface");
        assert_eq!(surface.width, 2);
        assert_eq!(surface.height, 1);
        assert_eq!(surface.stride, 8);
        assert_eq!(surface.color_type, ColorType::Rgba8);
        assert_eq!(Solid::from_surface(&surface).expect("model").0, 7);
    }

    #[test]
    fn rejects_a_short_pixel_buffer() {
        let error = Surface::from_rgba8(2, 2, vec![0; 4]).expect_err("short buffer rejected");
        assert!(!error.is_faithful());
        assert!(error.to_string().contains("expects 16 bytes"));
    }

    #[test]
    fn loss_report_accumulates_messages() {
        let mut report = LossReport::new();
        assert!(report.is_faithful());
        report.push("first");
        report.push(String::from("second"));
        assert_eq!(
            report
                .losses()
                .iter()
                .map(String::as_str)
                .collect::<Vec<_>>(),
            vec!["first", "second"]
        );
        assert_eq!(report.to_string(), "first; second");
        assert_eq!(
            LossReport::from("one")
                .losses()
                .iter()
                .map(String::as_str)
                .collect::<Vec<_>>(),
            vec!["one"]
        );
        assert_eq!(
            LossReport::from(String::from("one"))
                .losses()
                .iter()
                .map(String::as_str)
                .collect::<Vec<_>>(),
            vec!["one"]
        );
    }
}
