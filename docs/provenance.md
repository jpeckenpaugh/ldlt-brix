# Provenance

This repository (`jpeckenpaugh/ldlt-brix`) starts with a clean history from the initial bootstrap commit.

| Item | Origin | Commit / Version | License | Notes |
| --- | --- | --- | --- | --- |
| Workspace & CI conventions | `jpeckenpaugh/ldlt-gpu` | Local precedent | MIT | Virtual workspace, release profile, read-only PR CI |
| `ldlt-brix-core` | Original implementation | `0.1.0` | MIT | `#![no_std]` deterministic appliance contract |
| `ldlt-brix-desktop` | `wasm-fb-livive-net/v2` | `f54504d6bc02ce4757c830f05590f28aa843dd38` | MIT | Ported `v2` desktop, window manager, themes, and apps |

ARM/Linux integration is developed in the separate `jpeckenpaugh/ldlt-arm` repository (`ldlt-arm-linux`, `ldlt-arm-linux-wasm`, `rbrix`). That integration is the experimental **Brix on Linux** subset/build of Lodolite Brix; it is not a replacement for the full Lodolite Brix web appliance at <https://brix.lodolite.studio/> (which includes the 2p and 4p gaming scenarios).
