# ldlt-brix-linux

Guest Linux userspace runner for the Lodolite Brix framebuffer appliance.

It links `ldlt-brix-desktop` directly, initializes an 800x600 framebuffer, and
bridges input/output through two virtual files on the existing 9P share mounted
at `/mnt/share`:

- `/mnt/share/.brix-fb`: write the full 800x600 RGBA8888 frame (`800*600*4`
  bytes, offset 0) whenever `app_fb_hash()` changes.
- `/mnt/share/.brix-input`: `pread` one 16-byte little-endian input record at
  offset 0 every ~16 ms. All-zero records, short reads, and errors are ignored.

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

The guest init script is expected to mount `/mnt/share` with `cache=none` and
start `brix` in the background while BusyBox remains on `ttyAMA0`.

## Tests

`cargo test -p ldlt-brix-linux` runs host-side tests for input record decoding
and desktop event dispatch (`src/protocol.rs`).
