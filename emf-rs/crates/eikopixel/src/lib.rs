//! Eikogram Pixel Model (the raster super-model).
//!
//! A [`Surface`] is a decoded, format-free pixel surface. Format models
//! project to and from it through [`ToSurface`] and [`FromSurface`]; the
//! vocabulary here contains no concrete image format and this crate performs
//! no format I/O.
//!
//! The vocabulary covers the raster concerns additively:
//!
//! * [`ColorType`] carries the pixel layout — 8-bit and 16-bit channel
//!   layouts, indexed (palette) pixels, and CMYK;
//! * [`ColorSpace`] and [`IccProfile`] carry the colour semantics;
//! * [`Animation`] and [`Frame`] carry multi-frame framing (display delay,
//!   disposal, blend) over the same [`Surface`] type.

use std::fmt;

/// Pixel layout of a [`Surface`]'s `pixels` buffer.
///
/// The 16-bit layouts store every channel as two bytes, most-significant byte
/// first (big-endian), matching the network sample order of 16-bit raster
/// streams.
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
    /// Four 16-bit channels per pixel, big-endian: red, green, blue, alpha.
    Rgba16,
    /// Three 16-bit channels per pixel, big-endian: red, green, blue.
    Rgb16,
    /// One 16-bit big-endian luminance channel per pixel.
    Gray16,
    /// Two 16-bit channels per pixel, big-endian: luminance, alpha.
    GrayAlpha16,
    /// Four 8-bit channels per pixel: cyan, magenta, yellow, black.
    Cmyk8,
}

impl ColorType {
    /// Bytes per pixel in a tightly packed surface of this layout.
    pub fn bytes_per_pixel(self) -> usize {
        match self {
            ColorType::Rgba8 | ColorType::Cmyk8 => 4,
            ColorType::Rgb8 => 3,
            ColorType::Indexed8 | ColorType::Gray8 => 1,
            ColorType::GrayAlpha8 | ColorType::Gray16 => 2,
            ColorType::Rgba16 => 8,
            ColorType::Rgb16 => 6,
            ColorType::GrayAlpha16 => 4,
        }
    }

    /// Bits per channel: 8 or 16.
    pub fn channel_bits(self) -> u8 {
        match self {
            ColorType::Rgba8
            | ColorType::Rgb8
            | ColorType::Indexed8
            | ColorType::Gray8
            | ColorType::GrayAlpha8
            | ColorType::Cmyk8 => 8,
            ColorType::Rgba16 | ColorType::Rgb16 | ColorType::Gray16 | ColorType::GrayAlpha16 => 16,
        }
    }

    /// Channels per pixel in the packed layout.
    pub fn channels(self) -> usize {
        match self {
            ColorType::Rgba8 | ColorType::Rgba16 | ColorType::Cmyk8 => 4,
            ColorType::Rgb8 | ColorType::Rgb16 => 3,
            ColorType::GrayAlpha8 | ColorType::GrayAlpha16 => 2,
            ColorType::Indexed8 | ColorType::Gray8 | ColorType::Gray16 => 1,
        }
    }

    /// Whether pixels are indices into [`Surface::palette`].
    pub fn is_indexed(self) -> bool {
        matches!(self, ColorType::Indexed8)
    }

    /// Short label used in [`LossReport`] messages.
    pub fn label(self) -> &'static str {
        match self {
            ColorType::Rgba8 => "RGBA-8",
            ColorType::Rgb8 => "RGB-8",
            ColorType::Indexed8 => "indexed-8",
            ColorType::Gray8 => "gray-8",
            ColorType::GrayAlpha8 => "gray+alpha-8",
            ColorType::Rgba16 => "RGBA-16",
            ColorType::Rgb16 => "RGB-16",
            ColorType::Gray16 => "gray-16",
            ColorType::GrayAlpha16 => "gray+alpha-16",
            ColorType::Cmyk8 => "CMYK-8",
        }
    }
}

/// Colour space of a [`Surface`]'s pixel values.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ColorSpace {
    /// Device RGB / sRGB, the default for decoded RGB surfaces.
    Srgb,
    /// Device grayscale (luminance channels only).
    Gray,
    /// Device CMYK (cyan, magenta, yellow, black process inks).
    Cmyk,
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

