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

2. **Other Workspace Members**:
   - `ldlt-brix-fb`: Pixel buffers, formats, stride, clipping, drawing primitives, and text rendering
   - `ldlt-brix-desktop`: Reference desktop, window manager, themes, apps, and game frontends (internal)
   - `ldlt-brix-web`: Wasm exports, linear-memory staging, and ABI compatibility for <https://brix.lodolite.studio/> (internal)
   - `ldlt-brix-linux`: Experimental Linux guest runner for **Brix on Linux**, a subset/build of Lodolite Brix (not a replacement for the full web appliance and its 2p/4p gaming scenarios)
   - Future: `ldlt-brix-direct` and `ldlt-brix-host`

3. **Lean 4 Specification Starter (`lean/`)**: A separate, Mathlib-free Lean
   package pinned to `leanprover/lean4:v4.37.1` (no external dependencies)
   modelling the `ldlt-brix-core` contract (version validation, capabilities,
   faults/events, default snapshot/restore, FNV-1a 64 canonical hashing, and the
   counter test appliance) and the `ldlt-brix-linux` 16-byte input protocol
   (`decode_input_record`, `dispatch_input`, `result_changed`). It contains
   kernel-checked definitions/theorems plus finite runtime checks. It is **not**
   Rust refinement: no theorem ties compiled Rust to the Lean model (no
   Aeneas/Charon extraction), and desktop, wasm, renderer, framebuffer, and
   GLES behavior are not modeled (framebuffer is deferred). `ldlt-brix-core`
   stays `#![no_std]`; `ldlt-brix-linux` stays the experimental Brix-on-Linux
   subset/build, not a replacement for Lodolite Brix at
   <https://brix.lodolite.studio/>.

The real ARM/Linux stack lives in the separate [`jpeckenpaugh/ldlt-arm`](https://github.com/jpeckenpaugh/ldlt-arm) repository (`ldlt-arm-linux`, `ldlt-arm-linux-wasm`, `rbrix`). Brix on Linux is an experiment/subset of Lodolite Brix; the full Brix appliance remains at <https://brix.lodolite.studio/>.
