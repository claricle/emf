//! The eikogram projection: the claricle EMF model <-> Eikogram Drawing Model
//! conversion (the `eikogram.rs` projection of `claricle-emf`).
//!
//! Two directions live here, ported from the claricle/vectory pair crates
//! (`emf-to-eikogram` / `eikogram-to-emf`, claricle/vectory#143) into the
//! format model that owns them (claricle/claricle#125):
//!
//! * **to drawing** — [`ToDrawing`] for the EMF [`Document`] (and
//!   [`render`] / [`RenderOptions`]): lifts the parsed EMF model — never a
//!   byte re-parse — into an [`eikogram::Drawing`]. The semantics ported
//!   here are the Ruby reference renderer's drawing meaning (emfsvg's
//!   renderer + device_context + transform_stack + clip_region + object_table
//!   + the EMF record visit rules), one to one:
//!
//!   * header analysis — output dimensions, bounds scale, the reference
//!     anchor, the degenerate-y repair;
//!   * GDI state — the device-context stack (with the deliberately shared
//!     coordinate state), the object table, the non-popping restore;
//!   * the two-pass deferred-path analysis (transforms inside
//!     begin/end-path blocks apply before/after the block's drawing);
//!   * per-record drawing rules — coordinate mapping, paint resolution,
//!     text runs, bitmap records through the DIB⇄PNG machinery, clip
//!     definitions with the BSD-rand ID stream;
//!   * the drawing-hint comments (round-trip provenance), decoded and
//!     applied exactly as the reference does.
//!
//! * **from drawing** — [`FromDrawing`] for the EMF [`Document`] (and
//!   [`drawing_to_emf`]): lowers an [`eikogram::Drawing`] onto the EMF
//!   model, writing the bytes through the model's checked parse/serialize
//!   pipeline. The semantics are the Ruby reference translation's exact
//!   choices (emfsvg's Translation::EmfRenderer + handlers + shared GDI
//!   lifecycle), one to one:
//!
//!   * the mapping prelude and header construction (bounds from the preamble
//!     anchor, the 96-dpi frame, the truncated device fields);
//!   * the per-run GDI lifecycle — miter, pen, brush, clip bracket, drawn
//!     records, deletes — in the reference's exact order;
//!   * the drawing-program families a run expresses (poly families, figures,
//!     native circular arcs, direct blits), each one record sequence;
//!   * text runs with their font identity bytes, alignment, and the UTF-16
//!     payload layout;
//!   * image and pattern payloads through the DIB/PNG machinery;
//!   * the drawing-provenance comments (round-trip hints), re-encoded with
//!     the record fingerprint.
//!
//! ## Raster payloads
//!
//! Bitmap records carry DIB payloads; the forward lane decodes them and
//! re-encodes PNG for the Drawing's raster references, and the reverse lane
//! builds image/pattern DIBs from the drawing's rasters. The byte-exact
//! DIB/PNG machinery lives in this crate's projection modules (vendored from
//! the emf workspace's earlier dib/png lane with provenance comments; the
//! format-model law keeps a format model from importing a sibling format
//! model, so the machinery stays here under the eikogram projection).
//!
//! ## Boundaries
//!
//! The projection is the only place the EMF model and the Drawing meet. The
//! Eikogram Drawing Model carries no EMF concepts; this crate never parses
//! or emits SVG.
//!
//! # Errors
//!
//! [`render`] fails on header validation failures mirroring the reference
//! renderer's raised conditions (non-finite or non-positive dimensions).
//! [`drawing_to_emf`] fails on raster payloads the DIB/PNG machinery refuses
//! or records the wire size field cannot express.

mod analysis;
mod fingerprint;
mod glyph;
mod hint;
mod lower;
mod lower_raster;
mod raster;
mod state;
mod transform;
mod wire;

pub use lower::{drawing_to_emf, LoweringFailure};
pub use transform::{render, RenderOptions};

use eikogram::{Drawing, FromDrawing, LossReport, ToDrawing};

use crate::Document;

/// A rendering failure: the reference renderer's raised conditions.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RenderFailure {
    /// A header dimension or output option was non-finite/non-positive.
    Dimension(String),
    /// The metafile exceeded the bounded record count.
    ResourceLimit { limit: u64 },
}

