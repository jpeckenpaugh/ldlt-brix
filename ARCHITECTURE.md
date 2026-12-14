# Architecture

`ldlt-brix` defines how a deterministic computational appliance operates. It is paired with `ldlt-kiln` (the build, packaging, simulation, and verification toolchain), and no Brix runtime crate depends on Kiln.

## Layers

1. **Brix Core (`ldlt-brix-core`)**: `#![no_std]`, zero-dependency contract for deterministic state machines. Knows nothing about the desktop, CPU, framebuffer, application rules, browser, or Kiln.
   - Explicit initialization configuration (`InitConfig`) and initial state
   - Ordered actions and deterministic `step` semantics (failed steps do not mutate state)
   - Logical tick advancement (`tick`) separate from display updates
   - Observable events (`Event`)
   - Typed faults (`Fault`) distinguishing unsupported operations, malformed inputs, and incompatible versions
   - Optional capabilities (`Capabilities`) for presentation, snapshots, and inspection
   - Canonical state serialization and deterministic digest (`StateDigest`, FNV-1a 64-bit over canonical bytes with semantic version tags — never hashing raw Rust struct memory)

2. **Future Workspace Members**:
   - `ldlt-brix-fb`: Pixel buffers, formats, stride, clipping, drawing primitives, and text rendering
   - `ldlt-brix-direct`: Direct guest integration and deterministic dispatch
   - `ldlt-brix-desktop`: Reference desktop, window manager, themes, and launcher (internal)
   - `ldlt-brix-web`: Wasm exports, linear-memory staging, and ABI compatibility (internal)
   - `ldlt-brix-host`: Session orchestration and native runner (internal)

The real ARM/Linux stack lives in the separate [`jpeckenpaugh/ldlt-arm`](https://github.com/jpeckenpaugh/ldlt-arm) repository (`ldlt-arm-linux`, `ldlt-arm-linux-wasm`, `rbrix`).
