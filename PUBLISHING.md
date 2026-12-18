# Publishing Policy

`ldlt-brix` follows the `ldlt-gpu` publication contract:

- **Owner**: Jarad Peckenpaugh (`jpeckenpaugh`)
- **License**: MIT
- **MSRV**: Rust 1.70 (edition 2021)
- **Tags**: Package-specific tags such as `ldlt-brix-core-v0.1.0`

## Dependency Order

1. `ldlt-brix-core` (zero dependencies, `#![no_std]`)
2. `ldlt-brix-fb` (when independently usable)
3. `ldlt-brix-direct` (after native and Wasm parity)

Internal crates (`ldlt-brix-desktop`, `ldlt-brix-web`, `ldlt-brix-linux`, future `ldlt-brix-host`) are marked `publish = false`.

## Pre-Release Gates

```sh
cargo fmt --all -- --check
cargo check --workspace --locked
cargo check -p ldlt-brix-core --target wasm32-unknown-unknown --no-default-features --locked
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
cargo doc --workspace --no-deps --locked
cargo package -p ldlt-brix-core --locked
cargo package -p ldlt-brix-core --list
cargo publish -p ldlt-brix-core --dry-run --locked
```

PR CI runs with `contents: read` permissions and holds no publish credentials.
