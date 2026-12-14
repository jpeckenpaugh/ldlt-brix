#!/bin/sh
# Build the lodolite Brix WASM desktop appliance into web/.
#
# Usage:
#   sh web/build.sh
#
# Requires the wasm32-unknown-unknown Rust target. wasm-opt is used when it is
# available on PATH.

set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$ROOT/.." && pwd)
OUT="$ROOT/ldlt_brix_web.wasm"
CRATE_WASM="$REPO_ROOT/target/wasm32-unknown-unknown/release/ldlt_brix_web.wasm"

for tool in cargo rustc; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "build.sh: required tool not found: $tool" >&2
        exit 1
    fi
done

if command -v rustup >/dev/null 2>&1; then
    if ! rustup target list --installed 2>/dev/null | grep -qx wasm32-unknown-unknown; then
        echo "build.sh: wasm32-unknown-unknown target is not installed" >&2
        echo "  run: rustup target add wasm32-unknown-unknown" >&2
        exit 1
    fi
fi

echo "==> cargo build (wasm32-unknown-unknown, release)"
cargo build \
    --manifest-path "$REPO_ROOT/Cargo.toml" \
    -p ldlt-brix-web \
    --target wasm32-unknown-unknown \
    --release \
    --locked

if [ ! -f "$CRATE_WASM" ]; then
    echo "build.sh: missing build output: $CRATE_WASM" >&2
    exit 1
fi

TMP=$(mktemp "${TMPDIR:-/tmp}/ldlt-brix-web.XXXXXX")
TMP_OPT="$TMP.opt"
trap 'rm -f "$TMP" "$TMP_OPT"' EXIT HUP INT TERM
cp "$CRATE_WASM" "$TMP"

if command -v wasm-opt >/dev/null 2>&1; then
    echo "==> wasm-opt -Oz"
    wasm-opt -Oz "$TMP" -o "$TMP_OPT"
    mv "$TMP_OPT" "$TMP"
fi

cp "$TMP" "$OUT"
chmod 0644 "$OUT"

SIZE=$(wc -c < "$OUT" | tr -d ' ')
if command -v shasum >/dev/null 2>&1; then
    SHA=$(shasum -a 256 "$OUT" | awk '{print $1}')
    echo "==> installed $OUT ($SIZE bytes, sha256 $SHA)"
else
    echo "==> installed $OUT ($SIZE bytes)"
fi
