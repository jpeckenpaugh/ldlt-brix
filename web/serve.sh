#!/bin/sh
# Serve web/ for local development.
#
# Usage:
#   sh web/serve.sh [port]
#
# web/host.js fetches /ldlt_brix_web.wasm and /missions/* from the server root,
# so web/ itself must be the document root.

set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PORT=${1:-8000}

if ! command -v python3 >/dev/null 2>&1; then
    echo "serve.sh: required tool not found: python3" >&2
    exit 1
fi

if [ ! -f "$ROOT/ldlt_brix_web.wasm" ]; then
    echo "serve.sh: missing $ROOT/ldlt_brix_web.wasm" >&2
    echo "  run: sh web/build.sh" >&2
    exit 1
fi

echo "==> serving $ROOT"
echo "    http://localhost:$PORT/"
exec python3 -m http.server "$PORT" --directory "$ROOT"