/// An embedded ICC colour profile.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct IccProfile {
    /// Raw ICC profile bytes (starting with the 128-byte profile header).
    pub data: Vec<u8>,
    /// Optional profile name as carried by the source container.
    pub name: Option<String>,
}

impl IccProfile {
    /// A profile with no carried name.
    pub fn new(data: impl Into<Vec<u8>>) -> Self {
        Self {
            data: data.into(),
            name: None,
        }
    }

    /// A profile with a carried name.
    pub fn named(name: impl Into<String>, data: impl Into<Vec<u8>>) -> Self {
        Self {
            data: data.into(),
            name: Some(name.into()),
        }
    }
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
    /// An embedded ICC colour profile carried by the source container, if any.
    pub icc_profile: Option<IccProfile>,
}

impl Surface {
    fn packed(
        width: u32,
        height: u32,
        pixels: Vec<u8>,
        color_type: ColorType,
        color_space: ColorSpace,
        palette: Vec<PaletteEntry>,
    ) -> Result<Self, LossReport> {
        let stride = packed_stride(width, color_type)?;
        let expected = stride
            .checked_mul(height as usize)
            .ok_or_else(|| LossReport::single("surface pixel buffer size overflows"))?;
        if pixels.len() != expected {
            return Err(LossReport::single(format!(
                "{} surface of {width}x{height} expects {expected} bytes, got {}",
                color_type.label(),
                pixels.len()
            )));
        }
        Ok(Self {
            width,
            height,
            stride,
            pixels,
            palette,
            color_type,
            color_space,
            icc_profile: None,
        })
    }

