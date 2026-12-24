//! The pixel surface: decoding of the IDAT stream. Supports every
//! color type (0/2/3/4/6) at its legal bit depths, with or without Adam7
//! interlacing, plus tRNS alpha.
//!
//! Two projections live here: [`surface`] decodes to the tightly packed
//! RGBA-8 surface the original pipeline consumes, and [`native_surface`]
//! decodes into the `eikopixel` super-model preserving the stream's native
//! channel layout (indexed palettes and 16-bit channels included).
use crate::zlib::zlib_decompress;
use crate::{Error, Ihdr, Png};
use eikopixel::{ColorType, PaletteEntry};

/// A decoded image: row-major RGBA-8 pixels.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Surface {
    pub width: u32,
    pub height: u32,
    /// `width * height * 4` bytes.
    pub rgba: Vec<u8>,
}

const ADAM7_X_START: [usize; 7] = [0, 4, 0, 2, 0, 1, 0];
const ADAM7_Y_START: [usize; 7] = [0, 0, 4, 0, 2, 0, 1];
const ADAM7_X_STEP: [usize; 7] = [8, 8, 4, 4, 2, 2, 1];
const ADAM7_Y_STEP: [usize; 7] = [8, 8, 8, 4, 4, 2, 2];

fn pass_extent(start: usize, step: usize, extent: usize) -> usize {
    if extent > start {
        (extent - start).div_ceil(step)
    } else {
        0
    }
}

fn row_bytes(pixels: usize, pixel_depth: usize) -> usize {
    pixels
        .checked_mul(pixel_depth)
        .map(|n| n.div_ceil(8))
        .unwrap_or(usize::MAX)
}

/// Walk the unfiltered scanlines of a compressed pixel stream.
///
/// `visit` receives the pass index, the row index within the pass, the
/// unfiltered row bytes, and the pass row's pixel count.
fn decode_rows(
    layout: &Ihdr,
    raw: &[u8],
    mut visit: impl FnMut(usize, usize, &[u8], usize) -> Result<(), Error>,
) -> Result<(), Error> {
    let channels = channels_for(layout.color_type);
    let pixel_depth = usize::from(layout.bit_depth) * channels;
    let width = layout.width as usize;
    let height = layout.height as usize;
    let interlaced = layout.interlace_method == 1;
    let passes = if interlaced { 7 } else { 1 };
    let mut cursor = 0usize;
    for pass in 0..passes {
        let pw = if interlaced {
            pass_extent(ADAM7_X_START[pass], ADAM7_X_STEP[pass], width)
        } else {
            width
        };
        let ph = if interlaced {
            pass_extent(ADAM7_Y_START[pass], ADAM7_Y_STEP[pass], height)
        } else {
            height
        };
        if pw == 0 || ph == 0 {
            continue;
        }
        let rb = row_bytes(pw, pixel_depth);
        let mut prev = vec![0u8; rb];
        for py in 0..ph {
            let filter = *raw.get(cursor).ok_or(Error::Zlib("missing filter byte"))?;
            let row = raw
                .get(cursor + 1..cursor + 1 + rb)
                .ok_or(Error::Zlib("truncated scanline"))?;
            cursor += 1 + rb;
            let mut unfiltered = vec![0u8; rb];
            unfilter_row(filter, row, &prev, &mut unfiltered, pixel_depth)?;
            prev = unfiltered.clone();
            visit(pass, py, &unfiltered, pw)?;
        }
    }
    if cursor != raw.len() {
        return Err(Error::Zlib("trailing bytes after final scanline"));
    }
    Ok(())
}

/// The canvas position of the pixel at `(px, py)` within `pass`.
fn pixel_xy(layout: &Ihdr, pass: usize, px: usize, py: usize) -> (usize, usize) {
    if layout.interlace_method == 1 {
        (
            ADAM7_X_START[pass] + px * ADAM7_X_STEP[pass],
            ADAM7_Y_START[pass] + py * ADAM7_Y_STEP[pass],
        )
    } else {
        (px, py)
    }
}

fn channels_for(color_type: u8) -> usize {
    match color_type {
        0 | 3 => 1,
        2 => 3,
        4 => 2,
        _ => 4,
    }
}

