#!/usr/bin/env bash
set -euo pipefail

# Bundles the checksum-verified sing-box binary and license notices inside
# strata.app and creates both a .tar.gz archive and a .dmg disk image.

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${1:-$REPO_ROOT/app/build/macos/Build/Products/Release/strata.app}"
SINGBOX_BIN="${2:-}"
OUT_DIR="${3:-$REPO_ROOT/dist}"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "macOS app bundle not found at $APP_BUNDLE" >&2
  exit 1
fi
if [[ -z "$SINGBOX_BIN" || ! -x "$SINGBOX_BIN" ]]; then
  echo "Usage: $0 <path/to/strata.app> <path/to/sing-box> [out_dir]" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS/core"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$SINGBOX_BIN" "$APP_BUNDLE/Contents/MacOS/core/sing-box"
chmod 0755 "$APP_BUNDLE/Contents/MacOS/core/sing-box"
cp "$REPO_ROOT/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE"
cp "$REPO_ROOT/THIRD_PARTY_NOTICES.md" "$APP_BUNDLE/Contents/Resources/THIRD_PARTY_NOTICES.md"

"$APP_BUNDLE/Contents/MacOS/core/sing-box" version

tar -czf "$OUT_DIR/strata-macos.tar.gz" -C "$(dirname "$APP_BUNDLE")" "$(basename "$APP_BUNDLE")"
tar -tzf "$OUT_DIR/strata-macos.tar.gz" | grep -Fx 'strata.app/Contents/MacOS/core/sing-box'

DMG_STAGE="$(mktemp -d)"
trap 'rm -rf "$DMG_STAGE"' EXIT
cp -R "$APP_BUNDLE" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "Strata" -srcfolder "$DMG_STAGE" -ov -format UDZO "$OUT_DIR/strata-macos.dmg"
echo "Created $OUT_DIR/strata-macos.tar.gz and $OUT_DIR/strata-macos.dmg"
