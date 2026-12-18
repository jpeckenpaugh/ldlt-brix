#!/bin/sh
# Build the guest Brix Linux runner as an ARM EABI5 soft-float static binary.
#
# Usage:
#   sh crates/ldlt-brix-linux/build.sh [OUTPUT_BIN]
#
# Defaults to /tmp/opencode/brix-linux/brix. Requires the Rust toolchain and an
# ARM musl target (arm-unknown-linux-musleabi or armv7-unknown-linux-musleabi).
# Uses rust-lld and the bundled musl self-contained CRT/libc, so no ARM gcc
# cross toolchain is needed.

set -eu

CRATE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$CRATE_DIR/../.." && pwd)
OUT=${1:-/tmp/opencode/brix-linux/brix}
TARGET=${BRIX_TARGET:-arm-unknown-linux-musleabi}

# Shared toolchain/cargo home used by the local build environment. Respect an
# explicit override if the caller already provides one.
if [ -d /tmp/opencode/rustup ] && [ -d /tmp/opencode/cargo ]; then
    export RUSTUP_HOME=${RUSTUP_HOME:-/tmp/opencode/rustup}
    export CARGO_HOME=${CARGO_HOME:-/tmp/opencode/cargo}
    PATH="/tmp/opencode/cargo/bin:$PATH"
    export PATH
fi

if command -v rustup >/dev/null 2>&1; then
    if ! rustup target list --installed 2>/dev/null | grep -qx "$TARGET"; then
        echo "build.sh: Rust target not installed: $TARGET" >&2
        exit 1
    fi
fi

echo "==> cargo build ($TARGET, release, static soft-float)"
RUSTFLAGS="${RUSTFLAGS:-} -C linker=rust-lld -C link-self-contained=yes -C relocation-model=static" \
    cargo build \
        --manifest-path "$REPO_ROOT/Cargo.toml" \
        -p ldlt-brix-linux \
        --bin brix \
        --target "$TARGET" \
        --release \
        --locked

SRC="$REPO_ROOT/target/$TARGET/release/brix"
if [ ! -f "$SRC" ]; then
    echo "build.sh: missing build output: $SRC" >&2
    exit 1
fi

mkdir -p "$(dirname -- "$OUT")"
cp "$SRC" "$OUT.tmp"
chmod 0755 "$OUT.tmp"
mv "$OUT.tmp" "$OUT"

SIZE=$(wc -c < "$OUT" | tr -d ' ')
if command -v sha256sum >/dev/null 2>&1; then
    SHA=$(sha256sum "$OUT" | awk '{print $1}')
    echo "==> installed $OUT ($SIZE bytes, sha256 $SHA)"
else
    echo "==> installed $OUT ($SIZE bytes)"
fi
if command -v file >/dev/null 2>&1; then
    file "$OUT"
fi
