//! The eikogram projection contract (claricle/claricle#125): `eikogram-emf`
//! implements `eikogram::ToDrawing` / `FromDrawing` in its `eikogram` module.
//! These tests drive the traits end to end over synthetic documents and a
//! representative slice of the committed EMF fixture corpus.

use std::path::{Path, PathBuf};

use eikogram::{Canvas, Drawing, FromDrawing, Preamble, ToDrawing};
use eikogram_emf::eikogram::{drawing_to_emf, render, RenderOptions};
use eikogram_emf::{parse, serialize, Document, ParseLimits};

fn record(kind: u32, payload: &[u8]) -> Vec<u8> {
    let mut bytes = kind.to_le_bytes().to_vec();
    bytes.extend_from_slice(&(8 + payload.len() as u32).to_le_bytes());
    bytes.extend_from_slice(payload);
    bytes
}

/// A minimal 88-byte EMF header with the given bounds.
fn header(bounds: [i32; 4]) -> Vec<u8> {
    let mut bytes = vec![0u8; 88];
    bytes[..4].copy_from_slice(&1u32.to_le_bytes());
    bytes[4..8].copy_from_slice(&88u32.to_le_bytes());
    for (index, value) in bounds.iter().enumerate() {
        let at = 8 + index * 4;
        bytes[at..at + 4].copy_from_slice(&value.to_le_bytes());
    }
    bytes[40..44].copy_from_slice(&0x464d_4520u32.to_le_bytes()); // " EMF"
    bytes[44..48].copy_from_slice(&0x0001_0000u32.to_le_bytes()); // version
    bytes
}

fn eof() -> Vec<u8> {
    record(14, &[0, 0, 0, 0, 16, 0, 0, 0, 20, 0, 0, 0])
}

fn rectangle(bounds: [i32; 4]) -> Vec<u8> {
    let mut payload = Vec::with_capacity(16);
    for value in bounds {
        payload.extend_from_slice(&value.to_le_bytes());
    }
    record(43, &payload)
}

fn minimal_document_bytes() -> Vec<u8> {
    let mut bytes = header([0, 0, 100, 50]);
    bytes.extend(rectangle([10, 10, 60, 40]));
    bytes.extend(eof());
    bytes
}

#[test]
fn to_drawing_projects_a_document_and_matches_render() {
    let bytes = minimal_document_bytes();
    let document = parse(&bytes, &ParseLimits::default()).expect("parse");
    let drawing = document.to_drawing().expect("to_drawing");
    assert_eq!(drawing.canvas.width, 100.0);
    assert_eq!(drawing.canvas.height, 50.0);
    assert_eq!(drawing.canvas.preamble, Preamble { tx: 0.0, ty: 0.0 });
    assert!(!drawing.items.is_empty());
    let rendered =
        render(&document, &RenderOptions::default()).expect("render with default options");
    assert_eq!(drawing, rendered);
}

#[test]
fn from_drawing_projects_back_to_a_document_and_round_trips() {
    let bytes = minimal_document_bytes();
    let document = parse(&bytes, &ParseLimits::default()).expect("parse");
    let drawing = document.to_drawing().expect("to_drawing");

    let emitted = drawing_to_emf(&drawing).expect("drawing_to_emf");
    let projected = Document::from_drawing(&drawing).expect("from_drawing");
    assert_eq!(serialize(&projected).expect("serialize"), emitted);
    let reparsed = parse(&emitted, &ParseLimits::default()).expect("re-parse");
    assert_eq!(
        serialize(&reparsed).expect("re-serialize"),
        emitted,
        "the eikogram projection's EMF is unchanged under parse/serialize"
    );

    let redrawn = reparsed.to_drawing().expect("re-render");
    assert_eq!(redrawn.canvas, drawing.canvas);
}

#[test]
fn empty_drawing_lowers_through_from_drawing() {
    let drawing = Drawing::new(Canvas {
        width: 10.0,
        height: 20.0,
        preamble: Preamble { tx: 0.0, ty: 0.0 },
        degenerate_y_repair: false,
        alias_namespace: false,
        scale: 1,
    });
    let document = Document::from_drawing(&drawing).expect("empty drawing lowers");
    let bytes = serialize(&document).expect("serialize");
    let reparsed = parse(&bytes, &ParseLimits::default()).expect("parse");
    let redrawn = reparsed.to_drawing().expect("re-render");
    assert_eq!(redrawn.canvas.width, 10.0);
    assert_eq!(redrawn.canvas.height, 20.0);
    assert!(redrawn.items.is_empty());
}

#[test]
fn to_drawing_reports_a_render_failure_as_a_loss() {
    let mut bytes = header([0, 0, 0, 0]);
    bytes.extend(eof());
    let document = parse(&bytes, &ParseLimits::default()).expect("parse");
    let loss = document
        .to_drawing()
        .expect_err("zero-sized bounds cannot render");
    assert!(!loss.is_faithful());
    assert_eq!(loss.entries().len(), 1);
    assert_eq!(loss.entries()[0].code, "emf-render");
    assert!(loss.entries()[0].detail.contains("finite and positive"));
}

fn repository() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../..")
}

/// A representative slice of the fixture corpus (small files covering shapes,
/// paths, text, transforms and an embedded image); the full 208-file sweep is
/// the emf88/emf90 parity gates' job.
const FIXTURES: &[&str] = &[
    "spec/fixtures/emf/test-030.emf",
    "spec/fixtures/emf/test-065.emf",
    "spec/fixtures/emf/test-152.emf",
    "spec/fixtures/emf/test-153.emf",
    "spec/fixtures/emf/test-023.emf",
    "spec/fixtures/emf/test-092.emf",
    "spec/fixtures/emf/test-124.emf",
    "spec/fixtures/emf/test-027.emf",
    "spec/fixtures/emf/test-154.emf",
    "spec/fixtures/emf/test-029.emf",
    "spec/fixtures/emf/test-166.emf",
    "spec/fixtures/emf/test-034.emf",
    "spec/fixtures/emf/test-012.emf",
    "spec/fixtures/emf-ea/EA-test-file-003.emf",
    "spec/fixtures/simple/image1.emf",
];

#[test]
fn fixture_slice_round_trips_through_the_traits() {
    for relative in FIXTURES {
        let path = repository().join(relative);
        let bytes = std::fs::read(&path).unwrap_or_else(|e| panic!("read {relative}: {e}"));
        let document = parse(&bytes, &ParseLimits::default())
            .unwrap_or_else(|e| panic!("parse {relative}: {e}"));
        let drawing = document
            .to_drawing()
            .unwrap_or_else(|loss| panic!("to_drawing {relative}: {loss}"));
        let emitted = drawing_to_emf(&drawing)
            .unwrap_or_else(|failure| panic!("drawing_to_emf {relative}: {failure}"));
        let projected = Document::from_drawing(&drawing)
            .unwrap_or_else(|loss| panic!("from_drawing {relative}: {loss}"));
        assert_eq!(
            serialize(&projected).expect("serialize"),
            emitted,
            "{relative}"
        );
        let reparsed = parse(&emitted, &ParseLimits::default())
            .unwrap_or_else(|e| panic!("parse {relative}: {e}"));
        reparsed
            .to_drawing()
            .unwrap_or_else(|loss| panic!("re-render {relative}: {loss}"));
    }
}