fn unfilter_row(
    filter: u8,
    row: &[u8],
    prev: &[u8],
    out: &mut [u8],
    pixel_depth: usize,
) -> Result<(), Error> {
    let bpp = pixel_depth.div_ceil(8).max(1);
    for i in 0..out.len() {
        let x = row[i];
        let a = if i >= bpp { out[i - bpp] } else { 0 };
        let b = prev[i];
        let c = if i >= bpp { prev[i - bpp] } else { 0 };
        out[i] = match filter {
            0 => x,
            1 => a.wrapping_add(x),
            2 => b.wrapping_add(x),
            3 => ((usize::from(a) + usize::from(b)) / 2).wrapping_add(usize::from(x)) as u8,
            4 => paeth(a, b, c).wrapping_add(x),
            _ => return Err(Error::Zlib("unknown filter type")),
        };
    }
    Ok(())
}

fn paeth(a: u8, b: u8, c: u8) -> u8 {
    let p = i16::from(a) + i16::from(b) - i16::from(c);
    let pa = p.abs_diff(i16::from(a));
    let pb = p.abs_diff(i16::from(b));
    let pc = p.abs_diff(i16::from(c));
    if pa <= pb && pa <= pc {
        a
    } else if pb <= pc {
        b
    } else {
        c
    }
}

/// Read raw sample `channel` of pixel `px` from an unfiltered scanline row.
///
/// The value is right-aligned to the sample width: 16-bit samples keep the
/// two stream bytes (big-endian), 8-bit samples are the byte value, and
/// sub-byte samples (indexed or low-depth) are the unpacked bits.
fn raw_channel(
    row: &[u8],
    px: usize,
    channels: usize,
    depth: usize,
    channel: usize,
) -> Result<u16, Error> {
    let bit = (px * channels + channel) * depth;
    let byte_index = bit / 8;
    if depth == 16 {
        let hi = *row
            .get(byte_index)
            .ok_or(Error::Zlib("scanline too short"))?;
        let lo = *row
            .get(byte_index + 1)
            .ok_or(Error::Zlib("scanline too short"))?;
        Ok(u16::from(hi) << 8 | u16::from(lo))
    } else {
        let byte = *row
            .get(byte_index)
            .ok_or(Error::Zlib("scanline too short"))?;
        let shift = 8 - depth - (bit % 8);
        let mask = (1u16 << depth) - 1;
        Ok(u16::from(byte >> shift) & mask)
    }
}

/// Write one pixel's channel values at byte offset `at`; 16-bit channels
/// are written big-endian.
fn put_channels(pixels: &mut [u8], at: usize, depth: u8, channels: &[u16]) {
    if depth == 16 {
        for (index, value) in channels.iter().enumerate() {
            let bytes = value.to_be_bytes();
            let start = at + index * 2;
            pixels[start..start + 2].copy_from_slice(&bytes);
        }
    } else {
        for (index, value) in channels.iter().enumerate() {
            pixels[at + index] = *value as u8;
        }
    }
}

/// Decode the model's pixels to an RGBA-8 [`Surface`].
pub fn surface(png: &Png) -> Result<Surface, Error> {
    let layout = &png.ihdr;
    let width = layout.width as usize;
    let height = layout.height as usize;
    let pixel_depth = usize::from(layout.bit_depth) * channels_for(layout.color_type);
    let mut rgba = vec![
        0u8;
        width
            .checked_mul(height)
            .and_then(|n| n.checked_mul(4))
            .ok_or(Error::ZlibOverflow)?
    ];
    let raw = zlib_decompress(&png.idat())?;
    decode_rows(layout, &raw, |pass, py, row, pw| {
        for px in 0..pw {
            let (r, g, b, a) = sample(row, px, pixel_depth, layout, png)?;
            let (x, y) = pixel_xy(layout, pass, px, py);
            let at = (y * width + x) * 4;
            rgba[at..at + 4].copy_from_slice(&[r, g, b, a]);
        }
        Ok(())
    })?;
    Ok(Surface {
        width: layout.width,
        height: layout.height,
        rgba,
    })
}

