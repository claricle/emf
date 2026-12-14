# Native tree merge map

Report for [claricle/emf#105](https://github.com/claricle/emf/issues/105).
This is an inventory and a proposed sequence, not a pin bump or a tree merge.

## Compared revisions

| Tree | Revision | Scope |
| --- | --- | --- |
| Gem | `3a9e0c602846372f26411e6ebd052dbdaaabbc28` | Local `origin/main:emf-rs/` in claricle/emf |
| Upstream | `8eba132f972f5ce871fdca9ecd76e8ba9c281183` | claricle/emf-rs `main`, resolved through the GitHub API |
| Record-ABI CI pin | `aca581471fbbbd30a32a1886e890f33e108ae99c` | `.github/workflows/rust.yml`, `record-abi` job |

Upstream main is 13 commits ahead of the pin, with the pin as merge base.
The upstream sources were read from archives at those exact SHAs; the gem
sources match the local remote-tracking base. No remote refs were fetched or
changed. Paths below are relative to each Rust workspace unless prefixed with
the repository name. Links to upstream evidence use the compared revision.

## Every crate

The gem has five workspace members and one isolated fuzz package; upstream
has two workspace members and one excluded fuzz package. There is no
upstream-only crate, but the common crate names conceal different code.

| Package | Gem | Upstream | Difference and transfer order |
| --- | --- | --- | --- |
| `emf` | Yes | Yes | Gem's former `emf-core`, renamed in `51f352a`; different Rust APIs and models, not interchangeable packages. Reconcile parser policy and model fields before adapting either FFI. |
| `emf-ffi` | Yes | Yes | Snapshot/owned-buffer ABI in the gem, record/caller-buffer ABI upstream. Resolve the three symbol collisions below before combining bindings. |
| `png-model` | Yes | No | PNG chunk model, pixel decoding and libpng-compatible serialization. Copy gem → upstream with its fixture tests before the transformer. |
| `dib-model` | Yes | No | DIB header/pixel model, including #103 and #108. Copy the current fixed crate and regressions gem → upstream before the transformer or bitmap fuzz targets. |
| `dib-png` | Yes | No | DIB → PNG transformer; depends on both bitmap models. Copy gem → upstream after those models, including capture/parity fixtures. |
| `emf-fuzz` | Yes | Yes | Gem: isolated workspace with `parse`, `serialize`, `ffi`, `dib`, `png`; upstream: excluded package with `parse_records`. Retain both sets of targets and adapt them after model/ABI decisions. |

Evidence: both root `Cargo.toml` files and all `crates/*/Cargo.toml` and
`fuzz/Cargo.toml` files; upstream [workspace manifest][upstream-manifest] and
[fuzz manifest][upstream-fuzz]. The card's claim that the fuzz crate exists
only in the gem is corrected: its five targets, seed runner, stable harness,
bitmap budgets and corpus replay tests are gem-only; upstream's
`parse_records` target is upstream-only.

## Every exported emf-ffi symbol family

These are the unmangled C entry points defined in `crates/emf-ffi/src/**/*.rs`,
cross-checked against the gem's `include/emf.h` and upstream's declarations
in [src/lib.rs][upstream-ffi]. There are **27 gem exports, 10 upstream exports,
three shared names, and 34 distinct names**. “Both” means a name exists in both
trees, not that callers or handles are compatible. The table lists each name
exactly once; constants, Rust-only APIs and snapshot payload family IDs are
not exported functions.

| Family and exported names | Gem | Upstream | Merge treatment |
| --- | --- | --- | --- |
| Version: `emf_abi_version` | Yes | No | Keep snapshot ABI discriminator and version contract. |
| Version: `emf_rs_version` | No | Yes | Keep record ABI discriminator; this returns a package version string. |
| Detection: `emf_detect` | Yes | No | Preserve detection/status/error contract when porting snapshots upstream. |
| Parse: `emf_parse` | Yes | Yes | Collision: five-argument status/out-handle snapshot call versus two-argument handle-returning record call. Resolve before linking one library. |
| Serialization: `emf_serialize` | Yes | Yes | Collision: status plus owned-buffer/error outputs versus caller-buffer/capacity returning required length. Resolve before linking one library. |
| Document lifetime: `emf_document_free` | Yes | Yes | Same one-pointer/void shape, different opaque document layouts and ownership. Never pass handles between implementations. |
| Snapshot metadata/raw access: `emf_document_info`, `emf_record_batch`, `emf_record_bytes` | Yes | No | Port after reconciling the EMF model, record indexing and diagnostics. |
| EMF snapshots: `emf_document_snapshot`, `emf_document_snapshot_v3` | Yes | No | Port schemas and encoders with their byte-layout tests after model reconciliation. |
| EMF+ snapshots: `emf_document_emf_plus_snapshot_v1` | Yes | No | Port nested typed model/object support before this encoder; retain the existing schema/version rules. |
| Owned buffers: `emf_buffer_view`, `emf_buffer_free` | Yes | No | Preserve copy/view/free lifetimes with the snapshot exports. |
| Owned errors: `emf_error_view`, `emf_error_resource_view`, `emf_error_free` | Yes | No | Preserve structured diagnostics and resource-refusal details with snapshot exports. |
| WMF parse/info: `emf_wmf_parse`, `emf_wmf_document_info` | Yes | No | Port WMF policy/limits before the dedicated snapshot-side WMF binding. Upstream parses WMF through its generic record API. |
| WMF raw records: `emf_wmf_record_batch`, `emf_wmf_record_bytes` | Yes | No | Retain the snapshot-side batch and buffer contracts. |
| WMF views/embedded EMF: `emf_wmf_record_view`, `emf_wmf_embedded_emf` | Yes | No | Port typed views and embedded-EMF extraction with their tests. |
| WMF snapshot/rejection: `emf_wmf_document_snapshot`, `emf_wmf_rejection` | Yes | No | Port schema and structured rejection contract after the WMF model. |
| WMF editing/lifetime: `emf_wmf_serialize`, `emf_wmf_replace_record`, `emf_wmf_document_free` | Yes | No | Preserve checked record replacement and handle/buffer ownership. |
| Record metadata: `emf_document_kind`, `emf_record_count`, `emf_record_type`, `emf_record_size` | No | Yes | Retain upstream implementation or adapt it to the reconciled model with record-index parity tests. |
| Record payload: `emf_record_payload` | No | Yes | Preserve the two-call caller-buffer protocol and raw payload semantics. |
| Thread-local error: `emf_last_error_message` | No | Yes | Retain the #6 lifetime fix and its regression test when bringing record ABI support to the gem's consumed engine. |

The gem's `snapshot-v1.md` is historical: `emf_document_snapshot` currently
emits schema 2, and `emf_document_snapshot_v3` emits schema 3. These are snapshot
schema versions, not C ABI versions; the snapshot C ABI remains version 1.
There is no separate exported v1 or v2 suffixed EMF snapshot function.

Snapshot v4: emf-rs/ only specifies the render ABI (snapshot-v4.md). The
implementation is claricle/vectory eikogram-ffi, as snapshot-v4.md:8-15 says.
The card's 'v1-v4' wording is corrected. The specified `eikogram_v1_abi_version`,
`eikogram_v1_render_emf` and `eikogram_v1_free` are not emf-ffi exports in either
tree. Keep this cross-workspace contract when syncing documentation; do not
move rendering into the parser workspace.

## Fixes and capabilities to carry across

### Gem → upstream

1. Bring the independent `png-model` and fixed `dib-model` crates with their
   tests, then `dib-png` with the captured byte-parity fixtures. Preserve the
   format separation enforced by `claricle/emf:script/check_dep_direction`.
   [#103](https://github.com/claricle/emf/pull/103), commit `5eb1b1b`, bounds DIB
   row decoding by the pixel surface, including zero-size boundaries.
   [#108](https://github.com/claricle/emf/pull/108), commit `7e7c9ed`, preserves
   declared header lengths and unmodeled tails and rejects truncated headers.
   Both fixes already belong to the source crate: copy its current state,
   not a pre-fix version followed by an optional patch.
2. Reconcile gem-only model contracts: explicit parse/serialize resource
   limits and fallible allocation, recoverable framing diagnostics and
   unframed tails, checked edits, bitmap/region/font/text/gradient payloads,
   richer EMF+ objects and WMF typed views/embedded-EMF support. Evidence:
   `crates/emf/src/{limits,model,parse,serialize}.rs`, `emf_plus/`, `wmf/`, and
   the FFI snapshot encoders/tests. Upstream's full EMF record typing does
   not imply equivalence to these nested payloads or editing contracts.
3. Port the snapshot/WMF binding and schemas after resolving ABI ownership and
   naming. Preserve its header, C smoke tests, Rust ABI tests and Ruby snapshot
   parity tests. Bring the fuzz targets, seeds, replay tests, memory budgets
   and stable-runner checks once their dependencies are available.

### Upstream → the engine consumed by the gem

1. Move the record-ABI test pin to a verified upstream revision as a separate
   change, retaining the last-error fix from [#6][last-error-fix]. It replaces
   a temporary empty CString with static empty storage; stored errors remain
   thread-local. This is an upstream record-ABI fix, not a patch to the gem's
   separately owned `EmfError` implementation.
2. Merge upstream's full MS-EMF record typing ([#10][typing]) and related
   geometry, WMF and EMF+ decoding work into the selected common model, with
   its tests. Upstream describes 118 typed EMF record types excluding the
   separately parsed header, 24 WMF types and 16 EMF+ types. These counts are
   not a claim of complete WMF/EMF+ semantics or bitmap decoding.
3. Carry `crates/emf/src/receipts.rs`, the `receipts` example/tests, the
   registry-based coverage reporting, and the `emf-testsuite` conformance
   integration in `crates/emf/tests/testsuite.rs` and `.github/workflows/ci.yml`.
   The latter checks fixture parse acceptance against the shared manifest;
   it skips without a suite checkout, so include that checkout in the merged
   CI. It complements rather than replaces Ruby byte-parity tests.
4. Retain the record API and `parse_records` fuzz target alongside the gem's
   contracts. If the gem consumes upstream artifacts, these arrive through
   the release; if it uses a mirror, they arrive through the documented sync.

Parser policy needs explicit reconciliation: the gem preserves recoverable
malformed tails and diagnostics under budgets; upstream distinguishes
`parse` (permits trailing bytes) from `parse_exact` and rejects malformed
framing/missing EOF while retaining unrecognized or malformed typed payloads
as raw records. A directory replacement would silently change this behavior.
Likewise, same-name `emf`/`emf-ffi` 0.1.0 packages are not evidence of binary or
Rust API compatibility. The workspace licenses also differ (gem BSD-2-Clause,
upstream BSD-3-Clause); preserve source notices during any transfer.

## Can the record-ABI pin move?

The pin can be evaluated independently of the tree merge: the ten exported
names and C signatures are unchanged between `aca5814` and `8eba132`.
Within `emf-ffi`, the functional change is the last-error lifetime fix plus its
regression test; the parser itself has changed, so signature equality alone
does not establish corpus compatibility. The Ruby `RecordLibrary::SIGNATURES`
still matches upstream's declarations.

Recommendation: **advance to `8eba132` after the existing record-ABI CI gate
passes on Linux and macOS; source compatibility is established, but this
local run does not establish full corpus parity**. This is independent of
merging the snapshot tree, and gains the last-error fix. Keep the current pin
until that gate passes; do not substitute signature comparison for it.

Local validation (macOS, Ruby 3.4.8, Homebrew Cargo 1.99.1):

- Upstream release `emf-ffi` build succeeded. `cargo test -p emf-ffi --test
  c_abi` passed all 12 tests, including the empty last-error lifetime test.
- Ran the five files named by the record-ABI job with
  `EMF_TEST_RECORD_ABI_LIBRARY` pointing at the `8eba132` release library:
  `spec/emf/native/{abi,record_library,record_adapter,record_corpus_parity}_spec.rb`
  and `spec/emf/emr/framed_parser_spec.rb`. Result: 281 examples, 46 passed,
  234 failures, one pending. Every failure was `Errno::EPERM` at
  `spec/support/process_supervisor.rb:168`: this sandbox denies its `ps`
  invocation for RSS monitoring. The pending example requires a separately
  built snapshot library. Neither result demonstrates a parser regression;
  neither is counted as a corpus pass. No checks were disabled or weakened.
- The report inventory spec checks gem packages and exports directly from
  the manifests/Rust definitions, the upstream column against the Ruby
  record binding, and the shared-name warnings. Upstream's actual source
  exports were also compared to the table at the pinned archive revision.

This report does not modify `.github/workflows/rust.yml` or any native code.

## Recommended order for either lineage choice

The card refers to “question 1”; the two end states stated in #105 are
released engine artifacts or a pinned, synced mirror. The following covers
both without choosing on the maintainer's behalf.

Common preparation:

1. Validate and advance the record-ABI pin independently; keep the snapshot
   and record libraries identified separately throughout the transition.
2. Transfer bitmap crates/fixes and their tests upstream, then reconcile the
   two `emf` models using both corpora, diagnostic/limit tests and receipts.
3. Decide the FFI compatibility strategy before combining `emf-ffi`: preserve
   the two existing library contracts separately during migration, or add a
   versioned/namespaced successor and adapters. Do not combine colliding
   unsuffixed symbols. The gem's `Native::Abi` probes the snapshot marker
   first, so adding record markers to that library does not create a usable
   dual ABI. Test each adapter against its own signatures and handles.
4. Integrate snapshots, record bindings, fuzz targets and conformance CI on
   the common model; gate the transition on both binding suites and unchanged
   corpus behavior, with intentional policy changes reviewed explicitly.

If **released artifacts** are selected: finish common preparation upstream;
publish versioned, per-platform artifacts with explicit ABI identity and
provenance; make the gem's package/build/loader paths consume that release;
verify Ruby snapshot and record consumers and downstream rendering; then
remove the divergent vendored sources/build lane when their coverage has
moved to the engine release pipeline. Never replace the gem's snapshot
library with today's record-only binary solely because both are named
`libemf_ffi`.

If a **pinned mirror** is selected: finish common preparation in the canonical
upstream tree; document upstream → gem as the sync direction; replace the
vendored directory with an exact pinned upstream revision plus provenance;
run both adapter suites, conformance and platform packaging checks on that
revision; add a mirror-drift check; send future fixes upstream first and sync
them back by reviewed pin updates. During preparation, gem-only fixes flow
upstream before the first sync so none are overwritten.

[upstream-manifest]: https://github.com/claricle/emf-rs/blob/8eba132f972f5ce871fdca9ecd76e8ba9c281183/Cargo.toml
[upstream-fuzz]: https://github.com/claricle/emf-rs/blob/8eba132f972f5ce871fdca9ecd76e8ba9c281183/fuzz/Cargo.toml
[upstream-ffi]: https://github.com/claricle/emf-rs/blob/8eba132f972f5ce871fdca9ecd76e8ba9c281183/crates/emf-ffi/src/lib.rs
[last-error-fix]: https://github.com/claricle/emf-rs/pull/6
[typing]: https://github.com/claricle/emf-rs/pull/10
