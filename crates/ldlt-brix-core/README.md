# ldlt-brix-core

`#![no_std]`, zero-dependency core contract for deterministic Lodolite Brix computational appliances.

## Scope

- Initialization configuration (`InitConfig`) and contract versioning (`CONTRACT_VERSION`)
- Ordered actions and deterministic `step` semantics (failed steps do not mutate state)
- Explicit logical tick advancement (`advance_tick`) separate from display updates
- Observable events (`Event`)
- Typed faults (`Fault`) distinguishing unsupported operations, malformed inputs, and incompatible versions
- Optional capabilities (`Capabilities`) for presentation, snapshots, and inspection
- Canonical byte serialization and deterministic `StateDigest` (`CanonicalHasher`, FNV-1a 64-bit)

## Lean specification starter

The Mathlib-free Lean 4 starter in `lean/` (`leanprover/lean4:v4.37.1`)
mirrors this `#![no_std]` contract without changing the crate: version
validation (`InitConfig.validate` exact `Ok`/fault characterization),
`Fault`, `Capabilities.none`/`all`, `Event`, `Appliance` default
snapshot/restore returning `UnsupportedOperation`, FNV-1a 64
`CanonicalHasher` (version prefix, little-endian `u16`/`u32`/`u64`/`i64`
bytes, concrete digests), and the counter test appliance (checked `i64`
overflow, zero rejection, tick overflow, reset, state digest). It is a
specification plus kernel-checked theorems and finite runtime checks, **not**
a Rust refinement proof (no Aeneas/Charon); desktop, wasm, renderer,
framebuffer, and GLES behavior are deferred. Run `make lean-test` from the
repository root; see `lean/README.md` for model caveats and pinned hashes.

## License

MIT — see [LICENSE](LICENSE).