    /// Build a tightly packed RGBA-8 surface.
    pub fn from_rgba8(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::Rgba8,
            ColorSpace::Srgb,
            Vec::new(),
        )
    }

    /// Build a tightly packed RGB-8 surface.
    pub fn from_rgb8(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::Rgb8,
            ColorSpace::Srgb,
            Vec::new(),
        )
    }

    /// Build a tightly packed indexed-8 surface with its palette.
    pub fn from_indexed8(
        width: u32,
        height: u32,
        pixels: Vec<u8>,
        palette: Vec<PaletteEntry>,
    ) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::Indexed8,
            ColorSpace::Srgb,
            palette,
        )
    }

    /// Build a tightly packed gray-8 surface.
    pub fn from_gray8(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::Gray8,
            ColorSpace::Gray,
            Vec::new(),
        )
    }

    /// Build a tightly packed gray+alpha-8 surface.
    pub fn from_gray_alpha8(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::GrayAlpha8,
            ColorSpace::Gray,
            Vec::new(),
        )
    }

    /// Build a tightly packed RGBA-16 surface (channels big-endian).
    pub fn from_rgba16(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::Rgba16,
            ColorSpace::Srgb,
            Vec::new(),
        )
    }

    /// Build a tightly packed RGB-16 surface (channels big-endian).
    pub fn from_rgb16(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::Rgb16,
            ColorSpace::Srgb,
            Vec::new(),
        )
    }

    /// Build a tightly packed gray-16 surface (channel big-endian).
    pub fn from_gray16(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::Gray16,
            ColorSpace::Gray,
            Vec::new(),
        )
    }

    /// Build a tightly packed gray+alpha-16 surface (channels big-endian).
    pub fn from_gray_alpha16(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::GrayAlpha16,
            ColorSpace::Gray,
            Vec::new(),
        )
    }

    /// Build a tightly packed CMYK-8 surface.
    pub fn from_cmyk8(width: u32, height: u32, pixels: Vec<u8>) -> Result<Self, LossReport> {
        Self::packed(
            width,
            height,
            pixels,
            ColorType::Cmyk8,
            ColorSpace::Cmyk,
            Vec::new(),
        )
    }

    /// Replace the colour space, keeping the pixel layout.
    pub fn with_color_space(mut self, color_space: ColorSpace) -> Self {
        self.color_space = color_space;
        self
    }

    /// Attach an embedded ICC colour profile.
    pub fn with_icc_profile(mut self, profile: IccProfile) -> Self {
        self.icc_profile = Some(profile);
        self
    }

    fn packed_pixels(&self, color_type: ColorType) -> Result<&[u8], LossReport> {
        if self.color_type != color_type {
            return Err(LossReport::single(format!(
                "surface colour type {:?} is not {}",
                self.color_type,
                color_type.label()
            )));
        }
        let expected_stride = packed_stride(self.width, color_type)?;
        if self.stride != expected_stride {
            return Err(LossReport::single(format!(
                "{} surface stride {} does not match row width {expected_stride}",
                color_type.label(),
                self.stride
            )));
        }
        let expected = self
            .stride
            .checked_mul(self.height as usize)
            .ok_or_else(|| LossReport::single("surface pixel buffer size overflows"))?;
        if self.pixels.len() != expected {
            return Err(LossReport::single(format!(
                "{} surface of {}x{} expects {expected} bytes, got {}",
                color_type.label(),
                self.width,
                self.height,
                self.pixels.len()
            )));
        }
        Ok(&self.pixels)
    }

    /// The tightly packed pixel bytes, if this surface has exactly
    /// `color_type`.
    pub fn pixels_as(&self, color_type: ColorType) -> Result<&[u8], LossReport> {
        self.packed_pixels(color_type)
    }

    /// The tightly packed RGBA-8 pixel bytes, if this surface is RGBA-8.
    pub fn rgba8_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::Rgba8)
    }

    /// The tightly packed RGB-8 pixel bytes, if this surface is RGB-8.
    pub fn rgb8_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::Rgb8)
    }

    /// The tightly packed index bytes, if this surface is indexed-8.
    pub fn indexed8_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::Indexed8)
    }

    /// The tightly packed gray-8 pixel bytes, if this surface is gray-8.
    pub fn gray8_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::Gray8)
    }

    /// The tightly packed gray+alpha-8 pixel bytes, if this surface is
    /// gray+alpha-8.
    pub fn gray_alpha8_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::GrayAlpha8)
    }

    /// The tightly packed RGBA-16 pixel bytes (big-endian), if this surface
    /// is RGBA-16.
    pub fn rgba16_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::Rgba16)
    }

    /// The tightly packed RGB-16 pixel bytes (big-endian), if this surface is
    /// RGB-16.
    pub fn rgb16_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::Rgb16)
    }

    /// The tightly packed gray-16 pixel bytes (big-endian), if this surface
    /// is gray-16.
    pub fn gray16_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::Gray16)
    }

    /// The tightly packed gray+alpha-16 pixel bytes (big-endian), if this
    /// surface is gray+alpha-16.
    pub fn gray_alpha16_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::GrayAlpha16)
    }

    /// The tightly packed CMYK-8 pixel bytes, if this surface is CMYK-8.
    pub fn cmyk8_pixels(&self) -> Result<&[u8], LossReport> {
        self.packed_pixels(ColorType::Cmyk8)
    }

    /// The pixel at `(x, y)` as RGBA-8 channels, if this surface is RGBA-8.
    pub fn rgba8_at(&self, x: u32, y: u32) -> Result<[u8; 4], LossReport> {
        let pixels = self.rgba8_pixels()?;
        let at = self.pixel_offset(x, y, 4)?;
        Ok([pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3]])
    }

    /// The pixel at `(x, y)` as RGBA-16 channels (big-endian in the buffer),
    /// if this surface is RGBA-16.
    pub fn rgba16_at(&self, x: u32, y: u32) -> Result<[u16; 4], LossReport> {
        let pixels = self.rgba16_pixels()?;
        let at = self.pixel_offset(x, y, 8)?;
        let mut out = [0u16; 4];
        for (channel, value) in out.iter_mut().enumerate() {
            let start = at + channel * 2;
            *value = u16::from_be_bytes([pixels[start], pixels[start + 1]]);
        }
        Ok(out)
    }

    fn pixel_offset(&self, x: u32, y: u32, bytes_per_pixel: usize) -> Result<usize, LossReport> {
        if x >= self.width || y >= self.height {
            return Err(LossReport::single(format!(
                "pixel ({x}, {y}) out of bounds for {}x{} surface",
                self.width, self.height
            )));
        }
        Ok(y as usize * self.stride + x as usize * bytes_per_pixel)
    }
}