/// Decode the model's pixels into the `eikopixel` super-model, preserving
/// the stream's native channel layout.
///
/// The mapping is:
///
/// * colour types 0 (grey), 2 (RGB), 4 (grey+alpha), and 6 (RGBA) at 8 or 16
///   bits decode to the matching 8-bit or 16-bit surface layout; a tRNS
///   colour key folds into an alpha channel (for example `Rgb8` with a key
///   becomes `Rgba8` with 0 / 255 alpha, `Gray16` with a key becomes
///   `GrayAlpha16` with 0 / 65535 alpha);
/// * colour type 3 (indexed) at 1, 2, 4, or 8 bits decodes to `Indexed8`
///   with the PLTE palette (tRNS palette alpha folded into
///   [`PaletteEntry`]);
/// * sub-byte greyscale (colour type 0 at 1, 2, or 4 bits) has no packed
///   surface layout and is reported as a format error — decode it through
///   [`surface`] to scale it into RGBA-8 instead.
///
/// 16-bit samples keep the stream's big-endian byte order.
pub fn native_surface(png: &Png) -> Result<eikopixel::Surface, Error> {
    decode_native(png, &png.ihdr, &png.idat())
}

/// Decode a pixel stream with `layout`'s geometry into the native
/// `eikopixel` surface layout. The frame layout shares the stream's colour
/// type and bit depth but supplies its own width and height.
pub(crate) fn decode_native(
    png: &Png,
    layout: &Ihdr,
    compressed: &[u8],
) -> Result<eikopixel::Surface, Error> {
    let depth = layout.bit_depth;
    let color_type = layout.color_type;
    let width = layout.width as usize;
    let height = layout.height as usize;

    let key = color_key(png, color_type)?;
    let target = match (color_type, depth) {
        (6, 8) => ColorType::Rgba8,
        (6, 16) => ColorType::Rgba16,
        (2, 8) if key.is_some() => ColorType::Rgba8,
        (2, 8) => ColorType::Rgb8,
        (2, 16) if key.is_some() => ColorType::Rgba16,
        (2, 16) => ColorType::Rgb16,
        (0, 8) if key.is_some() => ColorType::GrayAlpha8,
        (0, 8) => ColorType::Gray8,
        (0, 16) if key.is_some() => ColorType::GrayAlpha16,
        (0, 16) => ColorType::Gray16,
        (4, 8) => ColorType::GrayAlpha8,
        (4, 16) => ColorType::GrayAlpha16,
        (3, 1 | 2 | 4 | 8) => ColorType::Indexed8,
        (0, 1 | 2 | 4) => {
            return Err(Error::Format(
                "sub-byte greyscale has no packed surface layout",
            ))
        }
        _ => return Err(Error::Format("unsupported colour type and bit depth")),
    };

    let palette = if target == ColorType::Indexed8 {
        indexed_palette(png)?
    } else {
        Vec::new()
    };

    let channels = channels_for(color_type);
    let bytes_per_pixel = target.bytes_per_pixel();
    let mut pixels = vec![
        0u8;
        width
            .checked_mul(height)
            .and_then(|n| n.checked_mul(bytes_per_pixel))
            .ok_or(Error::ZlibOverflow)?
    ];
    let raw = zlib_decompress(compressed)?;
    let max_alpha: u16 = if depth == 16 { 0xffff } else { 0xff };
    decode_rows(layout, &raw, |pass, py, row, pw| {
        for px in 0..pw {
            let channel = |index: usize| -> Result<u16, Error> {
                raw_channel(row, px, channels, usize::from(depth), index)
            };
            let (x, y) = pixel_xy(layout, pass, px, py);
            let at = (y * width + x) * bytes_per_pixel;
            match color_type {
                0 => {
                    let grey = channel(0)?;
                    match &key {
                        Some(ColorKey::Gray(key)) => {
                            let alpha = if grey == *key { 0 } else { max_alpha };
                            put_channels(&mut pixels, at, depth, &[grey, alpha]);
                        }
                        _ => put_channels(&mut pixels, at, depth, &[grey]),
                    }
                }
                2 => {
                    let red = channel(0)?;
                    let green = channel(1)?;
                    let blue = channel(2)?;
                    match &key {
                        Some(ColorKey::Rgb(kr, kg, kb)) => {
                            let alpha = if red == *kr && green == *kg && blue == *kb {
                                0
                            } else {
                                max_alpha
                            };
                            put_channels(&mut pixels, at, depth, &[red, green, blue, alpha]);
                        }
                        _ => put_channels(&mut pixels, at, depth, &[red, green, blue]),
                    }
                }
                3 => {
                    let index = usize::from(channel(0)?);
                    if index >= palette.len() {
                        return Err(Error::Format("palette index out of range"));
                    }
                    pixels[at] = index as u8;
                }
                4 => {
                    let grey = channel(0)?;
                    let alpha = channel(1)?;
                    put_channels(&mut pixels, at, depth, &[grey, alpha]);
                }
                _ => {
                    let red = channel(0)?;
                    let green = channel(1)?;
                    let blue = channel(2)?;
                    let alpha = channel(3)?;
                    put_channels(&mut pixels, at, depth, &[red, green, blue, alpha]);
                }
            }
        }
        Ok(())
    })?;

    let surface = match target {
        ColorType::Rgba8 => eikopixel::Surface::from_rgba8(layout.width, layout.height, pixels),
        ColorType::Rgb8 => eikopixel::Surface::from_rgb8(layout.width, layout.height, pixels),
        ColorType::Indexed8 => {
            eikopixel::Surface::from_indexed8(layout.width, layout.height, pixels, palette)
        }
        ColorType::Gray8 => eikopixel::Surface::from_gray8(layout.width, layout.height, pixels),
        ColorType::GrayAlpha8 => {
            eikopixel::Surface::from_gray_alpha8(layout.width, layout.height, pixels)
        }
        ColorType::Rgba16 => eikopixel::Surface::from_rgba16(layout.width, layout.height, pixels),
        ColorType::Rgb16 => eikopixel::Surface::from_rgb16(layout.width, layout.height, pixels),
        ColorType::Gray16 => eikopixel::Surface::from_gray16(layout.width, layout.height, pixels),
        ColorType::GrayAlpha16 => {
            eikopixel::Surface::from_gray_alpha16(layout.width, layout.height, pixels)
        }
        ColorType::Cmyk8 => return Err(Error::Format("unsupported colour type and bit depth")),
    };
    surface.map_err(|_| Error::Format("native surface layout overflow"))
}

