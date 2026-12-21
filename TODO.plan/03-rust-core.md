# 03 — Ruby-independent Rust core

Status: **In progress**. Checked framing, owned models, editable serialization
and bounded typed record cohorts are implemented; see
[record coverage](11-record-coverage.md) and [verified checkpoints](10-progress.md).
Complete registry coverage, corpus parity and measured consumer acceptance remain
open. The original estimate was **6–8 engineering days** for current EMF
compatibility after [baseline gates](02-baseline-and-parity.md); this is not a
remaining-work forecast. Re-estimate from the uncovered registry and acceptance gaps. Full
WMF and structured EMF+ implementation belongs to [format extension](09-format-extension.md)
and is not included in this estimate.

Depends on [requirements](01-requirements.md) and baseline observations. Delivers
input to [the C ABI](04-c-abi.md) and [Ruby binding](05-ruby-binding.md), with
cross-cutting [resilience](06-resilience.md), [performance](07-performance.md),
and [record coverage](11-record-coverage.md) gates. See [progress](10-progress.md).

## Current text and color implementation checkpoint

Commit `9729a14` adds owned `PolyTextOutA`, `PolyTextOutW` and
`SetColorAdjustment` models, checked parsing and editable serialization, dedicated
C snapshot families, and source-validated Ruby hydration that retains the existing
body-backed public wire API. Core regression cases cover descriptor counts,
aligned and overlapping spans, padding and suffix preservation, raw recovery,
float bits, signed fields and edit validation.

The affected Ruby checks passed **14 examples, 0 failures, 2 pending**; changed
Ruby lint and diff checks passed. The two native examples were pending because a
new native library was unavailable. Rust compilation, authored core/FFI tests,
formatting and actual native hydration remain **unverified**. This implementation
checkpoint does not close registry, native variant or full-corpus acceptance.
The next checks are the `poly_text_color_records` core test target, the
`poly_text_and_color_snapshots_have_dedicated_semantic_families` FFI test,
workspace formatting and the affected Ruby specs with a library built from the
same revision, followed by the phase-wide checks below.

## Planned workspace and contracts

| Path | Planned responsibility |
| --- | --- |
| `emf-rs/Cargo.toml` | Workspace containing `crates/eikogram-emf`, `crates/eikopixel-png`, `crates/eikopixel-dib`, `crates/eikopixel` and `crates/eikogram-emf-ffi` |
| `emf-rs/Cargo.lock` | Locked build dependencies |
| `emf-rs/crates/eikogram-emf/src/lib.rs` | Rust parse, detect and serialize entry points |
| `emf-rs/crates/eikogram-emf/src/model.rs` | Owned document, header, typed record, raw record and diagnostic types |
| `emf-rs/crates/eikogram-emf/src/limits.rs` | Input, allocation and work budgets shared by readers |
| `emf-rs/crates/eikogram-emf/src/reader.rs` | Checked little-endian reads, slicing and budget accounting |
| `emf-rs/crates/eikogram-emf/src/emf/` | EMF header, record-family parsers and serialization |
| `emf-rs/crates/eikogram-emf/tests/fixture_parity.rs` | Shared manifest-driven integration tests |

`eikogram-emf` must contain no Ruby, BinData, Fiddle or C ABI types and must build and
test without a Ruby runtime. `eikogram-emf-ffi` depends on it; the reverse dependency is
forbidden. Proposed Rust entry points are `detect_format(&[u8])`,
`parse(&[u8], &ParseLimits) -> Result<Document, ParseFailure>`, and
`serialize(&Document) -> Result<Vec<u8>, SerializeFailure>`. Exact exported Rust
type names can settle with the first implementation; observable semantics are
fixed by parity fixtures. Owned documents must outlive the caller's input buffer;
borrowing input across the C boundary is not part of this design.

A document stores header data, ordered typed records, raw record spans, ordered
diagnostics, opaque extracted EMF+ bytes and bytes after EOF. Retain original
record bytes and padding even when decoded fields are available. Track unchanged
versus edited records explicitly: unedited serialization copies original bytes;
edited typed records rebuild checked fields while retaining unrelated opaque
bytes. Do not normalize NaNs, signed zero, reserved fields, unknown payloads or
header metadata during an unchanged round trip. This representation must support
standalone Rust use; Ruby's mutable BinData edits are reconciled at the binding
boundary described in [05](05-ruby-binding.md).