fn packed_stride(width: u32, color_type: ColorType) -> Result<usize, LossReport> {
    let width = usize::try_from(width)
        .map_err(|_| LossReport::single("surface width does not fit usize"))?;
    width
        .checked_mul(color_type.bytes_per_pixel())
        .ok_or_else(|| LossReport::single("surface row stride overflows"))
}

/// The display delay of a [`Frame`], as an exact rational number of seconds.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FrameDelay {
    /// Numerator of the delay fraction, in seconds.
    pub numerator: u32,
    /// Denominator of the delay fraction. A zero denominator is normalized
    /// to one.
    pub denominator: u32,
}

impl FrameDelay {
    /// No delay.
    pub const ZERO: FrameDelay = FrameDelay {
        numerator: 0,
        denominator: 1,
    };

    /// A delay of `numerator / denominator` seconds. A zero denominator is
    /// normalized to one.
    pub const fn new(numerator: u32, denominator: u32) -> Self {
        Self {
            numerator,
            denominator: if denominator == 0 { 1 } else { denominator },
        }
    }

    /// The delay in seconds.
    pub fn as_seconds(self) -> f64 {
        f64::from(self.numerator) / f64::from(self.denominator)
    }

    /// Whether the delay is zero.
    pub fn is_zero(self) -> bool {
        self.numerator == 0
    }
}

/// How the canvas is treated after a frame has been displayed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DisposeOp {
    /// Leave the frame's pixels on the canvas.
    Keep,
    /// Clear the frame's rectangle to transparent black before the next frame.
    Background,
    /// Restore the canvas to its state before the frame was drawn.
    Previous,
}

/// How a frame's pixels are combined with the canvas.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BlendOp {
    /// Replace the canvas pixels with the frame's pixels.
    Source,
    /// Composite the frame over the canvas (source-over).
    Over,
}

/// How often a multi-frame sequence plays.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LoopCount {
    /// Play the sequence the given number of times (`Times(1)` plays once).
    Times(u32),
    /// Repeat the sequence indefinitely.
    Forever,
}

/// One frame of a multi-frame raster.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Frame {
    /// The frame's decoded pixels.
    pub surface: Surface,
    /// Canvas position of the frame's top-left corner, in pixels.
    pub x: u32,
    /// Canvas position of the frame's top-left corner, in pixels.
    pub y: u32,
    /// Display delay after this frame.
    pub delay: FrameDelay,
    /// How the canvas is treated after this frame is displayed.
    pub dispose: DisposeOp,
    /// How this frame's pixels are combined with the canvas.
    pub blend: BlendOp,
}

impl Frame {
    /// A full-canvas frame at the origin with no delay, keeping its pixels
    /// and replacing the canvas (`BlendOp::Source`).
    pub fn new(surface: Surface) -> Self {
        Self {
            surface,
            x: 0,
            y: 0,
            delay: FrameDelay::ZERO,
            dispose: DisposeOp::Keep,
            blend: BlendOp::Source,
        }
    }

    /// Place the frame's top-left corner at `(x, y)` on the canvas.
    pub fn with_offset(mut self, x: u32, y: u32) -> Self {
        self.x = x;
        self.y = y;
        self
    }

    /// Set the display delay after this frame.
    pub fn with_delay(mut self, delay: FrameDelay) -> Self {
        self.delay = delay;
        self
    }

    /// Set how the canvas is treated after this frame is displayed.
    pub fn with_dispose(mut self, dispose: DisposeOp) -> Self {
        self.dispose = dispose;
        self
    }

    /// Set how this frame's pixels are combined with the canvas.
    pub fn with_blend(mut self, blend: BlendOp) -> Self {
        self.blend = blend;
        self
    }
}

