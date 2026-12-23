# Rust EMF core

`eikogram-emf` is the EMF header and record model: lossless parsing, a
byte-faithful serializer, and the eikogram projection (`ToDrawing` /
`FromDrawing`). It detects EMF, Aldus placeable WMF and standard WMF
signatures; parsing WMF returns `UnsupportedFormat`.

```sh
cargo test --manifest-path emf-rs/Cargo.toml -p eikogram-emf
cargo fmt --manifest-path emf-rs/Cargo.toml --all -- --check
cargo clippy --manifest-path emf-rs/Cargo.toml --workspace --all-targets -- -D warnings
```

`parse` owns a copy of the input. Records expose raw spans; `serialize` preserves
all original bytes, including unknown payloads, reserved fields, padding and bytes
after the first EOF. Invalid record extents stop framing with a diagnostic and
retain the unframed tail. Missing EOF alone is accepted. Header damage and exceeded
budgets are fatal. Header counts and lengths are decoded without reconciliation.

`ParseLimits` bounds input bytes (default 200 MiB), individual records (128 MiB),
record count including the header (4,194,304), cumulative requested buffer bytes
(640 MiB), and work units (67,108,864). Buffer accounting charges the source copy
and each full vector capacity request before fallible reservation, including
record and diagnostic vectors. Allocator metadata and stack storage are outside
this accounting. Work charges one unit per framed record, one per 16 record bytes
rounded up, and one per 16 source-copy bytes rounded up. Source-copy work includes
trailing and malformed bytes. Limits apply separately to each parse.

Typed decoding and checked edits cover the header, EOF, SETMAPMODE, POLYLINE and
COMMENT records. Comment payloads expose EMF+ identification and bytes; inner
EMF+ records remain opaque. Edits refresh header byte and record counts, rebuild
comment alignment and retain unknown records and opaque suffixes. Invalid edit
layouts fail without mutating the document. Unchanged malformed payloads retain
their original bytes.

Sibling workspace crates carry the raster super-model and the embedded-bitmap
format models, one model per format with no format mixing. `crates/eikopixel`
is the format-free Eikogram Pixel Model (`Surface`, `LossReport`, `ToSurface` /
`FromSurface`). `crates/eikopixel-png` (strict chunk-tree decode, pixel surface,
and a serializer reproducing libpng 1.6's default write path byte for byte) and
`crates/eikopixel-dib` (the BITMAPCORE..V5 header zoo and the pixel decode
mirroring emfsvg's DibDecoder) implement `ToSurface` / `FromSurface` for their
own models. DIB ⇄ PNG is composition through `Surface` — there is no pair
crate — and both halves are byte-exact against the Ruby chain on the captured
corpus fixtures under `fixtures/capture/`.

`crates/eikopixel-cli` builds the `eikopixel` command:

```sh
cargo run -p eikopixel-cli -- validate FILE... [--profile NAME] [--json]
cargo run -p eikopixel-cli -- profiles [--json]
cargo run -p eikopixel-cli -- --version
```

`validate` detects PNG and DIB from the file's bytes. PNG runs the
`eikopixel-png` strict chunk decode (`png.structure`: signature, chunk framing,
CRCs, IHDR fields and position, IEND position, IDAT contiguity, PLTE rules) and
pixel surface decode (`png.pixels`: zlib stream, scanline filters and row
lengths); a named `--profile` adds the PNG chunk policy (`png.profile`). DIB
runs the `eikopixel-dib` structural parse (`dib.structure`: header zoo, header
and palette bounds) and pixel decode (`dib.pixels`: BI_RGB, BI_BITFIELDS,
BI_RLE8, BI_RLE4; an embedded BI_PNG payload is decoded with the PNG model).
Exit status is 0 when every file is conformant, 1 when at least one file is
nonconformant, and 2 on an operational error (bad usage, unknown profile,
unreadable file, or a file that is neither PNG nor DIB).

The `eikogram` module implements the vector super-model projection
(claricle/claricle#125) for the EMF model: `eikogram::ToDrawing` for `Document`
and `eikogram::FromDrawing` for `Document`, carrying the ported EMF-model ↔
Eikogram Drawing Model conversion (the former `emf-to-eikogram` /
`eikogram-to-emf` pair crates; entry points `render` / `RenderOptions` and
`drawing_to_emf` stay public for the parity harnesses). The eikogram crate is a
rev-pinned git dependency until it publishes; the projection's vendored DIB/PNG
raster machinery links stock zlib through `libz-sys`, the same codec dependency
`eikopixel-png` carries. Format models never import one another, so the raster
machinery stays inside this crate rather than calling `eikopixel-png` /
`eikopixel-dib`.

The remaining record families, structured EMF+, Ruby binding and full fixture
parity remain open in `TODO.plan/03-rust-core.md`. An initial owned C ABI is
provided by `eikogram-emf-ffi`; see its README and public header for the raw-framing scope
and pointer contracts. One existing fixture and synthetic typed cases are
exercised here; the complete valid corpus is not an acceptance claim.

## Lineage

This workspace is vendored in the `emf` gem. Only the snapshot ABI (`emf-ffi`)
comes from here; the record ABI the gem binds comes from
[eikogram/eikogram-emf](https://github.com/eikogram/eikogram-emf) at a pinned revision.
[`LINEAGE.yml`](LINEAGE.yml) records, per crate, where it comes from, the pinned
revision and the sync direction.
