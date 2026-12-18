#!/usr/bin/env bash
# Serves dist/<Product>/ on http://localhost:8080 (WebGPU needs localhost or https).
# Usage: Scripts/serve-web.sh <Product> [port]
set -euo pipefail
PRODUCT="${1:?usage: serve-web.sh <Product> [port]}"
PORT="${2:-8080}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
echo "http://localhost:$PORT/"
exec python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$ROOT/dist/$PRODUCT"
