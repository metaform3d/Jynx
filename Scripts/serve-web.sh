#!/usr/bin/env bash
# Serves dist/<Product>/ on http://localhost:8080 (WebGPU needs localhost or https).
# Usage: Scripts/serve-web.sh <Product> [port]
# JYNX_PACKAGE_DIR: serve from another package's dist/ (see build-web.sh).
set -euo pipefail
PRODUCT="${1:?usage: serve-web.sh <Product> [port]}"
PORT="${2:-8080}"
ROOT="$(cd "${JYNX_PACKAGE_DIR:-$(dirname "$0")/..}" && pwd)"
[[ -d "$ROOT/dist/$PRODUCT" ]] || { echo "Not built: $ROOT/dist/$PRODUCT"; exit 1; }
echo "http://localhost:$PORT/"
exec python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$ROOT/dist/$PRODUCT"
