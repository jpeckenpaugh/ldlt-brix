# Lodolite Brix (`ldlt-brix`)

Deterministic computational appliances, Rust `#![no_std]` state machines, framebuffer interfaces, and reproducible execution across native and WebAssembly hosts.

## Workspace Crates

- `crates/ldlt-brix-core` (`ldlt-brix-core`) — `#![no_std]` minimum common contract for deterministic computational appliances: lifecycle, explicit actions, logical ticks, observation events, typed faults, optional capabilities, and canonical state digests.

## Verification

```sh
cargo fmt --all -- --check
cargo check --workspace --locked
cargo check -p ldlt-brix-core --target wasm32-unknown-unknown --no-default-features --locked
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
cargo doc --workspace --no-deps --locked
```

## License

MIT — see [LICENSE](LICENSE).