impl From<crate::ParseFailure> for RenderFailure {
    fn from(_failure: crate::ParseFailure) -> Self {
        // Kept for completeness: parse happens before render.
        RenderFailure::Dimension("parse failure".to_string())
    }
}

impl std::fmt::Display for RenderFailure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            RenderFailure::Dimension(msg) => write!(f, "{msg}"),
            RenderFailure::ResourceLimit { limit } => {
                write!(f, "record count exceeds the bounded limit {limit}")
            }
        }
    }
}

impl std::error::Error for RenderFailure {}

// ---------------------------------------------------------------------------
// The eikogram projection contract (claricle/claricle#125): the EMF format
// model projects to and from the Drawing through the super-model traits.
// ---------------------------------------------------------------------------

impl ToDrawing for Document {
    fn to_drawing(&self) -> Result<Drawing, LossReport> {
        render(self, &RenderOptions::default())
            .map_err(|failure| LossReport::loss("emf-render", failure.to_string()))
    }
}

impl FromDrawing for Document {
    fn from_drawing(drawing: &Drawing) -> Result<Self, LossReport> {
        let bytes = drawing_to_emf(drawing)
            .map_err(|failure| LossReport::loss("emf-lower", failure.to_string()))?;
        crate::parse(&bytes, &crate::ParseLimits::default())
            .map_err(|failure| LossReport::loss("emf-parse", failure.to_string()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use eikogram::{BareRect, Color, Provenance};

    fn record(kind: u32, payload: &[u8]) -> Vec<u8> {
        let mut bytes = kind.to_le_bytes().to_vec();
        bytes.extend_from_slice(&(8 + payload.len() as u32).to_le_bytes());
        bytes.extend_from_slice(payload);
        bytes
    }

    fn header(bounds: [i32; 4]) -> Vec<u8> {
        let mut bytes = vec![0u8; 88];
        bytes[..4].copy_from_slice(&1u32.to_le_bytes());
        bytes[4..8].copy_from_slice(&88u32.to_le_bytes());
        for (index, value) in bounds.iter().enumerate() {
            let at = 8 + index * 4;
            bytes[at..at + 4].copy_from_slice(&value.to_le_bytes());
        }
        bytes[40..44].copy_from_slice(&0x464d_4520u32.to_le_bytes());
        bytes[44..48].copy_from_slice(&0x0001_0000u32.to_le_bytes());
        bytes
    }

    fn eof() -> Vec<u8> {
        record(14, &[0, 0, 0, 0, 16, 0, 0, 0, 20, 0, 0, 0])
    }

    #[test]
    fn sha256_matches_the_nist_vectors() {
        assert_eq!(
            fingerprint::sha256_hex(b"abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        assert_eq!(
            fingerprint::sha256_hex(b""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );
    }

    #[test]
    fn hint_encoding_round_trips_through_decode() {
        let fingerprint = "a".repeat(64);
        let rect = Provenance::RectText(BareRect {
            x: "1".to_string(),
            y: "2".to_string(),
            width: "3".to_string(),
            height: "4".to_string(),
            fill: "#AABBCC".to_string(),
        });
        let data = hint::encode(&fingerprint, &rect);
        let decoded = hint::decode(&data).expect("rect hint decodes");
        assert_eq!(decoded.record_fingerprint, fingerprint);
        assert_eq!(decoded.kind, "rect");
        assert_eq!(decoded.values, vec!["1", "2", "3", "4", "#AABBCC"]);

        let stroke = Provenance::StrokeColor(Color::new(0x12, 0x34, 0xAB));
        let decoded = hint::decode(&hint::encode(&fingerprint, &stroke)).expect("stroke decodes");
        assert_eq!(decoded.kind, "stroke");
        assert_eq!(decoded.values, vec!["#1234AB"]);

        let decoded = hint::decode(&hint::encode(&fingerprint, &Provenance::Jpeg))
            .expect("jpeg hint decodes");
        assert_eq!(decoded.kind, "jpeg");
        assert!(decoded.values.is_empty());

        assert!(hint::decode(b"not a hint").is_none());
    }

    #[test]
    fn png_encode_and_dib_decode_round_trip() {
        let rgba: Vec<u8> = (0..16).map(|value| value * 16).collect();
        let png = raster::encode_png_rgba8(2, 2, &rgba).expect("encode PNG");
        assert_eq!(&png[..8], &[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a]);
        let (width, height, decoded) = lower_raster::decode_png_rgba(&png).expect("decode PNG");
        assert_eq!((width, height), (2, 2));
        assert_eq!(decoded, rgba);

        let pattern = eikogram::Raster {
            format: eikogram::RasterFormat::Png,
            payload: png,
        };
        let dib = lower_raster::pattern_dib(&pattern, 2, 2).expect("pattern DIB");
        assert_eq!(lower_raster::dib_dims(&dib), (2, 2));
        match raster::decode_dib(&dib, None, None) {
            Some(raster::Decoded::Rgba {
                width,
                height,
                rgba: pixels,
            }) => {
                assert_eq!((width, height), (2, 2));
                assert_eq!(pixels, rgba);
            }
            _ => panic!("pattern DIB did not decode as RGBA"),
        }
    }

    #[test]
    fn bsd_rand_sequence_starts_from_the_shipped_table() {
        let mut rand = state::BsdRand::default();
        assert_eq!(rand.next(), 16807);
        assert_eq!(rand.next(), 282475249);
        assert_eq!(rand.next(), 1622650073);
    }

    #[test]
    fn utf16_decoding_replaces_lone_surrogates() {
        assert_eq!(
            glyph::decode_utf16_with_question_mark(&[0x0041, 0xD83D, 0xDE00]),
            "A\u{1F600}"
        );
        assert_eq!(
            glyph::decode_utf16_with_question_mark(&[0xD800, 0x0042]),
            "?B"
        );
        assert_eq!(glyph::decode_utf16_with_question_mark(&[0xDC00]), "?");
    }

    #[test]
    fn path_analysis_resolves_the_closing_action() {
        let mut bytes = header([0, 0, 100, 50]);
        bytes.extend(record(59, &[])); // BeginPath
        bytes.extend(record(43, &[0u8; 16])); // Rectangle
        bytes.extend(record(64, &[0u8; 16])); // StrokePath
        bytes.extend(record(60, &[])); // EndPath
        bytes.extend(eof());
        let document =
            crate::parse(&bytes, &crate::ParseLimits::default()).expect("parse path document");
        let analysis = analysis::analyze(document.records());
        assert_eq!(
            analysis.actions.get(&0),
            Some(&analysis::PathAction::Stroke)
        );
        let captured = analysis
            .transforms
            .get(&0)
            .expect("the begin-path block is captured");
        assert!(captured.wt_before.is_none());
        assert!(captured.wt_after.is_none());
    }

    #[test]
    fn projection_traits_round_trip_a_minimal_document() {
        let mut bytes = header([0, 0, 100, 50]);
        bytes.extend(record(
            43,
            &[10, 0, 0, 0, 10, 0, 0, 0, 60, 0, 0, 0, 40, 0, 0, 0],
        ));
        bytes.extend(eof());
        let document = crate::parse(&bytes, &crate::ParseLimits::default()).expect("parse");
        let drawing = document.to_drawing().expect("to_drawing");
        assert_eq!(drawing.canvas.width, 100.0);
        assert_eq!(drawing.canvas.height, 50.0);
        assert!(!drawing.items.is_empty());

        let emitted = drawing_to_emf(&drawing).expect("drawing_to_emf");
        let projected = Document::from_drawing(&drawing).expect("from_drawing");
        assert_eq!(crate::serialize(&projected).expect("serialize"), emitted);
    }

    #[test]
    fn to_drawing_reports_a_render_failure_as_a_loss() {
        let mut bytes = header([0, 0, 0, 0]);
        bytes.extend(eof());
        let document = crate::parse(&bytes, &crate::ParseLimits::default()).expect("parse");
        let loss = document
            .to_drawing()
            .expect_err("zero-sized bounds cannot render");
        assert_eq!(loss.entries().len(), 1);
        assert_eq!(loss.entries()[0].code, "emf-render");
    }
}
