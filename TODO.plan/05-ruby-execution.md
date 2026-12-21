# Ruby implementation and integration sequence

Status: **Integration implemented; qualification remains in progress**. Binding,
backend dispatch, mutable model adaptation and serialization are implemented.
See [binding evidence](05-ruby-binding.md) for revision-bound native checks and
remaining downstream, malformed-model and platform acceptance. The original
3–4 engineering days was a planning estimate, not a remaining-work ETA.

The existing Ruby parser is the initial behavioral oracle and remains the
fallback. Ruby implementation work is required even when decoding runs in Rust.
The [binding contract](05-ruby-binding.md) owns backend policy, ABI error mapping,
wire hydration and native ownership; the steps below identify where to apply it.

## Existing implementation

| Existing path | Current responsibility | Planned treatment |
| --- | --- | --- |
| `lib/eikogram/emf.rb` | Public parse/file/serialize/detection dispatch, autoloads and shared BinData primitives | Add internal backend dispatch while retaining entry points and binary file semantics |
| `lib/eikogram/emf/detector.rb` | EMF and standard/placeable WMF detection | Preserve detection symbols, boundaries and errors through the public API |
| `lib/eikogram/emf/emr/parser.rb` | Ruby EMF decoding, recovery, record wrapping and raw EMF+ extraction | Retain as selectable fallback and parity oracle; avoid calling it to reconstruct native results |
| `lib/eikogram/emf/emr/serializer.rb` | Header conversion, live wire bytes and trailing bytes | Preserve Ruby serialization and support mixed Ruby/native records through the shared model contract |
| `lib/eikogram/emf/model/emr/records.rb` | `WireAdapter` identity, wire access, equality, hash and visitor entry | Make lazy native construction compatible with these existing observations |
| `lib/eikogram/emf/model/emr/header.rb` | Header fields and `from_wire`/`to_wire` conversion | Construct compatible native results without losing optional layout or retained bytes |
| `lib/eikogram/emf/model/metafile.rb` | Enumerable document with frozen record/error arrays and trailing bytes | Retain classes, container behavior and raw EMF+ representation |
| `lib/eikogram/emf/visitors/dump.rb`, `lib/eikogram/emf/visitors/stats.rb` | Human-readable and record statistics consumers | Preserve dispatch, field access and output with either backend |
| `exe/emf` | Info, dump, validate, stats and round-trip commands | Exercise existing commands against both backends, preserving output and exit status |

## Ordered work

### R1 — Capture Ruby contracts before dispatch changes

Complete package 02's manifest and `spec/support/backend_parity.rb`. Extend the
existing parser, model, visitor, detector, round-trip and CLI specs with explicit
preservation assertions where the baseline lacks them. Record binary string
encoding, parse/file equivalence, serialize-file return value and filesystem
errors. Save corruption outcomes rather than assuming all inputs parse cleanly.

Exit: the unchanged Ruby implementation supplies reproducible observations,
including scalar/nested wire mutation and manually constructed models. This step
precedes the native slice and can proceed without any Rust files.

### R2 — Add dispatch and availability policy

Introduce `lib/eikogram/emf/backend.rb`, the native autoload entry and loader paths listed
in package 05. Route public parsing and serialization in `lib/eikogram/emf.rb` through the
selection layer without changing format detection or file I/O contracts. Retain
the existing eager BinData primitive registration: native records still need
actual BinData compatibility objects. This plan does not remove that dependency.

Use fresh processes in proposed `spec/eikogram/emf/native/backend_spec.rb` for environment
selection and loader failures. Assert that requiring `emf` with forced Ruby does
not load Fiddle or the native loader, then prove parsing and serialization still
work. Compare loaded features before/after the call. Auto selection may fall back
on availability failure; a native parse error must propagate without Ruby retry.
Use explicit native-call and Ruby-parser spies in focused tests to prove dispatch,
rather than accepting a passing fixture as evidence of native execution.

Exit: every selection row in package 05 has an asserted result, missing native
assets leave the Ruby path usable, and forced native fails clearly when absent.

### R3 — Adapt the first native result to existing Ruby objects

