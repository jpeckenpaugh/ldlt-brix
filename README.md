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

### Lean specification starter (`lean/`)

`lean/` is a small Mathlib-free Lean 4 package pinned to
`leanprover/lean4:v4.37.1` (zero external dependencies). It specifies and
machine-checks finite facts about the `ldlt-brix-core` `#![no_std]` contract
(version validation, capabilities, default snapshot/restore behavior,
canonical FNV-1a 64 hashing, and the counter test appliance) and the
`ldlt-brix-linux` 16-byte input-ring protocol (decoding, sink dispatch, and
`result_changed`).

This is a specification plus kernel-checked theorems and finite runtime checks,
**not** a Rust refinement proof (no Aeneas/Charon extraction). Desktop, wasm,
renderer, framebuffer, and GLES behavior are not covered; framebuffer work is
explicitly deferred. `ldlt-brix-core` remains the zero-dependency `#![no_std]`
contract, and `crates/ldlt-brix-linux` remains the experimental Brix-on-Linux
subset/build runner, not a replacement for Lodolite Brix at
<https://brix.lodolite.studio/> and its 2p/4p gaming scenarios.

```sh
make lean-test            # build, run verify (80 runtime checks), provenance check, audit
rm -rf lean/.lake && env PATH="/usr/bin:/bin" make lean-test
```

Individual targets are `lean-build`, `lean-verify`, `lean-contract-check`, and
`lean-audit`. See `lean/README.md` for the model scope, pinned source hashes,
and honest gaps.

## Web Development

The browser desktop and missions (including the 2p and 4p gaming scenarios) live in `web/`. Build the WASM appliance and serve `web/` as the document root:

```sh
sh web/build.sh    # build ldlt-brix-web for wasm32-unknown-unknown
sh web/serve.sh    # http://localhost:8000/
```

`web/build.sh` writes `web/ldlt_brix_web.wasm` (running `wasm-opt -Oz` when available), and `web/serve.sh` takes an optional port argument. `web/host.js` fetches `/ldlt_brix_web.wasm` and `/missions/*` from the server root, so serve `web/` itself rather than the repository root.

The `wasm32-unknown-unknown` target is pinned by `rust-toolchain.toml`; install it with `rustup target add wasm32-unknown-unknown` if missing. The static server requires Python 3.

## Linux / OpenCode relay bridge

With a sibling [`ldlt-arm`](../ldlt-arm) checkout (boot assets, `rbrix`, and
the 3.19 network-enabled DTB), the `linux-*` targets in this repo build, boot,
and check the Brix-on-Linux guest images. The OpenCode chat experiment adds two
host-side targets:

```sh
cp .env.example .env          # once; add OPENCODE_API_KEY and chmod 600 .env
make opencode-relay           # terminal 1: relay + serves /oc.sh on 127.0.0.1:8765
make opencode-boot            # terminal 2: boot Linux 3.19.8 with user networking
```

`make opencode-boot` boots Linux 3.19.8 with user networking, automatically
configures `eth0` as `10.0.2.15/24` with gateway `10.0.2.2`, fetches
`/tmp/oc.sh` from the host relay, and launches the interactive client. The
client streams responses as they arrive via the relay's
`/relay/stream/go/openai/v1/chat/completions` endpoint by default
(`OPENCODE_TRANSPORT=stream`); use `OPENCODE_TRANSPORT=http make opencode-boot`
for the original one-shot HTTP behavior. `opencode-boot` launches the guest
`oc.sh` in its basic ANSI TUI by default: main pane on the left, sidebar on the
right, and a bottom input dock (`OPENCODE_UI=plain` restores the linear output).
Agent mode is on by default (`OPENCODE_AGENT=1`): the model can call trusted
root shell/file tools (`shell`, `write_file`, `read_file`, `list_dir`) in
`/root/work`; set `OPENCODE_AGENT=0` for plain chat. In the client, `/shell`
drops into an interactive shell in `/root/work`; `exit` returns to `oc.sh`.
The API key stays in the
gitignored host `.env` and is added by the relay; it is never sent to the guest
or committed.

To test the same `oc.sh` client inside a browser wasm session, keep the relay
running and use:

```sh
make opencode-wasm-serve      # builds the wasm console and serves it locally
```

Then open <http://localhost:8080/linux/?opencode=1>. Add
`&variant=alpine` to run the same `oc.sh` session on the Alpine rootfs instead
of the generic BusyBox initramfs. By default the page boots the generic 3.19
BusyBox initramfs, installs the virtio-net NIC with a browser fetch-backed
user-mode network (`web/linux/net.js`), proxies the relay through the local dev
server, configures `eth0`, and automatically downloads and starts `oc.sh`.
Append `&ocui=plain` for linear output instead of the TUI; override the port
with `OPENCODE_WASM_PORT=9000`. Browser snapshots are disabled in this test
mode because the in-memory network state is not part of a VM snapshot.

The same relay also exposes an `/alpine/*` GET/HEAD mirror proxy
(`OPENCODE_ALPINE_MIRROR`, default `https://dl-cdn.alpinelinux.org/alpine`),
and `opencode-wasm-serve.mjs` forwards it alongside `/relay/*`, `/oc.sh`, and
`/health`. That powers the browser Alpine variant at
<http://localhost:8080/linux/?kernel=3.19&variant=alpine>, where guest `apk`
repositories point at `http://10.0.2.2:8765/alpine/v3.19/...`.

The manual guest commands remain available as a fallback:

```sh
ifconfig eth0 10.0.2.15 netmask 255.255.255.0 up
route add default gw 10.0.2.2
wget -O /tmp/oc.sh http://10.0.2.2:8765/oc.sh
chmod +x /tmp/oc.sh
/tmp/oc.sh
```

## License

MIT — see [LICENSE](LICENSE).
