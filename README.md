# Lodolite Brix (`ldlt-brix`)

**Lodolite Brix** is the deterministic appliance web app at
<https://brix.lodolite.studio/>. It includes 2p and 4p gaming scenarios,
multi-display missions, and the browser runtime in `web/`.

**Brix on Linux** (`crates/ldlt-brix-linux`) is an experiment and subset/build
of Brix for the Linux guest; it is **not** a replacement for Lodolite Brix. The
full Brix appliance, with its 2p and 4p gaming scenarios, remains
<https://brix.lodolite.studio/>.

Deterministic computational appliances, Rust `#![no_std]` state machines,
framebuffer interfaces, and reproducible execution across native and WebAssembly
hosts.

## Workspace Crates

- `crates/ldlt-brix-core` (`ldlt-brix-core`) — `#![no_std]` minimum common contract for deterministic computational appliances: lifecycle, explicit actions, logical ticks, observation events, typed faults, optional capabilities, and canonical state digests.
- `crates/ldlt-brix-fb` (`ldlt-brix-fb`) — minimal `no_std` RGBA8888 software framebuffer.
- `crates/ldlt-brix-desktop` (`ldlt-brix-desktop`) — desktop, window manager, themes, apps, and game frontends (internal crate).
- `crates/ldlt-brix-web` (`ldlt-brix-web`) — wasm32 C-ABI appliance host for <https://brix.lodolite.studio/> (internal crate).
- `crates/ldlt-brix-linux` (`ldlt-brix-linux`) — experimental Brix-on-Linux guest runner and virtual-GPU bridge (internal subset build; not a replacement for Lodolite Brix).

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

The browser desktop and missions (including the 2p and 4p gaming scenarios) live in `web/`. Build the WASM appliance and serve `web/` as the document root:

```sh
sh web/build.sh    # build ldlt-brix-web for wasm32-unknown-unknown
sh web/serve.sh    # http://localhost:8000/
```

`web/build.sh` writes `web/ldlt_brix_web.wasm` (running `wasm-opt -Oz` when available), and `web/serve.sh` takes an optional port argument. `web/host.js` fetches `/ldlt_brix_web.wasm` and `/missions/*` from the server root, so serve `web/` itself rather than the repository root.

The `wasm32-unknown-unknown` target is pinned by `rust-toolchain.toml`; install it with `rustup target add wasm32-unknown-unknown` if missing. The static server requires Python 3.

## License

MIT — see [LICENSE](LICENSE).
