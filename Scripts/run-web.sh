#!/usr/bin/env bash
# Builds a product for the browser, then serves it on http://localhost:<port>/.
# Usage: Scripts/run-web.sh <Product> [release|debug] [port]
# JYNX_PACKAGE_DIR: build and serve a product of another package (see build-web.sh).
set -euo pipefail
PRODUCT="${1:?usage: run-web.sh <Product> [release|debug] [port]}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/Scripts/build-web.sh" "$PRODUCT" "${2:-release}"
exec "$ROOT/Scripts/serve-web.sh" "$PRODUCT" "${3:-8080}"