## Planned implementation sequence

1. **Reader and framing.** Add checked addition/multiplication, explicit endian
   reads, bounded ranges and a single record cursor. Detect the existing EMF/WMF
   signatures without prematurely claiming WMF parsing support. Decode the EMF
   header, enforce forward progress and record extents, stop at EOF and retain
   trailing bytes. Return a structured failure for unrecoverable header damage.
2. **Measured vertical slice.** Implement header, EOF, one common fixed record,
   one variable-array record, comment extraction and unknown/raw records, together
   with byte serialization. Connect this slice through the ABI and binding before
   expanding record coverage. Use a synthetic fixture containing only supported
   families; a production fixture with missing families is not a passing slice.
3. **Record families.** Port the existing lookup inventory family by family:
   state/transforms, object creation and selection, geometry and paths, text and
   fonts, regions/clipping, raster/bitmap data, comments and remaining records.
   Each family needs field decoding, bounds checks, byte preservation, diagnostics
   and fixtures before its coverage row is complete. Supported Ruby record types
   must remain typed on the native path; treating all records as raw does not
   satisfy model or wire parity.
4. **Serialization and corpus completion.** Exercise untouched documents, edited
   typed records and raw records. Match current stop/recovery boundaries where
   safe, then run all valid fixtures and classified malformed cases. Keep EMF+
   comment extraction compatible while structured EMF+ parsing remains a separate
   tracked deliverable.

The vertical slice must include real `emfsvg` conversion, dump and repeated
`.wire` traversal. If compatibility hydration consumes the performance budget,
measure batched model extraction or revise the adapter before scaling the port.
Reparsing the entire input through `Emr::Parser` after a Rust validation pass is
not a native parser implementation.

## Planned safety and parity rules

Validate declared lengths/counts against available record bytes before allocating
or iterating. A malformed record must consume bytes, return a bounded raw recovery,
or stop; no branch may retry the same offset indefinitely. Preserve the current
variable-array recovery behavior and distinguish a recoverable record diagnostic
from a fatal header error. Establish explicit input, record, array, recursion (if
introduced), total allocation and work limits under [06](06-resilience.md).

The Ruby parser currently has a 200 MiB input cap and a 1,000,000-entry sanity
limit for selected arrays. These are compatibility evidence, not proof that all
other allocations are safe. Native limits must be documented and regression
covered, including the reported corrupt fixture. Use fallible reservations for
large buffers after validating sizes. Memory limits reduce risk; they do not
make allocator aborts or process-wide exhaustion catchable.

## Planned checks and exit gate

```sh
cargo fmt --manifest-path emf-rs/Cargo.toml --all -- --check
cargo clippy --manifest-path emf-rs/Cargo.toml --workspace --all-targets -- -D warnings
cargo test --manifest-path emf-rs/Cargo.toml -p eikogram-emf
cargo test --manifest-path emf-rs/Cargo.toml -p eikogram-emf --test fixture_parity
```

Formatting, Clippy and standalone core tests run against the implemented workspace.
The `fixture_parity` integration target is implemented in PR #33. Its planned
command above passed three tests: all 208 valid EMF fixtures serialize exactly,
all 231 fixture files match the checked-in hash/length inventory, and independent
SHA-256 known-answer controls pass. This establishes standalone unchanged-byte
preservation, not complete typed-field or malformed-input parity. Index
regeneration and corpus-selection rules are documented in
`emf-rs/crates/eikogram-emf/tests/support/README.md`. Current bounded test results
are recorded in [progress](10-progress.md).
Acceptance requires all 208 valid fixtures to retain exact bytes, complete typed
coverage against the inventory, reviewed malformed-input differences, passing
standalone core tests, and a measured vertical slice that includes compatibility
costs. A fast raw scanner alone cannot close this phase. Release/platform checks
are defined in [delivery](08-platform-delivery.md).
