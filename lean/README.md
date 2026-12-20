# Brix Lean 4 verification starter

Small, Mathlib-free Lean 4 starter for the deterministic appliance contract in
`crates/ldlt-brix-core` (`#![no_std]`) and the experimental Brix-on-Linux input
protocol in `crates/ldlt-brix-linux/src/protocol.rs`. Pinned toolchain:
`leanprover/lean4:v4.37.1` (`lean/lean-toolchain`). Zero external packages, no
Mathlib, no Rust extraction (no Aeneas/Charon).

Full **Lodolite Brix** is the deterministic appliance web app at
<https://brix.lodolite.studio/>, including its 2p and 4p gaming scenarios,
multi-display missions, and browser runtime in `web/`. **Brix on Linux**
(`crates/ldlt-brix-linux`) is an experiment and subset/build for the Linux
guest; it is **not** a replacement for Lodolite Brix. The full Brix appliance
remains <https://brix.lodolite.studio/>.

## Scope honesty

This package is a **specification plus kernel-checked proofs and finite
runtime checks**, not a formal Rust refinement proof: no theorem ties compiled
Rust to these definitions. The Rust unit tests and this starter separately
check the same contract and protocol surface.

Covered here:

- `ldlt-brix-core` contract types/validation, capabilities, events, default
  snapshot/restore behavior, canonical FNV-1a 64 hashing, and the `Counter`
  test appliance (including checked `i64`/`u64` overflow paths and state
  digests).
- `ldlt-brix-linux` 16-byte input records: kind constants, exact decoding and
  `none` conditions, little-endian signed `i16`/`i32` values, reserved bytes
  ignored, sink dispatch returning the sink method's boolean, and
  `result_changed` membership.

Explicitly deferred / not covered:

- Rust-to-Lean refinement or extraction for any crate.
- Desktop, wasm host ABI, web appliance, renderer, GPU bridge, GLES, and
  framebuffer behavior (framebuffer support is deferred; this slice does not
  touch `crates/ldlt-brix-fb` or the linux runner implementation).
- Runtime/platform behavior in `ldlt-brix-linux` beyond the pure
  `src/protocol.rs` helpers (ring polling, `/dev/mem`, commit sequencing, and
  the desktop event loop are not modeled).

## Layout

| Path | Contents |
|---|---|
| `lean-toolchain`, `lakefile.lean`, `lake-manifest.json`, `.gitignore` | Pinned `leanprover/lean4:v4.37.1`; zero-dependency Lake package (`Brix` library + `verify` executable); ignores `.lake/`. |
| `Brix.lean` | Root module importing `Brix.Contract`, `Brix.CanonicalHash`, `Brix.Counter`, `Brix.LinuxInput`. |
| `Brix/Contract.lean` | `ContractVersion` (`UInt16 × UInt16 × UInt16`), `CONTRACT_VERSION = (0,1,0)`, `InitConfig` (`UInt64` seed, `UInt32` tick rate), `Fault`, `Capabilities.none/all`, `Event`, `StateDigest`, and the `Appliance` class with default snapshot/restore returning `UnsupportedOperation`. Proves exact `InitConfig.validate` `Ok` and error characterizations (version mismatch wins with `{expected, found}`, then zero tick rate -> `MalformedInput`), `new` targets `CONTRACT_VERSION`, and capability field equalities. |
| `Brix/CanonicalHash.lean` | `OFFSET_BASIS`, `PRIME`, `fnvStep`, explicit little-endian byte encoders for `UInt16`/`UInt32`/`UInt64`/`Int64`, and `Hasher` with `new`, `writeByte`, `writeBytes`, `writeU16`, `writeU32`, `writeU64`, `writeI64`, `finish` plus `WellFormed` (`state < 2^64`). Proves byte-fold/nil/cons/append laws, exact little-endian byte forms, version prefix `[0,0,1,0,0,0]`, concrete byte vectors, order sensitivity, and concrete digests. |
| `Brix/Counter.lean` | `CounterAction`, `CounterEvent`, `CounterAppliance` (`config`, `tick`, `value`), checked `u64`/`i64` addition, `init`, `step`, `advanceTick`, `reset`, `stateDigest`, and its `Appliance` instance. Proves universal properties of the three Rust counter tests plus checked-overflow lemmas and concrete vectors. |
| `Brix/LinuxInput.lean` | `KIND_KEY=1`, `KIND_POINTER_MOVE=2`, `KIND_POINTER_CLICK=3`, `KIND_POINTER_LEAVE=4`, `RECORD_LEN=16`, `InputEvent`, `decodeInputRecord`, `InputSink`, `dispatchInput`, `resultChanged`. Proves exact decoding for kinds 1–4, exact `none` characterization, reserved-byte irrelevance, signed little-endian formulas, dispatch method/boolean matching, `resultChanged` true iff code in `{1,2,3,5}`, and all five Rust protocol test vectors. |
| `Verify.lean` | `verify` executable with **80 runtime checks** covering constants, contract/capabilities/defaults, hasher vectors/digests, counter states/overflows/reset, and input decoding/dispatch/result codes. Prints `verify: all 80 runtime checks passed` or exits nonzero. |
| `scripts/check_brix_provenance.py` | Stdlib-only provenance checker. Pins SHA-256/byte counts and 36 critical source excerpts for `crates/ldlt-brix-core/src/lib.rs` and `crates/ldlt-brix-linux/src/protocol.rs`, and checks `provenance_report.json`. Supports `--check`. |
| `scripts/provenance_report.json` | Deterministic provenance report (pinned source hashes/byte counts/excerpt counts, toolchain, Lean constants). |
| `../Makefile`, `../.github/workflows/lean.yml` | Root targets `lean-build`, `lean-verify`, `lean-contract-check`, `lean-audit`, `lean-test`; CI workflow pinned to `leanprover/lean-action` v1 commit `841eaf6e2f0625d0822542fb7d8c2ebde453927c`. |

