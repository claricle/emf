//! Multi-frame projection: the PNG stream's animation framing (the animation
//! control, frame control, and frame data chunks) decoded into the
//! format-free `eikopixel::Animation` model.

use crate::eikopixel::{color_space_for, icc_profile};
use crate::surface as png_surface;
use crate::{Chunk, Ihdr, Png};
use eikopixel::{
    Animation, BlendOp, DisposeOp, Frame, FrameDelay, LoopCount, LossReport, ToAnimation,
};

const ACTL: [u8; 4] = *b"acTL";
const FCTL: [u8; 4] = *b"fcTL";
const FDAT: [u8; 4] = *b"fdAT";
const IDAT: [u8; 4] = *b"IDAT";

/// The `acTL` facts: declared frame count and play count.
struct Control {
    num_frames: u32,
    num_plays: u32,
}

impl Control {
    fn parse(chunk: &Chunk) -> Result<Self, LossReport> {
        let bytes: [u8; 8] = chunk.data.as_slice().try_into().map_err(|_| {
            LossReport::single(format!(
                "animation control chunk must be 8 bytes, got {}",
                chunk.data.len()
            ))
        })?;
        let num_frames = u32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]);
        let num_plays = u32::from_be_bytes([bytes[4], bytes[5], bytes[6], bytes[7]]);
        if num_frames == 0 {
            return Err(LossReport::single("animation control declares zero frames"));
        }
        Ok(Self {
            num_frames,
            num_plays,
        })
    }
}

/// The `fcTL` facts: frame rectangle, delay, disposal, and blend.
#[derive(Clone, Copy)]
struct FrameControl {
    width: u32,
    height: u32,
    x: u32,
    y: u32,
    delay: FrameDelay,
    dispose: DisposeOp,
    blend: BlendOp,
}

impl FrameControl {
    fn parse(data: &[u8]) -> Result<Self, LossReport> {
        let bytes: [u8; 26] = data.try_into().map_err(|_| {
            LossReport::single(format!(
                "frame control chunk must be 26 bytes, got {}",
                data.len()
            ))
        })?;
        let width = u32::from_be_bytes([bytes[4], bytes[5], bytes[6], bytes[7]]);
        let height = u32::from_be_bytes([bytes[8], bytes[9], bytes[10], bytes[11]]);
        let x = u32::from_be_bytes([bytes[12], bytes[13], bytes[14], bytes[15]]);
        let y = u32::from_be_bytes([bytes[16], bytes[17], bytes[18], bytes[19]]);
        let delay_numerator = u16::from_be_bytes([bytes[20], bytes[21]]);
        let delay_denominator = u16::from_be_bytes([bytes[22], bytes[23]]);
        // A zero delay denominator is the format's shorthand for 1/100 s.
        let denominator = if delay_denominator == 0 {
            100
        } else {
            u32::from(delay_denominator)
        };
        let dispose = match bytes[24] {
            0 => DisposeOp::Keep,
            1 => DisposeOp::Background,
            2 => DisposeOp::Previous,
            other => {
                return Err(LossReport::single(format!(
                    "unknown frame disposal code {other}"
                )))
            }
        };
        let blend = match bytes[25] {
            0 => BlendOp::Source,
            1 => BlendOp::Over,
            other => {
                return Err(LossReport::single(format!(
                    "unknown frame blend code {other}"
                )))
            }
        };
        Ok(Self {
            width,
            height,
            x,
            y,
            delay: FrameDelay::new(u32::from(delay_numerator), denominator),
            dispose,
            blend,
        })
    }
}

/// One frame control with the frame data chunks that follow it.
struct FrameSpec {
    control: FrameControl,
    data: Vec<u8>,
}

fn expect_sequence(kind: &str, data: &[u8], expected: u32) -> Result<(), LossReport> {
    let bytes: [u8; 4] = match data.get(..4) {
        Some(bytes) => [bytes[0], bytes[1], bytes[2], bytes[3]],
        None => {
            return Err(LossReport::single(format!(
                "{kind} chunk is shorter than its sequence number"
            )))
        }
    };
    let sequence = u32::from_be_bytes(bytes);
    if sequence != expected {
        return Err(LossReport::single(format!(
            "{kind} sequence number {sequence} where {expected} was expected"
        )));
    }
    Ok(())
}