/// The palette carried by a PLTE chunk, with tRNS alpha folded in.
fn indexed_palette(png: &Png) -> Result<Vec<PaletteEntry>, Error> {
    let plte = png
        .chunks
        .iter()
        .find(|chunk| chunk.kind == *b"PLTE")
        .ok_or(Error::Format("palette color type without PLTE"))?;
    let trns = png.chunks.iter().find(|chunk| chunk.kind == *b"tRNS");
    let mut palette = Vec::with_capacity(plte.data.len() / 3);
    for (index, rgb) in plte.data.chunks_exact(3).enumerate() {
        palette.push(PaletteEntry {
            red: rgb[0],
            green: rgb[1],
            blue: rgb[2],
            alpha: trns.and_then(|t| t.data.get(index).copied()).unwrap_or(255),
        });
    }
    Ok(palette)
}

/// The tRNS colour key for colour types 0 and 2, read at full sample width
/// (each component is a two-byte big-endian value in every bit depth).
enum ColorKey {
    Gray(u16),
    Rgb(u16, u16, u16),
}

fn color_key(png: &Png, color_type: u8) -> Result<Option<ColorKey>, Error> {
    let Some(trns) = png.chunks.iter().find(|chunk| chunk.kind == *b"tRNS") else {
        return Ok(None);
    };
    let read = |at: usize| -> Option<u16> {
        Some(u16::from_be_bytes([
            *trns.data.get(at)?,
            *trns.data.get(at + 1)?,
        ]))
    };
    match color_type {
        0 => {
            let grey = read(0).ok_or(Error::Format("tRNS chunk too short"))?;
            Ok(Some(ColorKey::Gray(grey)))
        }
        2 => {
            let red = read(0).ok_or(Error::Format("tRNS chunk too short"))?;
            let green = read(2).ok_or(Error::Format("tRNS chunk too short"))?;
            let blue = read(4).ok_or(Error::Format("tRNS chunk too short"))?;
            Ok(Some(ColorKey::Rgb(red, green, blue)))
        }
        _ => Ok(None),
    }
}

