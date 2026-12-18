#!/usr/bin/env bash
# Builds and runs a product natively. Usage: Scripts/run-native.sh <Product> [release|debug]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/Scripts/fetch-wgpu.sh" >/dev/null
cd "$ROOT"
swift run -c "${2:-debug}" "${1:?usage: run-native.sh <Product> [release|debug]}"
