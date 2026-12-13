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

## License

MIT — see [LICENSE](LICENSE).