fn sample(
    row: &[u8],
    x: usize,
    pixel_depth: usize,
    ihdr: &Ihdr,
    png: &Png,
) -> Result<(u8, u8, u8, u8), Error> {
    let depth = usize::from(ihdr.bit_depth);
    let channels = pixel_depth / depth;
    let get = |index: usize| -> Result<u64, Error> {
        raw_channel(row, x, channels, depth, index).map(u64::from)
    };
    // 8-bit rendering of a raw sample: 16-bit truncates to the high byte,
    // sub-byte depths scale across the full range (per the PNG spec), 8-bit
    // passes through.
    let to8 = |v: u64| -> u8 {
        match depth {
            16 => (v >> 8) as u8,
            8 => v as u8,
            _ => ((v * 255) / ((1 << depth) - 1)) as u8,
        }
    };
    match ihdr.color_type {
        0 => {
            let g = get(0)?;
            let alpha = match trns_sample(png) {
                Some(key) if g == key => 0,
                _ => 255,
            };
            let v = to8(g);
            Ok((v, v, v, alpha))
        }
        2 => {
            let r = get(0)?;
            let g = get(1)?;
            let b = get(2)?;
            let alpha = match trns_sample(png) {
                Some(key) if r == key => 0,
                _ => 255,
            };
            Ok((to8(r), to8(g), to8(b), alpha))
        }
        3 => {
            let index = get(0)? as usize;
            let plte = png
                .chunks
                .iter()
                .find(|c| &c.kind == b"PLTE")
                .ok_or(Error::Format("palette color type without PLTE"))?;
            let entry = index * 3;
            let r = *plte
                .data
                .get(entry)
                .ok_or(Error::Format("palette index out of range"))?;
            let g = *plte
                .data
                .get(entry + 1)
                .ok_or(Error::Format("palette index out of range"))?;
            let b = *plte
                .data
                .get(entry + 2)
                .ok_or(Error::Format("palette index out of range"))?;
            let a = match png.chunks.iter().find(|c| &c.kind == b"tRNS") {
                Some(trns) => trns.data.get(index).copied().unwrap_or(255),
                None => 255,
            };
            Ok((r, g, b, a))
        }
        4 => {
            let g = get(0)?;
            let a = get(1)?;
            let v = to8(g);
            Ok((v, v, v, to8(a)))
        }
        _ => {
            let r = get(0)?;
            let g = get(1)?;
            let b = get(2)?;
            let a = get(3)?;
            Ok((to8(r), to8(g), to8(b), to8(a)))
        }
    }
}

/// The tRNS key sample for color types 0 and 2, always stored as a 16-bit
/// big-endian value regardless of the image bit depth.
fn trns_sample(png: &Png) -> Option<u64> {
    let trns = png.chunks.iter().find(|c| &c.kind == b"tRNS")?;
    let hi = *trns.data.first()?;
    let lo = *trns.data.get(1).unwrap_or(&0);
    Some(u64::from(u16::from_be_bytes([hi, lo])))
}

#[cfg(test)]
mod tests {
    use super::{decode_native, native_surface, surface};
    use crate::zlib::zlib_compress;
    use crate::{encode_rgba8, Chunk, Ihdr, Png};
    use eikopixel::{ColorSpace, ColorType, PaletteEntry};

    fn ihdr(width: u32, height: u32, bit_depth: u8, color_type: u8, interlace: u8) -> Ihdr {
        Ihdr {
            width,
            height,
            bit_depth,
            color_type,
            compression_method: 0,
            filter_method: 0,
            interlace_method: interlace,
        }
    }

    fn scanlines(raw: &[u8], row_length: usize) -> Vec<u8> {
        let mut out = Vec::new();
        for row in raw.chunks_exact(row_length) {
            out.push(0);
            out.extend_from_slice(row);
        }
        out
    }