/// A format-free multi-frame raster: an ordered run of [`Frame`]s composited
/// onto a shared canvas.
///
/// Containers that animate rasters differ in their chunk vocabulary but
/// agree on these framing facts: frame pixels, canvas placement, display
/// delay, disposal, blend, loop policy, and optional still image. The model
/// carries only those facts; format projections map their container
/// vocabulary onto them.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Animation {
    /// Canvas width in pixels.
    pub width: u32,
    /// Canvas height in pixels.
    pub height: u32,
    /// The frames in display order.
    pub frames: Vec<Frame>,
    /// How often the sequence plays.
    pub loop_count: LoopCount,
    /// The colour space shared by the frames.
    pub color_space: ColorSpace,
    /// An embedded ICC colour profile shared by the frames, if any.
    pub icc_profile: Option<IccProfile>,
    /// A still image for decoders that do not play the sequence, when the
    /// container carries one distinct from the frames.
    pub poster: Option<Surface>,
}

impl Animation {
    /// An empty animation over a `width` x `height` canvas that plays once.
    pub fn new(width: u32, height: u32) -> Self {
        Self {
            width,
            height,
            frames: Vec::new(),
            loop_count: LoopCount::Times(1),
            color_space: ColorSpace::Srgb,
            icc_profile: None,
            poster: None,
        }
    }

    /// Append a frame.
    pub fn push_frame(&mut self, frame: Frame) {
        self.frames.push(frame);
    }

    /// The number of frames.
    pub fn frame_count(&self) -> usize {
        self.frames.len()
    }

    /// Set how often the sequence plays.
    pub fn with_loop_count(mut self, loop_count: LoopCount) -> Self {
        self.loop_count = loop_count;
        self
    }

    /// Append a frame (builder form).
    pub fn with_frame(mut self, frame: Frame) -> Self {
        self.frames.push(frame);
        self
    }

    /// Set the colour space shared by the frames.
    pub fn with_color_space(mut self, color_space: ColorSpace) -> Self {
        self.color_space = color_space;
        self
    }

    /// Attach an ICC colour profile shared by the frames.
    pub fn with_icc_profile(mut self, profile: IccProfile) -> Self {
        self.icc_profile = Some(profile);
        self
    }

    /// Set the still image for decoders that do not play the sequence.
    pub fn with_poster(mut self, poster: Surface) -> Self {
        self.poster = Some(poster);
        self
    }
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

/// Project a format model into the raster super-model while preserving the
/// format's native channel layout (bit depth, colour type, palette).
pub trait ToNativeSurface {
    fn to_native_surface(&self) -> Result<Surface, LossReport>;
}

/// Project a format model's multi-frame framing into the raster super-model.
///
/// `Ok(None)` reports a single-frame source; a malformed or undecodable
/// multi-frame source returns a non-empty loss report.
pub trait ToAnimation {
    fn to_animation(&self) -> Result<Option<Animation>, LossReport>;
}

#[cfg(test)]
mod tests {
    use super::{
        Animation, BlendOp, ColorSpace, ColorType, DisposeOp, Frame, FrameDelay, FromSurface,
        IccProfile, LoopCount, LossReport, PaletteEntry, Surface, ToSurface,
    };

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

    #[test]
    fn sixteen_bit_surfaces_validate_and_read_big_endian() {
        let pixels = vec![
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16,
            0x17, 0x18,
        ];
        let surface = Surface::from_rgba16(2, 1, pixels.clone()).expect("surface");
        assert_eq!(surface.color_type, ColorType::Rgba16);
        assert_eq!(surface.color_space, ColorSpace::Srgb);
        assert_eq!(surface.stride, 16);
        assert_eq!(surface.rgba16_pixels().expect("rgba16"), pixels.as_slice());
        assert_eq!(
            surface.rgba16_at(0, 0).expect("pixel"),
            [0x0102, 0x0304, 0x0506, 0x0708]
        );
        assert_eq!(
            surface.rgba16_at(1, 0).expect("pixel"),
            [0x1112, 0x1314, 0x1516, 0x1718]
        );
        assert!(surface.rgba8_pixels().is_err());
        assert!(surface.rgba16_at(2, 0).is_err());
        let error = Surface::from_rgba16(2, 1, vec![0; 8]).expect_err("short buffer rejected");
        assert!(error.to_string().contains("RGBA-16"));
        assert!(error.to_string().contains("expects 16 bytes"));
    }