After the header/fixed/variable/raw/EOF/trailing core and ABI slice exists, add
`lib/eikogram/emf/native/backend.rb` and `lib/eikogram/emf/native/model.rb`. Construct existing
metafile/header/record objects and ordered error objects. Refactor direct `@wire`
reads in `WireAdapter` coherently with lazy access; retain repeated wire identity,
class, equality/hash, inspect, visitors and offsets. Keep record ownership alive
when callers retain a record after releasing the metafile.

Add assertions in `spec/eikogram/emf/backend_parity_spec.rb` and existing model/visitor
specs for retained records, repeated traversal, GC stress and exceptions during
construction. Assert cleanup exactly once and ensure temporary handles are freed
on failed conversion. Measure full wire traversal before expanding record groups.

Exit: the native slice is usable by existing Ruby consumers with no alternate
public model, and its complete consumption cost supports the chosen adaptation.

### R4 — Preserve serialization after edits

Apply the hybrid serialization policy from package 05 to `Eikogram::Emf.serialize` and the
native backend. Exposed wires serialize from their current cached BinData object;
unexposed records may reuse preserved native bytes. Keep existing Ruby models and
mixed record collections serializable. Retain the unsupported-model error and
header/trailing-byte behavior of `lib/eikogram/emf/emr/serializer.rb`.

Assert scalar edits, nested-array edits, unchanged sibling bytes, header
conversion, unknown records and reparsed output in the parity harness. Include
multiple serialize calls after successive edits: reading a wire once must not
freeze later output. Do not update length/header fields differently from the Ruby
baseline without an explicit compatibility decision and regression.

Exit: unchanged fixtures round-trip byte-for-byte and supported edits have the
same observable result through Ruby and native backends.

### R5 — Verify consumer behavior and document use

Run existing CLI, visitor and round-trip checks in each forced backend, then the
pinned `emfsvg` golden suites from package 02. Extend `README.adoc` with backend
selection, fallback behavior and supported platform/capability information only
after those behaviors exist. Coordinate the gemspec and clean-install checks with
[platform delivery](08-platform-delivery.md). New WMF/EMF+
fallback models/parsers remain tracked in [format extension](09-format-extension.md),
not implied complete by the EMF integration.

Exit: public documentation matches tested behavior, existing consumers retain
their results, and required platform/backend evidence is linked in
[progress](10-progress.md).

## Planned verification

After proposed specs and the native library exist, run from the repository root:

```sh
EMF_BACKEND=ruby bundle exec rspec spec/eikogram/emf/backend_parity_spec.rb spec/eikogram/emf/native/backend_spec.rb spec/eikogram/emf/model spec/eikogram/emf/detector_spec.rb spec/eikogram/emf/visitors_spec.rb spec/eikogram/emf/cli_spec.rb spec/eikogram/emf/round_trip_spec.rb
EMF_BACKEND=native bundle exec rspec spec/eikogram/emf/backend_parity_spec.rb spec/eikogram/emf/native/backend_spec.rb spec/eikogram/emf/model spec/eikogram/emf/detector_spec.rb spec/eikogram/emf/visitors_spec.rb spec/eikogram/emf/cli_spec.rb spec/eikogram/emf/round_trip_spec.rb
EMF_BACKEND=auto bundle exec rspec spec/eikogram/emf/native/backend_spec.rb
```

The selection spec sets each case's subprocess environment explicitly, independent
of the suite's parent override. Native-dependent integration cases require a
usable library and must fail clearly if it is absent. Ruby availability tests
must pass with the native assets removed. These are future acceptance commands;
this planning PR has not implemented or run them.

## Implemented checkpoints and remaining acceptance

Backend selection, setup-only fallback, direct native model hydration and lazy
mutable wires are implemented. Preservation controls in
`spec/eikogram/emf/backend_parity_spec.rb`, `spec/eikogram/emf/native/backend_spec.rb`,
`spec/eikogram/emf/native/adapter_spec.rb` and `spec/eikogram/emf/native/lazy_wire_spec.rb` exercise
these contracts. They do not establish every R1–R5 exit condition.

