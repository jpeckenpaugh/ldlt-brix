# Provenance

This repository (`jpeckenpaugh/ldlt-brix`) starts with a clean history from the initial bootstrap commit.

| Item | Origin | Commit / Version | License | Notes |
| --- | --- | --- | --- | --- |
| Workspace & CI conventions | `jpeckenpaugh/ldlt-gpu` | Local precedent | MIT | Virtual workspace, release profile, read-only PR CI |
| `ldlt-brix-core` | Original implementation | `0.1.0` | MIT | `#![no_std]` deterministic appliance contract |
| `ldlt-brix-desktop` | `wasm-fb-livive-net/v2` | `f54504d6bc02ce4757c830f05590f28aa843dd38` | MIT | Ported `v2` desktop, window manager, themes, and apps |
| `ldlt-brix-arm` | Original `#![no_std]` adapter | `0.1.0` | MIT | Models instruction/cycle budget step with observation boundary; `arm-rs-livive-net` has no root `LICENSE` file (README notes default copyright applies) while `rust/*/Cargo.toml` declare `MIT OR GPL-2.0-only` and `rbrix` is a binary runner depending on published `ldlt-arm-core`, `ldlt-arm-devs`, `ldlt-arm9p` (`0.1.0`) |