    #[test]
    fn colour_layouts_round_trip_through_their_accessors() {
        let rgb8 = Surface::from_rgb8(1, 1, vec![1, 2, 3]).expect("rgb8");
        assert_eq!(rgb8.color_type, ColorType::Rgb8);
        assert_eq!(rgb8.stride, 3);
        assert_eq!(rgb8.rgb8_pixels().expect("rgb8"), [1, 2, 3].as_slice());

        let rgb16 = Surface::from_rgb16(1, 1, vec![0, 1, 2, 3, 4, 5]).expect("rgb16");
        assert_eq!(rgb16.color_type, ColorType::Rgb16);
        assert_eq!(rgb16.stride, 6);
        assert_eq!(
            rgb16.rgb16_pixels().expect("rgb16"),
            [0, 1, 2, 3, 4, 5].as_slice()
        );

        let gray8 = Surface::from_gray8(2, 1, vec![7, 9]).expect("gray8");
        assert_eq!(gray8.color_space, ColorSpace::Gray);
        assert_eq!(gray8.gray8_pixels().expect("gray8"), [7, 9].as_slice());

        let gray16 = Surface::from_gray16(2, 1, vec![0x12, 0x34, 0x56, 0x78]).expect("gray16");
        assert_eq!(gray16.color_type, ColorType::Gray16);
        assert_eq!(gray16.color_space, ColorSpace::Gray);
        assert_eq!(gray16.stride, 4);
        assert_eq!(
            gray16.gray16_pixels().expect("gray16"),
            [0x12, 0x34, 0x56, 0x78].as_slice()
        );

        let gray_alpha8 = Surface::from_gray_alpha8(1, 1, vec![7, 9]).expect("gray alpha 8");
        assert_eq!(gray_alpha8.color_space, ColorSpace::Gray);
        assert_eq!(
            gray_alpha8.gray_alpha8_pixels().expect("gray alpha 8"),
            [7, 9].as_slice()
        );

        let gray_alpha16 =
            Surface::from_gray_alpha16(1, 1, vec![0, 1, 2, 3]).expect("gray alpha 16");
        assert_eq!(gray_alpha16.color_type, ColorType::GrayAlpha16);
        assert_eq!(gray_alpha16.stride, 4);
        assert_eq!(
            gray_alpha16.gray_alpha16_pixels().expect("gray alpha 16"),
            [0, 1, 2, 3].as_slice()
        );

        let palette = vec![
            PaletteEntry {
                red: 1,
                green: 2,
                blue: 3,
                alpha: 255,
            },
            PaletteEntry {
                red: 4,
                green: 5,
                blue: 6,
                alpha: 128,
            },
        ];
        let indexed = Surface::from_indexed8(2, 1, vec![0, 1], palette.clone()).expect("indexed");
        assert_eq!(indexed.color_type, ColorType::Indexed8);
        assert_eq!(indexed.palette, palette);
        assert_eq!(
            indexed.indexed8_pixels().expect("indexed"),
            [0, 1].as_slice()
        );
        assert_eq!(indexed.palette.len(), 2);

        let cmyk = Surface::from_cmyk8(1, 1, vec![1, 2, 3, 4]).expect("cmyk");
        assert_eq!(cmyk.color_type, ColorType::Cmyk8);
        assert_eq!(cmyk.color_space, ColorSpace::Cmyk);
        assert_eq!(cmyk.cmyk8_pixels().expect("cmyk"), [1, 2, 3, 4].as_slice());
        assert!(cmyk.rgba8_pixels().is_err());
        assert_eq!(indexed.pixels_as(ColorType::Indexed8), Ok(&b"\x00\x01"[..]));
    }

    #[test]
    fn color_types_report_their_geometry() {
        let cases = [
            (ColorType::Rgba8, 4, 4, 8),
            (ColorType::Rgb8, 3, 3, 8),
            (ColorType::Indexed8, 1, 1, 8),
            (ColorType::Gray8, 1, 1, 8),
            (ColorType::GrayAlpha8, 2, 2, 8),
            (ColorType::Rgba16, 8, 4, 16),
            (ColorType::Rgb16, 6, 3, 16),
            (ColorType::Gray16, 2, 1, 16),
            (ColorType::GrayAlpha16, 4, 2, 16),
            (ColorType::Cmyk8, 4, 4, 8),
        ];
        for (color_type, bytes, channels, bits) in cases {
            assert_eq!(color_type.bytes_per_pixel(), bytes);
            assert_eq!(color_type.channels(), channels);
            assert_eq!(color_type.channel_bits(), bits);
            assert_eq!(color_type.is_indexed(), color_type == ColorType::Indexed8);
            assert!(!color_type.label().is_empty());
        }
    }