## Commands

From the repository root (the Makefile prepends `$HOME/.elan/bin` to `PATH`):

```sh
make lean-build           # local Lake build
make lean-verify          # build + lake exe verify (80 checks)
make lean-contract-check  # python3 lean/scripts/check_brix_provenance.py --check
make lean-audit           # grep lean/**/*.lean for forbidden proof tokens
make lean-test            # lean-verify + lean-contract-check + lean-audit
rm -rf lean/.lake && env PATH="/usr/bin:/bin" make lean-test
```

Direct commands:

```sh
cd lean
PATH="$HOME/.elan/bin:$PATH" lake build
PATH="$HOME/.elan/bin:$PATH" lake exe verify
python3 scripts/check_brix_provenance.py --check
```

`check_brix_provenance.py` pins the source hashes/bytes and required excerpts,
and requires `scripts/provenance_report.json` to match the regenerated report
byte-for-byte; editing either Rust source without updating the pinned checker
and report fails `--check`. Run `python3 lean/scripts/check_brix_provenance.py`
without `--check` to regenerate the report after an intentional source update.

## Proved claims

The package currently contains **131 `theorem` declarations** (all public; no
private theorems), all checked by the Lean kernel without Mathlib or external
packages. There are no `sorry`/`admit`/`native_decide` tokens or custom axioms
in `lean/**/*.lean`.

### Contract (`Brix.Contract`)

- `validate_version_mismatch`: version mismatch wins (even with zero tick rate)
  and returns `IncompatibleVersion { expected := CONTRACT_VERSION, found := c.contractVersion }`.
- `validate_tick_zero`: matching version + zero tick rate returns `MalformedInput`.
- `validate_ok_iff`: `c.validate = .ok () ↔ c.contractVersion = CONTRACT_VERSION ∧ c.tickHz ≠ 0`.
- `validate_error_iff`: exact partition of the two error cases.
- `new_contractVersion`, `new_validate_iff`, `new_validate_zero`: `InitConfig.new`
  targets `CONTRACT_VERSION` and keeps the nonzero-tick characterization.
- `Capabilities.none_fields`, `all_fields`, `eq_none_iff`, `eq_all_iff`: exact
  presentation/snapshots/inspection fields.
- `Appliance.defaultSnapshot_eq`, `defaultRestore_eq`: default snapshot/restore
  return `UnsupportedOperation`; restore leaves the appliance unchanged.

