#!/usr/bin/env bash
# Downloads a pinned wgpu-native release into Vendor/wgpu-native (native builds only).
set -euo pipefail
VERSION="v29.0.1.1"
ASSET="wgpu-linux-x86_64-release.zip"
SHA256="95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/Vendor/wgpu-native"
if [[ -f "$DEST/VERSION" && "$(cat "$DEST/VERSION")" == "$VERSION" ]]; then
  echo "wgpu-native $VERSION already present"; exit 0
fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
curl -fsSL -o "$TMP/$ASSET" "https://github.com/gfx-rs/wgpu-native/releases/download/$VERSION/$ASSET"
echo "$SHA256  $TMP/$ASSET" | sha256sum -c --quiet
rm -rf "$DEST"; mkdir -p "$DEST"
unzip -q "$TMP/$ASSET" -d "$DEST"
echo "$VERSION" > "$DEST/VERSION"
echo "wgpu-native $VERSION installed in $DEST"
