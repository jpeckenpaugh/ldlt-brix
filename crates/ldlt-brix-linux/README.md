# ldlt-brix-linux

Experimental Linux guest userspace runner for **Brix on Linux**, a subset/build
of [Lodolite Brix](https://brix.lodolite.studio/). It is not a replacement for
the full Lodolite Brix web appliance, which includes its 2p and 4p gaming
scenarios and lives at <https://brix.lodolite.studio/>.

It links `ldlt-brix-desktop` directly, initializes an 800x600 framebuffer, and
maps the virtual GPU device window through `/dev/mem` at physical
`0x10020000` (creating the `/dev/mem` node with `mknod` when the initramfs has
none). The 9P share at `/mnt/share` is only an artifact/files mount; nothing in
this runner reads or writes a framebuffer file there.

- The desktop renders directly into the device VRAM at offset `0x2000`
  (800x600 RGBA8888, stride 3200).
- After a changed frame the runner increments the guest commit sequence at
  device offset `0x20`; the JS hypervisor presents that frame to `<canvas>`
  at its 10 fps target.
- The runner polls 16-byte input records from the device input ring (guest
  `head` at `0x0100`, host `tail` at `0x0104`, 64 records starting at
  `0x0200`) roughly every 16 ms. An empty ring reads as no events.

Input record layout:

| Byte(s) | Meaning |
|---------|---------|
| 0 | kind: `1` key, `2` pointer move, `3` pointer click, `4` pointer leave |
| 1 | modifiers: Shift=1, Ctrl=2, Alt=4, Meta=8 |
| 2..3 | i16 Brix key/button code, little endian |
| 4..7 | i32 x in framebuffer pixels, little endian |
| 8..11 | i32 y in framebuffer pixels, little endian |
| 12..15 | reserved zero |

Brix key codes are the integer namespace from `web/host.js` `KEY_CODES`
(ArrowLeft=1, ArrowRight=2, Space=3, digits=10..19, +=20, -=21, *=22,
/=23, Enter=24, Escape=25, Backspace=26, .=27, f=30, n=31, r=32, Tab=33,
PageUp=34, PageDown=35, Home=41, End=42, c=43, m=44, ArrowUp=50,
ArrowDown=51, F9=60, F10=61, F5=62, o=63, d=64).

The device window header and layout are documented in
`ldlt-arm/web/linux/README.md`.

## Build

```sh
sh crates/ldlt-brix-linux/build.sh
# or explicitly:
sh crates/ldlt-brix-linux/build.sh /tmp/opencode/brix-linux/brix
```

The default target is `arm-unknown-linux-musleabi` (ARMv6 soft-float ABI, no
VFP/NEON requirement; override with `BRIX_TARGET=armv7-unknown-linux-musleabi`
for an ARMv7 build). The build script points Cargo at `rust-lld` with
`link-self-contained=yes` and static relocation, producing an ELF 32-bit LSB
ARM EABI5 statically linked soft-float executable that runs on the committed
5.15 BusyBox initramfs without an ARM sysroot.

The guest init script starts `brix` after mounting `/mnt/share` while the
serial terminal on `ttyAMA0` loads the Lodolite System Manager from
`/mnt/share/lodolite-loader` (with the BusyBox shell available via `S` and as
a fallback). The 9P mount is an ordinary artifact/files share and needs no
special cache option for the display path. The Brix-variant initramfs archives
`initramfs-<kernel>.cpio.gz` for all five kernels (2.6, 3.19, 4.19, 5.15, and
6.19) in `ldlt-arm/web/linux/` launch this runner. The corresponding
`initramfs-<kernel>-generic.cpio.gz` builds intentionally do not include or
launch Brix or the System Manager.

## Tests

`cargo test -p ldlt-brix-linux` runs host-side tests for input record decoding
and desktop event dispatch (`src/protocol.rs`).

## Lean input-protocol specification

The Mathlib-free Lean 4 starter in `lean/` (`leanprover/lean4:v4.37.1`) models
the 16-byte record layout and helpers in `src/protocol.rs`: the kind constants,
`RECORD_LEN`, exact `None` conditions (shorter than 16 bytes, all-zero record,
unknown kind), little-endian signed `i16`/`i32` decoding, reserved bytes being
ignored, dispatch to the matching sink method with its boolean result, and
`result_changed` being true exactly for codes `{1, 2, 3, 5}`. It also checks
all five host-side Rust protocol test vectors as concrete Lean theorems and
runtime checks. This is a specification plus finite checks, **not** a Rust
refinement proof, and the Linux runner, framebuffer, GPU bridge, desktop, and
wasm paths are not modeled (framebuffer deferred). Brix on Linux remains an
experimental subset/build, not a replacement for Lodolite Brix at
<https://brix.lodolite.studio/>. Run `make lean-test` from the repository root;
see `lean/README.md` for details.