    #[test]
    fn rgba8_pixel_accessor_checks_bounds_and_layout() {
        let surface = Surface::from_rgba8(2, 1, vec![1, 2, 3, 4, 5, 6, 7, 8]).expect("surface");
        assert_eq!(surface.rgba8_at(0, 0).expect("pixel"), [1, 2, 3, 4]);
        assert_eq!(surface.rgba8_at(1, 0).expect("pixel"), [5, 6, 7, 8]);
        let error = surface.rgba8_at(1, 1).expect_err("out of bounds");
        assert!(error.to_string().contains("out of bounds"));
        let error = surface.pixels_as(ColorType::Gray8).expect_err("wrong type");
        assert!(error.to_string().contains("gray-8"));
    }

    #[test]
    fn colour_space_and_icc_profile_attach_to_a_surface() {
        let profile = IccProfile::named("sRGB IEC61966-2.1", vec![0xde, 0xad]);
        let surface = Surface::from_gray16(1, 1, vec![0, 1])
            .expect("surface")
            .with_color_space(ColorSpace::Unspecified)
            .with_icc_profile(profile.clone());
        assert_eq!(surface.color_space, ColorSpace::Unspecified);
        assert_eq!(surface.icc_profile, Some(profile));
        assert_eq!(IccProfile::new(vec![1, 2]).name, None);
    }

    #[test]
    fn frames_and_animations_carry_framing_facts() {
        let surface = Surface::from_rgba8(1, 1, vec![1, 2, 3, 4]).expect("surface");
        let frame = Frame::new(surface.clone())
            .with_offset(2, 3)
            .with_delay(FrameDelay::new(3, 100))
            .with_dispose(DisposeOp::Background)
            .with_blend(BlendOp::Over);
        assert_eq!(frame.x, 2);
        assert_eq!(frame.y, 3);
        assert_eq!(
            frame.delay,
            FrameDelay {
                numerator: 3,
                denominator: 100
            }
        );
        assert!((frame.delay.as_seconds() - 0.03).abs() < 1e-12);
        assert!(!frame.delay.is_zero());
        assert_eq!(frame.dispose, DisposeOp::Background);
        assert_eq!(frame.blend, BlendOp::Over);

        let default_frame = Frame::new(surface);
        assert_eq!(default_frame.x, 0);
        assert_eq!(default_frame.y, 0);
        assert_eq!(default_frame.delay, FrameDelay::ZERO);
        assert_eq!(default_frame.dispose, DisposeOp::Keep);
        assert_eq!(default_frame.blend, BlendOp::Source);
        assert!(default_frame.delay.is_zero());

        let mut animation = Animation::new(4, 5)
            .with_frame(default_frame)
            .with_loop_count(LoopCount::Forever);
        animation.push_frame(frame);
        assert_eq!(animation.frame_count(), 2);
        assert_eq!((animation.width, animation.height), (4, 5));
        assert_eq!(animation.loop_count, LoopCount::Forever);
        assert_eq!(animation.color_space, ColorSpace::Srgb);
        assert_eq!(animation.poster, None);
        assert_eq!(animation.icc_profile, None);
        assert_eq!(Animation::new(1, 1).loop_count, LoopCount::Times(1));
        assert_eq!(
            FrameDelay::new(1, 0),
            FrameDelay {
                numerator: 1,
                denominator: 1
            }
        );
        let poster = Surface::from_gray8(1, 1, vec![9]).expect("poster");
        let profiled = Animation::new(1, 1)
            .with_color_space(ColorSpace::Gray)
            .with_icc_profile(IccProfile::new(vec![7]))
            .with_poster(poster.clone());
        assert_eq!(profiled.color_space, ColorSpace::Gray);
        assert_eq!(profiled.icc_profile, Some(IccProfile::new(vec![7])));
        assert_eq!(profiled.poster, Some(poster));
    }
}
