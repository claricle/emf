# Gem's Rust workspace

This directory is the `claricle/emf` gem's own Rust copy. The primary engine
repository is [claricle/emf-rs](https://github.com/claricle/emf-rs), and shared
changes flow from that engine into this copy by default. This workspace supplies
the gem's snapshot ABI, while upstream supplies the separate record ABI.
See [native Rust lineage](../docs/native-lineage.adoc) for both crate inventories,
the upstream CI pin, and the snapshot v1-v4 contract distinction.

`emf` is a standalone, dependency-free EMF header and record parsing crate.
It detects EMF, Aldus placeable WMF and standard WMF signatures; parsing WMF
returns `UnsupportedFormat`.

```sh
cargo test --manifest-path emf-rs/Cargo.toml -p emf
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

Two sibling workspace crates carry the embedded-bitmap formats, one model per
format with transformers between them and no format mixing:
`crates/png-model` (strict chunk-tree decode, pixel surface, and a serializer
reproducing libpng 1.6's default write path byte for byte) and `crates/dib-model`
(the BITMAPCORE..V5 header zoo and the pixel decode mirroring emfsvg's
DibDecoder). `crates/dib-png` is the only crate where the two models meet, and
is byte-exact against the Ruby dib->png chain on the captured corpus fixtures
under its `tests/fixtures/capture/`.

`emf-ffi` supplies the owned snapshot C ABI used by the gem's Ruby native adapter.
See the [gem README](../README.adoc) for current adapter and corpus claims and
[native record coverage](../docs/native-record-coverage.md) for remaining
qualification work. The [public header](crates/emf-ffi/include/emf.h) defines
the entry points and pointer contracts.
