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

## Web Development

The browser desktop lives in `web/`. Build the WASM appliance and serve `web/` as the document root:

```sh
sh web/build.sh    # build ldlt-brix-web for wasm32-unknown-unknown
sh web/serve.sh    # http://localhost:8000/
```

`web/build.sh` writes `web/ldlt_brix_web.wasm` (running `wasm-opt -Oz` when available), and `web/serve.sh` takes an optional port argument. `web/host.js` fetches `/ldlt_brix_web.wasm` and `/missions/*` from the server root, so serve `web/` itself rather than the repository root.

The `wasm32-unknown-unknown` target is pinned by `rust-toolchain.toml`; install it with `rustup target add wasm32-unknown-unknown` if missing. The static server requires Python 3.

## License

MIT — see [LICENSE](LICENSE).