PR #33 adds compatible classes for the remaining registered opaque record
families without parsing their bodies again through the Ruby parser. Its composed
adapter/EMF+ stream/object-table/link check passed 132 examples with zero failures
(seed 47027), using an actual release native library. Standalone Rust corpus
identity is recorded in [03](03-rust-core.md). Complete Ruby/native valid-corpus
observations, visitor/CLI parity, corrupted-input equivalence and the pinned
downstream native golden suite remain acceptance work; do not infer them from
the adapter examples or unchanged Rust serialization alone.

### Current Ruby public API acceptance

At source `7be55ce3f6d75d52c269071508330ef8fabaf0c7`, the forced-Ruby
public API, backend-selection, model, detector and visitor checks passed
**64 examples, 0 failures** (seed 40715; 3.61 seconds). Both native library
environment paths were cleared. The checks include binary file API behavior,
scalar/nested/array mutation after prior serialization, sibling preservation,
fresh-process availability and controlled no-retry error propagation.

Exact command, source revision, log digest and remaining scope are recorded in
`/private/tmp/emf-execution/p05-current-ruby-public/result.json`; output is
`rspec.log` in the same directory. This does not establish final-head native
execution, complete corpus/CLI equivalence, downstream native golden behavior
or installed-platform acceptance. Those R1–R5 gates remain open.

### Native and Ruby public-consumer checkpoint

At `ba7a0ed4cd077ae9c55e1b6595974302700a1d5e`, the public API, model,
detector, visitor and CLI suite passed **60 examples, 0 failures** under forced
native execution. The same paths plus backend selection passed **75 examples,
0 failures** under forced Ruby execution with the native library override cleared.
Backend availability checks run separately from the forced-native suite because
their subprocesses inherit the library environment.

The instrumented forced-backend consumer suite passed **42 examples, 0 failures**.
For EMF, standard WMF and placeable WMF it verifies CLI info, dump, stats,
validate and round-trip behavior, Stats/Dump visitor results, byte-identical
round-trip files and actual parser dispatch without native-to-Ruby fallback.
It also checks deterministic corrupt-input errors and nonzero CLI status.
All three runs use seed 48328. The library was built from
`d3588c5d8f590233c125e5aa97fb4ad53056a5cd`; intervening changes affect only
Alpine bootstrap and test expectations, not production parser/binding inputs.

Evidence: `/private/tmp/emf-execution/p05-public-native-ba7a0ed/result.json`
records source identity, library identity and log digests. The first consumer
attempt was blocked by sandbox access to the process monitor; the bounded rerun
with monitoring enabled passed. No build or install was needed. This checkpoint
does not establish complete valid/corrupt corpus equivalence or pinned downstream
native golden acceptance; those R1–R5 conditions remain open.

### Pinned downstream native golden acceptance

At clean source `6669366b4946c825b40e0b514a3b7cb5ad59571e`, pinned emfsvg
`101356dcf673841fda0693076131bca7a0f34948` converted all **208 selected valid
fixtures with exact golden SVG equality and zero failures**, using the retained
native library built from `d3588c5d8f590233c125e5aa97fb4ad53056a5cd`.
Both byte-input and file-input conversions verify golden bytes; input and golden
SHA-256 identities were independently checked after the run. The pinned consumer's
focused round-trip/builder checks also passed 13 examples with zero failures.

The sequential fixture children had 60-second deadlines, 1 GiB RSS limits and
4 MiB output limits. Evidence and exact commands are retained in
`/private/tmp/emf-execution/downstream-current-native/` (`goldens.json`,
`goldens-run.json`, `goldens-audit.json` and `focused.log`). The historical fixture
manifest's parser digest differs from this source: this result qualifies the
selected downstream goldens, not the complete current parse/recovery inventory.
One measured sample per stage establishes correctness, not a calibrated timing
baseline. The slowest recorded file conversion was test-031 at 2.316 seconds;
the issue's under-one-second target remains open. Current-source complete corpus,
required CI and the remaining R1–R5 acceptance conditions remain open.
