#!/usr/bin/env bash
# Builds a product for the browser into dist/<Product>/.
# Usage: Scripts/build-web.sh <Product> [release|debug]
# To build a product of another package that depends on Jynx, set JYNX_PACKAGE_DIR to that
# package's directory: the output goes to its dist/<Product>/, and its Web/index.html is used
# if it has one (otherwise Jynx's, with the product name as the page title).
set -euo pipefail
PRODUCT="${1:?usage: build-web.sh <Product> [release|debug]}"
CONFIG="${2:-release}"
JYNX_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "${JYNX_PACKAGE_DIR:-$JYNX_ROOT}" && pwd)"
cd "$ROOT"

# naga translates WGSL shaders to GLSL for the WebGL2 fallback.
if ! command -v naga >/dev/null && [[ ! -x "$HOME/.cargo/bin/naga" && -z "${JYNX_NAGA:-}" ]]; then
  echo "naga not found: install it with 'cargo install naga-cli --version 29.0.4 --locked' (see README)"; exit 1
fi

# The Wasm Swift SDK must match the toolchain version exactly.
SDK="${JYNX_WASM_SDK:-$(swift sdk list | grep -E '_wasm$' | tail -1)}"
[[ -n "$SDK" ]] || { echo "No WebAssembly Swift SDK installed (swift sdk list)"; exit 1; }

# The `js` command plugin comes from JavaScriptKit, which SwiftPM offers only to packages that
# list it as a direct dependency.
if [[ "$ROOT" != "$JYNX_ROOT" ]] && ! grep -q 'swiftwasm/JavaScriptKit' Package.swift; then
  echo "$ROOT/Package.swift must depend on JavaScriptKit directly for 'swift package js':"
  grep -o '\.package(url: "https://github.com/swiftwasm/JavaScriptKit"[^)]*)' "$JYNX_ROOT/Package.swift" | sed 's/^/  /'
  exit 1
fi

# Separate scratch path: sharing .build with native builds makes the plugin clean it every switch.
swift package --scratch-path .build/wasm --swift-sdk "$SDK" js --product "$PRODUCT" --use-cdn -c "$CONFIG"

OUT="$ROOT/dist/$PRODUCT"
rm -rf "$OUT"; mkdir -p "$OUT"
cp -R .build/wasm/plugins/PackageToJS/outputs/Package "$OUT/Package"
if [[ -f "$ROOT/Web/index.html" ]]; then
  cp "$ROOT/Web/index.html" "$OUT/index.html"
else
  sed "s|<title>Jynx</title>|<title>$PRODUCT</title>|" "$JYNX_ROOT/Web/index.html" > "$OUT/index.html"
fi

# The product's Assets folder (next to its sources) is served as assets/, where `Assets` fetches from.
TARGET_DIR="$(swift package describe --type json | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
product = next(p for p in d["products"] if p["name"] == sys.argv[1])
print(next(t["path"] for t in d["targets"] if t["name"] == product["targets"][0]))' "$PRODUCT")"
if [[ -d "$TARGET_DIR/Assets" ]]; then cp -R "$TARGET_DIR/Assets" "$OUT/assets"; fi

WASM="$(find "$OUT/Package" -name '*.wasm' | head -1)"
RAW=$(stat -c %s "$WASM")
BR=$(brotli -c "$WASM" | wc -c)
printf 'Built %s (%s): wasm %.2f MB, brotli %.2f MB\n' "$PRODUCT" "$CONFIG" \
  "$(echo "$RAW/1048576" | bc -l)" "$(echo "$BR/1048576" | bc -l)"
echo "Output: $OUT"
echo "Serve with: ${JYNX_PACKAGE_DIR:+JYNX_PACKAGE_DIR=$ROOT }$JYNX_ROOT/Scripts/serve-web.sh $PRODUCT"
