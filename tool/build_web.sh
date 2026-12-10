#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

command -v woff2_compress >/dev/null || {
  echo "Install woff2 before building the web release." >&2
  exit 1
}

flutter build web --release --wasm --enable-wasm-deferred-loading --no-web-resources-cdn "$@"
python3 tool/web_fonts.py build/web