fn next_sequence(expected: u32) -> Result<u32, LossReport> {
    expected
        .checked_add(1)
        .ok_or_else(|| LossReport::single("animation sequence number overflows"))
}

impl ToAnimation for Png {
    fn to_animation(&self) -> Result<Option<Animation>, LossReport> {
        let Some(actl_index) = self.chunks.iter().position(|chunk| chunk.kind == ACTL) else {
            return Ok(None);
        };
        let control = Control::parse(&self.chunks[actl_index])?;
        if let Some(idat_index) = self.chunks.iter().position(|chunk| chunk.kind == IDAT) {
            if actl_index > idat_index {
                return Err(LossReport::single(
                    "animation control follows the image data",
                ));
            }
        }

        let mut expected_sequence: u32 = 0;
        let mut specs: Vec<FrameSpec> = Vec::new();
        let mut current: Option<FrameSpec> = None;
        let mut default_in_animation = false;
        let mut seen_idat = false;
        let mut idat: Vec<u8> = Vec::new();

        for chunk in &self.chunks {
            match chunk.kind {
                IDAT => {
                    seen_idat = true;
                    idat.extend_from_slice(&chunk.data);
                }
                FCTL => {
                    if !seen_idat && !default_in_animation && specs.is_empty() && current.is_none()
                    {
                        // A frame control before the image data makes the
                        // default image the first frame of the animation.
                        default_in_animation = true;
                    }
                    expect_sequence("frame control", &chunk.data, expected_sequence)?;
                    expected_sequence = next_sequence(expected_sequence)?;
                    let frame = FrameControl::parse(&chunk.data)?;
                    if frame.width == 0 || frame.height == 0 {
                        return Err(LossReport::single("animation frame has a zero dimension"));
                    }
                    let right = u64::from(frame.x) + u64::from(frame.width);
                    let bottom = u64::from(frame.y) + u64::from(frame.height);
                    if right > u64::from(self.ihdr.width) || bottom > u64::from(self.ihdr.height) {
                        return Err(LossReport::single(format!(
                            "animation frame {}x{} at ({}, {}) exceeds the {}x{} canvas",
                            frame.width,
                            frame.height,
                            frame.x,
                            frame.y,
                            self.ihdr.width,
                            self.ihdr.height
                        )));
                    }
                    if default_in_animation && specs.is_empty() && current.is_none() {
                        let full_canvas = frame.x == 0
                            && frame.y == 0
                            && frame.width == self.ihdr.width
                            && frame.height == self.ihdr.height;
                        if !full_canvas {
                            return Err(LossReport::single(
                                "the default-image frame must cover the full canvas",
                            ));
                        }
                    }
                    if let Some(previous) = current.take() {
                        specs.push(previous);
                    }
                    current = Some(FrameSpec {
                        control: frame,
                        data: Vec::new(),
                    });
                }
                FDAT => {
                    expect_sequence("frame data", &chunk.data, expected_sequence)?;
                    expected_sequence = next_sequence(expected_sequence)?;
                    match current.as_mut() {
                        Some(spec) => spec.data.extend_from_slice(&chunk.data[4..]),
                        None => {
                            return Err(LossReport::single(
                                "animation frame data precedes every frame control",
                            ))
                        }
                    }
                }
                _ => {}
            }
        }
        if let Some(last) = current.take() {
            specs.push(last);
        }

        if u64::from(control.num_frames) != specs.len() as u64 {
            return Err(LossReport::single(format!(
                "animation control declares {} frames but {} frame controls are present",
                control.num_frames,
                specs.len()
            )));
        }
        if default_in_animation {
            let Some(first) = specs.first_mut() else {
                return Err(LossReport::single("animation declares no frames"));
            };
            if !first.data.is_empty() {
                return Err(LossReport::single(
                    "animation frame data precedes the default-image frame",
                ));
            }
            first.data = idat;
        }

        let poster = if default_in_animation {
            None
        } else {
            let poster = png_surface::native_surface(self).map_err(|error| {
                LossReport::single(format!("PNG poster image decode failed: {error}"))
            })?;
            Some(poster)
        };

        let mut frames = Vec::with_capacity(specs.len());
        for spec in specs {
            let layout = Ihdr {
                width: spec.control.width,
                height: spec.control.height,
                ..self.ihdr
            };
            let surface =
                png_surface::decode_native(self, &layout, &spec.data).map_err(|error| {
                    LossReport::single(format!("PNG animation frame decode failed: {error}"))
                })?;
            frames.push(Frame {
                surface,
                x: spec.control.x,
                y: spec.control.y,
                delay: spec.control.delay,
                dispose: spec.control.dispose,
                blend: spec.control.blend,
            });
        }

        let icc = icc_profile(self).map_err(|error| {
            LossReport::single(format!("PNG ICC profile decode failed: {error}"))
        })?;
        let loop_count = if control.num_plays == 0 {
            LoopCount::Forever
        } else {
            LoopCount::Times(control.num_plays)
        };
        Ok(Some(Animation {
            width: self.ihdr.width,
            height: self.ihdr.height,
            frames,
            loop_count,
            color_space: color_space_for(self.ihdr.color_type),
            icc_profile: icc,
            poster,
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::{ACTL, FCTL, FDAT, IDAT};
    use crate::zlib::zlib_compress;
    use crate::{encode_rgba8, Chunk, Ihdr, Png};
    use eikopixel::{BlendOp, ColorType, DisposeOp, FrameDelay, LoopCount, ToAnimation};

    struct ControlSpec {
        width: u32,
        height: u32,
        x: u32,
        y: u32,
        delay: (u16, u16),
        dispose: u8,
        blend: u8,
    }

    fn ihdr(width: u32, height: u32, bit_depth: u8, color_type: u8) -> Ihdr {
        Ihdr {
            width,
            height,
            bit_depth,
            color_type,
            compression_method: 0,
            filter_method: 0,
            interlace_method: 0,
        }
    }

    fn control_chunk(frames: u32, plays: u32) -> Chunk {
        let mut data = Vec::with_capacity(8);
        data.extend_from_slice(&frames.to_be_bytes());
        data.extend_from_slice(&plays.to_be_bytes());
        Chunk { kind: ACTL, data }
    }

    fn frame_control_chunk(sequence: u32, spec: &ControlSpec) -> Chunk {
        let mut data = Vec::with_capacity(26);
        data.extend_from_slice(&sequence.to_be_bytes());
        data.extend_from_slice(&spec.width.to_be_bytes());
        data.extend_from_slice(&spec.height.to_be_bytes());
        data.extend_from_slice(&spec.x.to_be_bytes());
        data.extend_from_slice(&spec.y.to_be_bytes());
        data.extend_from_slice(&spec.delay.0.to_be_bytes());
        data.extend_from_slice(&spec.delay.1.to_be_bytes());
        data.push(spec.dispose);
        data.push(spec.blend);
        Chunk { kind: FCTL, data }
    }

    fn frame_data_chunk(sequence: u32, payload: &[u8]) -> Chunk {
        let mut data = sequence.to_be_bytes().to_vec();
        data.extend_from_slice(payload);
        Chunk { kind: FDAT, data }
    }

    fn rgba8_stream(width: u32, height: u32, rgba: &[u8]) -> Vec<u8> {
        let row_bytes = width as usize * 4;
        let mut raw = Vec::new();
        for y in 0..height as usize {
            raw.push(0);
            raw.extend_from_slice(&rgba[y * row_bytes..(y + 1) * row_bytes]);
        }
        zlib_compress(&raw, 6, 15).expect("compress scanlines")
    }

    fn png(header: Ihdr, chunks: Vec<Chunk>) -> Png {
        let mut all = vec![Chunk {
            kind: *b"IHDR",
            data: header.serialize().to_vec(),
        }];
        all.extend(chunks);
        all.push(Chunk {
            kind: *b"IEND",
            data: Vec::new(),
        });
        let bytes = Png {
            chunks: all,
            ihdr: header,
        }
        .serialize();
        Png::decode(&bytes).expect("built stream decodes")
    }

    fn control(width: u32, height: u32, x: u32, y: u32) -> ControlSpec {
        ControlSpec {
            width,
            height,
            x,
            y,
            delay: (1, 10),
            dispose: 0,
            blend: 0,
        }
    }

    #[test]
    fn static_png_projects_no_animation() {
        let bytes = encode_rgba8(1, 1, &[1, 2, 3, 4]).expect("encode");
        let model = Png::decode(&bytes).expect("decode");
        assert_eq!(model.to_animation().expect("projected"), None);
    }

    #[test]
    fn animation_includes_the_default_image_as_first_frame() {
        let canvas = [1u8, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
        let frame_data = rgba8_stream(1, 1, &[90, 80, 70, 60]);
        let chunks = vec![
            control_chunk(2, 0),
            frame_control_chunk(0, &control(2, 2, 0, 0)),
            Chunk {
                kind: IDAT,
                data: rgba8_stream(2, 2, &canvas),
            },
            frame_control_chunk(
                1,
                &ControlSpec {
                    width: 1,
                    height: 1,
                    x: 1,
                    y: 1,
                    delay: (3, 100),
                    dispose: 1,
                    blend: 1,
                },
            ),
            frame_data_chunk(2, &frame_data),
        ];
        let model = png(ihdr(2, 2, 8, 6), chunks);
        let animation = model
            .to_animation()
            .expect("projects")
            .expect("animated stream");
        assert_eq!((animation.width, animation.height), (2, 2));
        assert_eq!(animation.frame_count(), 2);
        assert_eq!(animation.loop_count, LoopCount::Forever);
        assert_eq!(animation.poster, None);
        assert_eq!(animation.icc_profile, None);
        assert_eq!(animation.color_space, eikopixel::ColorSpace::Srgb);

        let first = &animation.frames[0];
        assert_eq!(
            first.surface.rgba8_pixels().expect("rgba8"),
            canvas.as_slice()
        );
        assert_eq!((first.x, first.y), (0, 0));
        assert_eq!(first.delay, FrameDelay::new(1, 10));
        assert_eq!(first.dispose, DisposeOp::Keep);
        assert_eq!(first.blend, BlendOp::Source);

        let second = &animation.frames[1];
        assert_eq!(
            second.surface.rgba8_pixels().expect("rgba8"),
            [90, 80, 70, 60].as_slice()
        );
        assert_eq!((second.x, second.y), (1, 1));
        assert_eq!(second.delay, FrameDelay::new(3, 100));
        assert_eq!(second.dispose, DisposeOp::Background);
        assert_eq!(second.blend, BlendOp::Over);
    }

    #[test]
    fn animation_outside_the_default_image_carries_a_poster() {
        let poster_pixels = [7u8, 8, 9, 10, 11, 12, 13, 14];
        let chunks = vec![
            control_chunk(2, 3),
            Chunk {
                kind: IDAT,
                data: rgba8_stream(2, 1, &poster_pixels),
            },
            frame_control_chunk(
                0,
                &ControlSpec {
                    width: 1,
                    height: 1,
                    x: 0,
                    y: 0,
                    delay: (0, 0),
                    dispose: 2,
                    blend: 0,
                },
            ),
            frame_data_chunk(1, &rgba8_stream(1, 1, &[1, 2, 3, 4])),
            frame_control_chunk(2, &control(1, 1, 1, 0)),
            frame_data_chunk(3, &rgba8_stream(1, 1, &[5, 6, 7, 8])),
        ];
        let model = png(ihdr(2, 1, 8, 6), chunks);
        let animation = model
            .to_animation()
            .expect("projects")
            .expect("animated stream");
        assert_eq!(animation.loop_count, LoopCount::Times(3));
        assert_eq!(
            animation
                .poster
                .as_ref()
                .expect("poster")
                .rgba8_pixels()
                .expect("rgba8"),
            poster_pixels.as_slice()
        );
        assert_eq!(animation.frame_count(), 2);
        // A zero delay denominator means 1/100 s.
        assert_eq!(animation.frames[0].delay, FrameDelay::new(0, 100));
        assert_eq!(animation.frames[0].dispose, DisposeOp::Previous);
        assert_eq!(animation.frames[1].delay, FrameDelay::new(1, 10));
        assert_eq!(animation.frames[1].x, 1);
    }

    #[test]
    fn animation_frames_keep_sixteen_bit_layouts() {
        let frame = [0x01u8, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08];
        let mut stream = vec![0u8];
        stream.extend_from_slice(&frame);
        let chunks = vec![
            control_chunk(1, 1),
            frame_control_chunk(0, &control(1, 1, 0, 0)),
            Chunk {
                kind: IDAT,
                data: zlib_compress(&stream, 6, 15).expect("compress"),
            },
        ];
        let model = png(ihdr(1, 1, 16, 6), chunks);
        let animation = model
            .to_animation()
            .expect("projects")
            .expect("animated stream");
        let surface = &animation.frames[0].surface;
        assert_eq!(surface.color_type, ColorType::Rgba16);
        assert_eq!(
            surface.rgba16_at(0, 0).expect("pixel"),
            [0x0102, 0x0304, 0x0506, 0x0708]
        );
        assert_eq!(animation.frames[0].delay, FrameDelay::new(1, 10));
    }

    #[test]
    fn malformed_animation_framing_is_reported() {
        let default_stream = rgba8_stream(1, 1, &[1, 2, 3, 4]);

        // Unknown disposal code.
        let chunks = vec![
            control_chunk(1, 1),
            frame_control_chunk(
                0,
                &ControlSpec {
                    width: 1,
                    height: 1,
                    x: 0,
                    y: 0,
                    delay: (1, 10),
                    dispose: 3,
                    blend: 0,
                },
            ),
            Chunk {
                kind: IDAT,
                data: default_stream.clone(),
            },
        ];
        let error = png(ihdr(1, 1, 8, 6), chunks)
            .to_animation()
            .expect_err("unknown disposal");
        assert!(error.to_string().contains("disposal"), "{error}");

        // Frame rectangle outside the canvas.
        let chunks = vec![
            control_chunk(1, 1),
            frame_control_chunk(0, &control(2, 1, 0, 0)),
            Chunk {
                kind: IDAT,
                data: default_stream.clone(),
            },
        ];
        let error = png(ihdr(1, 1, 8, 6), chunks)
            .to_animation()
            .expect_err("out of canvas");
        assert!(error.to_string().contains("canvas"), "{error}");

        // Declared frame count mismatch.
        let chunks = vec![
            control_chunk(2, 1),
            frame_control_chunk(0, &control(1, 1, 0, 0)),
            Chunk {
                kind: IDAT,
                data: default_stream.clone(),
            },
        ];
        let error = png(ihdr(1, 1, 8, 6), chunks)
            .to_animation()
            .expect_err("frame count mismatch");
        assert!(error.to_string().contains("declares 2 frames"), "{error}");

        // Broken sequence numbering.
        let chunks = vec![
            control_chunk(1, 1),
            frame_control_chunk(1, &control(1, 1, 0, 0)),
            Chunk {
                kind: IDAT,
                data: default_stream.clone(),
            },
        ];
        let error = png(ihdr(1, 1, 8, 6), chunks)
            .to_animation()
            .expect_err("sequence gap");
        assert!(error.to_string().contains("sequence number"), "{error}");

        // Frame data before any frame control.
        let chunks = vec![
            control_chunk(1, 1),
            frame_data_chunk(0, &default_stream),
            Chunk {
                kind: IDAT,
                data: default_stream.clone(),
            },
        ];
        let error = png(ihdr(1, 1, 8, 6), chunks)
            .to_animation()
            .expect_err("orphan frame data");
        assert!(error.to_string().contains("precedes"), "{error}");

        // Default-image frame not covering the canvas.
        let chunks = vec![
            control_chunk(1, 1),
            frame_control_chunk(0, &control(1, 1, 0, 0)),
            Chunk {
                kind: IDAT,
                data: default_stream,
            },
        ];
        let error = png(ihdr(2, 2, 8, 6), chunks)
            .to_animation()
            .expect_err("partial default frame");
        // The frame control parses, then the default-image coverage rule or
        // the frame decode reports the mismatch.
        assert!(!error.is_faithful());
    }
}