### Canonical hash (`Brix.CanonicalHash`)

- Constants `OFFSET_BASIS = 0xcbf29ce484222325`, `PRIME = 0x0100000001b3`.
- `u16Bytes_exact`, `u32Bytes_exact`, `u64Bytes_exact`, `i64Bytes_exact`:
  explicit little-endian byte decompositions (two's-complement bits for `i64`).
- `writeBytes_nil`, `writeBytes_cons`, `writeBytes_append`: byte folding is
  sequential and appended lists fold left-to-right.
- `versionPrefix_bytes`: `(0,1,0)` as three little-endian `u16`s is
  `[0,0,1,0,0,0]`; `new_eq_versionPrefix` connects `Hasher.new` to the FNV fold
  over those bytes.
- `WellFormed` (`state < 2^64`) is preserved by `writeByte`/`writeBytes`, and
  `Hasher.new` is well-formed.
- Concrete vectors: `u16 0x0102 -> [2,1]`, `u32 0x01020304 -> [4,3,2,1]`,
  `u64 0x0102030405060708 -> [8,7,6,5,4,3,2,1]`, `i64 -1 -> eight 0xff`,
  `i64 -2 -> [254,255,...]`, `i64 min -> [0,0,0,0,0,0,0,128]`.
- `byte_order_sensitivity`: folding `[1,2]` differs from `[2,1]`.
- Concrete digests (independently checked with Python and standalone Rust):
  - empty hasher (version prefix only): `4029121816200459436`
    (`0x37ea50f1d367b4ac`);
  - sample `writeByte 0xab`, `writeU32 0x11223344`,
    `writeU64 0x0102030405060708`, `writeI64 -2`:
    `7497046844489874588` (`0x680adc624e483c9c`).

### Counter (`Brix.Counter`)

- `checkedAddU64` / `checkedAddI64`: exact range characterizations,
  `none ↔` overflow/underflow, and result `toNat`/`toInt` values when in range.
- `init_ok_iff`, `init_eq_ok_of_validate`, `init_eq_error_of_validate`: exact
  initialization contract.
- `step_error_leaves_state`, `step_error_preserves_tick_and_digest`: failed
  steps (`RejectZero` or overflowing `Add`) leave the appliance unchanged,
  including tick and digest.
- `step_add_overflow`: proves the `MalformedInput` error; `step_add_some`
  proves the `Added` event and value update.
- `advanceTick_success`, `advanceTick_overflow_iff`,
  `advanceTick_error_leaves_state`: successful tick increments and returns
  `Ticked`; overflow (`u64::MAX`) returns `InvalidState` with no mutation.
- `reset_restores_initial_state`, `reset_restores_initial_digest`: reset
  restores initial tick/value and digest.
- `deterministic_init_step_digest`, `deterministic_advance_tick`,
  `stateDigest_eq_of_fields`: deterministic step/digest equalities for
  identical configurations/actions.
- `counter_snapshot_unsupported`, `counter_restore_unsupported`,
  `counter_default_snapshot`, `counter_default_restore`: contract default laws
  instantiate on the counter.
- Concrete vectors mirroring the three Rust tests (`42/60` seed/tick and
  `7/60` reset) pin digests `7625309789371745136` (initial 42),
  `3160678975436566318` (after `Add(10)` -> 52), `13558456447287934767`
  (after tick -> 1), `6911278524610520576` (initial 7), and
  `7327992999443774762` (after `Add(5)` + tick).

### Linux input protocol (`Brix.LinuxInput`)

- Exact constants and `RECORD_LEN = 16`.
- `decodeInputRecord_short`, `decodeInputRecord_allZero`,
  `decodeInputRecord_unknownKind`, and complete
  `decodeInputRecord_none_iff`: `none` iff shorter than 16 bytes, all-zero
  record, or nonzero record with unknown kind.
- `decodeInputRecord_key`, `decodeInputRecord_pointerMove`,
  `decodeInputRecord_pointerClick`, `decodeInputRecord_pointerLeave`: exact
  field extraction, including `decodeI16LE_toInt` / `decodeI32LE_toInt`
  little-endian signed formulas and `allZeroRecord_eq_true_iff`.
- `decodeInputRecord_reserved_irrelevant`: changing bytes outside the first 12
  (in particular reserved bytes 12..15) cannot change decoding for the same
  length class; concrete reserved-nonzero vectors confirm it.
- `int16AsInt32_toInt`, `uint8AsInt32_toInt`: Rust-style sign/zero extension
  for sink arguments.
- `dispatchInput_*` and `dispatchInput_result_matches_sink`: each event routes
  to the matching sink method and returns that method's boolean.
- `resultChanged_true_iff` / `resultChanged_false_iff`: true iff
  `rc.toInt ∈ {1,2,3,5}`.
- All five Rust protocol tests as concrete theorem vectors (key `33/5`, move
  `(123,-45)`, click `(799,599)`, leave, zero/empty/15-byte/kind-99/kind-0
  ignored, mock sink call sequence, result code table), plus negative
  `i16`/`i32` and boundary vectors.

## Model notes and caveats

- **Bit widths:** contract versions use real `UInt16` triples, configuration
  uses `UInt64` seed / `UInt32` tick rate, and counter values/actions use
  `Int64` with checked range operations. Hasher state is represented as a
  `Nat` reduced modulo `2^64` after every byte; `Hasher.WellFormed` and
  `writeBytes_wellFormed` track the bound. `StateDigest.value` is the bounded
  `Nat` digest. Signed `i16`/`i32`/`i64` bytes use two's-complement bit
  patterns.
- **Functional mutation:** Rust `&mut self` methods are modeled as functions
  returning an updated state alongside the Rust-style `Except` result; error
  branches return the original state explicitly.
- **Input slices:** `recordByte` zero-pads via `getD`, but `decodeInputRecord`
  first checks `bytes.length < 16`; all-zero checks read the first 16 bytes,
  matching `bytes.get(..16)?` and `rec.iter().all(|&b| b == 0)`.
- **`Except` equality:** core Lean does not provide `DecidableEq (Except ε α)`,
  so the starter defines a local instance in `Brix.Contract` for concrete
  checks.

## Pinned hashes

| Artifact | SHA-256 | Bytes |
|---|---|---:|
| `crates/ldlt-brix-core/src/lib.rs` | `beb139f17590c35805d0f92c69ee6d31a15267f2ee4227427d7622d5e95c596d` | 11577 |
| `crates/ldlt-brix-linux/src/protocol.rs` | `eb1901662226b9d8c7aef4dfb3f83cc741ed97cd1d7a0da7c2b914b933b7f5d1` | 6708 |
| `lean/scripts/check_brix_provenance.py` | `5bfb9dbdd09eccfb471733c927546a1d83de8bc62346873be394f39385792644` | 5651 |
| `lean/scripts/provenance_report.json` | `a653ce48606009c668d66fbeeb86398e73af6d706f7381f82c73f32560a90f95` | 785 |

The provenance checker pins the two Rust sources by hash/byte count and
required excerpt text (36 excerpts total), and requires the report to match.
The original `docs/provenance.md` is left unchanged.

## Trust assumptions and honest gaps

- Trusted base: Lean 4.37.1 kernel/toolchain via elan and Python 3 standard
  library for the provenance checker. No Mathlib, no external Lake packages,
  no custom axioms, and no `sorry`/`admit`/`native_decide` in Lean sources.
- No Rust refinement: the Lean model is hand-written from the Rust source and
  cross-checked on concrete vectors/digests; it does not prove the Rust
  implementation refines the Lean definitions.
- Concrete digest literals were cross-checked with an independent stdlib
  Python FNV-1a 64 computation and a standalone `rustc` program using the
  `ldlt-brix-core` source functions. `cargo test --workspace --locked --offline`
  is not part of `lean-test` and may be blocked in offline environments by
  absent desktop-only dependencies (such as `ldlt-checkers`); this starter does
  not alter Cargo files or Rust tests.
- Deferred scope: framebuffer (`crates/ldlt-brix-fb` is untouched and
  framebuffer behavior is deferred), desktop/window manager, wasm/web host,
  renderer/GLES, Linux GPU bridge/ring polling, and any platform-specific
  `usize`/memory behavior.