    fn png(header: Ihdr, extra: Vec<Chunk>, scanlines: &[u8]) -> Png {
        let compressed = zlib_compress(scanlines, 6, 15).expect("compress scanlines");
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

    #[test]
    fn decode_matches_encode() {
        let mut rgba = Vec::new();
        for y in 0..9u8 {
            for x in 0..13u8 {
                rgba.extend_from_slice(&[x.wrapping_mul(17), y.wrapping_mul(23), x ^ y, 255 - x]);
            }
        }
        let encoded = encode_rgba8(13, 9, &rgba).expect("encode");
        let model = Png::decode(&encoded).expect("decode");
        let decoded = surface(&model).expect("surface");
        assert_eq!(decoded.rgba, rgba);
    }

    #[test]
    fn native_surface_keeps_16_bit_rgba_channels() {
        let pixels = vec![
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16,
            0x17, 0x18,
        ];
        let model = png(ihdr(2, 1, 16, 6, 0), Vec::new(), &scanlines(&pixels, 16));
        let native = native_surface(&model).expect("native surface");
        assert_eq!(native.color_type, ColorType::Rgba16);
        assert_eq!(native.rgba16_pixels().expect("rgba16"), pixels.as_slice());
        assert_eq!(
            native.rgba16_at(1, 0).expect("pixel"),
            [0x1112, 0x1314, 0x1516, 0x1718]
        );
        // The RGBA-8 projection still truncates to the high byte.
        let legacy = surface(&model).expect("rgba8 surface");
        assert_eq!(
            legacy.rgba,
            vec![0x01, 0x03, 0x05, 0x07, 0x11, 0x13, 0x15, 0x17]
        );
    }

    #[test]
    fn native_surface_decodes_16_bit_channel_layouts() {
        let grey_scan = scanlines(&[0x12, 0x34, 0xab, 0xcd], 4);
        let model = png(ihdr(2, 1, 16, 0, 0), Vec::new(), &grey_scan);
        let grey = native_surface(&model).expect("gray16");
        assert_eq!(grey.color_type, ColorType::Gray16);
        assert_eq!(grey.color_space, ColorSpace::Gray);
        assert_eq!(
            grey.gray16_pixels().expect("gray16"),
            [0x12, 0x34, 0xab, 0xcd].as_slice()
        );

        let rgb_scan = scanlines(&[0x01, 0x02, 0x03, 0x04, 0x05, 0x06], 6);
        let model = png(ihdr(1, 1, 16, 2, 0), Vec::new(), &rgb_scan);
        let rgb = native_surface(&model).expect("rgb16");
        assert_eq!(rgb.color_type, ColorType::Rgb16);
        assert_eq!(
            rgb.rgb16_pixels().expect("rgb16"),
            [0x01, 0x02, 0x03, 0x04, 0x05, 0x06].as_slice()
        );

        let ga_scan = scanlines(&[0x11, 0x11, 0x22, 0x22], 4);
        let model = png(ihdr(1, 1, 16, 4, 0), Vec::new(), &ga_scan);
        let ga = native_surface(&model).expect("gray alpha 16");
        assert_eq!(ga.color_type, ColorType::GrayAlpha16);
        assert_eq!(
            ga.gray_alpha16_pixels().expect("gray alpha 16"),
            [0x11, 0x11, 0x22, 0x22].as_slice()
        );
    }

    #[test]
    fn native_surface_folds_a_colour_key_into_alpha() {
        let mut bitmap = Vec::new();
        for value in [0x0001u16, 0x0002, 0x0003, 0x0004, 0x0002, 0x0003] {
            bitmap.extend_from_slice(&value.to_be_bytes());
        }
        let trns = Chunk {
            kind: *b"tRNS",
            data: vec![0, 1, 0, 2, 0, 3],
        };
        let model = png(ihdr(2, 1, 16, 2, 0), vec![trns], &scanlines(&bitmap, 12));
        let rgba = native_surface(&model).expect("rgba16");
        assert_eq!(rgba.color_type, ColorType::Rgba16);
        assert_eq!(rgba.rgba16_at(0, 0).expect("pixel"), [1, 2, 3, 0]);
        assert_eq!(rgba.rgba16_at(1, 0).expect("pixel"), [4, 2, 3, 0xffff]);

        let trns = Chunk {
            kind: *b"tRNS",
            data: vec![0x12, 0x34],
        };
        let model = png(
            ihdr(1, 1, 16, 0, 0),
            vec![trns],
            &scanlines(&[0x12, 0x34], 2),
        );
        let grey = native_surface(&model).expect("gray alpha 16");
        assert_eq!(grey.color_type, ColorType::GrayAlpha16);
        assert_eq!(
            grey.gray_alpha16_pixels().expect("pixels"),
            [0x12, 0x34, 0, 0].as_slice()
        );
    }

    #[test]
    fn native_surface_decodes_palette_and_gray_layouts() {
        // 2-bit indexed 4x1: indices 0, 1, 2, 3 packed as two-bit fields.
        let plte = Chunk {
            kind: *b"PLTE",
            data: vec![10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120],
        };
        let trns = Chunk {
            kind: *b"tRNS",
            data: vec![255, 128],
        };
        let model = png(
            ihdr(4, 1, 2, 3, 0),
            vec![plte, trns],
            &scanlines(&[0x1b], 1),
        );
        let indexed = native_surface(&model).expect("indexed");
        assert_eq!(indexed.color_type, ColorType::Indexed8);
        assert_eq!(
            indexed.indexed8_pixels().expect("indices"),
            [0, 1, 2, 3].as_slice()
        );
        assert_eq!(indexed.palette.len(), 4);
        assert_eq!(
            indexed.palette[0],
            PaletteEntry {
                red: 10,
                green: 20,
                blue: 30,
                alpha: 255
            }
        );
        assert_eq!(indexed.palette[1].alpha, 128);
        assert_eq!(
            indexed.palette[2],
            PaletteEntry {
                red: 70,
                green: 80,
                blue: 90,
                alpha: 255
            }
        );

        let model = png(ihdr(2, 1, 8, 0, 0), Vec::new(), &scanlines(&[7, 9], 2));
        let grey = native_surface(&model).expect("gray8");
        assert_eq!(grey.color_type, ColorType::Gray8);
        assert_eq!(grey.color_space, ColorSpace::Gray);
        assert_eq!(grey.gray8_pixels().expect("pixels"), [7, 9].as_slice());

        let model = png(ihdr(1, 1, 8, 2, 0), Vec::new(), &scanlines(&[1, 2, 3], 3));
        let rgb = native_surface(&model).expect("rgb8");
        assert_eq!(rgb.color_type, ColorType::Rgb8);
        assert_eq!(rgb.rgb8_pixels().expect("pixels"), [1, 2, 3].as_slice());

        let model = png(ihdr(1, 1, 8, 4, 0), Vec::new(), &scanlines(&[7, 9], 2));
        let ga = native_surface(&model).expect("gray alpha 8");
        assert_eq!(ga.color_type, ColorType::GrayAlpha8);
        assert_eq!(ga.gray_alpha8_pixels().expect("pixels"), [7, 9].as_slice());
    }

    #[test]
    fn native_surface_places_adam7_pixels_on_the_canvas() {
        // 2x2 RGBA-8 Adam7 passes: pass 0 -> (0,0), pass 5 -> (1,0),
        // pass 6 -> (0,1), (1,1).
        let raw = [
            0u8, 1, 10, 20, 30, 0, 2, 11, 21, 31, 0, 3, 12, 22, 32, 4, 13, 23, 33,
        ];
        let model = png(ihdr(2, 2, 8, 6, 1), Vec::new(), &raw);
        let native = native_surface(&model).expect("native");
        let expected = [1, 10, 20, 30, 2, 11, 21, 31, 3, 12, 22, 32, 4, 13, 23, 33];
        assert_eq!(native.rgba8_pixels().expect("rgba8"), expected.as_slice());
        let legacy = surface(&model).expect("rgba8");
        assert_eq!(legacy.rgba, native.pixels);
    }

    #[test]
    fn native_surface_refuses_sub_byte_greyscale() {
        let model = png(ihdr(8, 1, 1, 0, 0), Vec::new(), &scanlines(&[0xaa], 1));
        let error = native_surface(&model).expect_err("no packed layout");
        assert!(error.to_string().contains("sub-byte greyscale"), "{error}");
        let legacy = surface(&model).expect("rgba8");
        assert_eq!(legacy.rgba[0], 255);
        assert_eq!(legacy.rgba[4], 0);
    }

    #[test]
    fn frame_native_decode_uses_the_supplied_frame_geometry() {
        // A 1x1 RGBA-8 frame stream under a 4x4 IHDR layout: the frame layout
        // supplies width and height while the stream's colour type carries over.
        let ihdr_4x4 = ihdr(4, 4, 8, 6, 0);
        let stream = zlib_compress(&[0, 9, 8, 7, 6], 6, 15).expect("compress");
        let model = png(ihdr_4x4, Vec::new(), &scanlines(&[0u8; 64], 16));
        let frame_layout = Ihdr {
            width: 1,
            height: 1,
            ..ihdr_4x4
        };
        let frame = decode_native(&model, &frame_layout, &stream).expect("frame");
        assert_eq!((frame.width, frame.height), (1, 1));
        assert_eq!(
            frame.rgba8_pixels().expect("rgba8"),
            [9, 8, 7, 6].as_slice()
        );
    }
}
