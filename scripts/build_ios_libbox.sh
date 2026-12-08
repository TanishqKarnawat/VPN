#!/usr/bin/env bash
set -euo pipefail

# Builds Libbox.xcframework (iOS + iOS Simulator) from pinned upstream sing-box
# sources on a Mac with Go and Xcode installed.
#
# Output: app/native/ios/Libbox.xcframework (gitignored — too large for git).

SINGBOX_VERSION="${SINGBOX_VERSION:-v1.14.7}"
GOMOBILE_VERSION="${GOMOBILE_VERSION:-v0.1.7}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_PATH="${1:-$REPO_ROOT/app/native/ios/Libbox.xcframework}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

command -v go >/dev/null 2>&1 || { echo "Go is required" >&2; exit 1; }
command -v xcodebuild >/dev/null 2>&1 || { echo "Xcode is required" >&2; exit 1; }

go install "github.com/sagernet/gomobile/cmd/gomobile@${GOMOBILE_VERSION}"
go install "github.com/sagernet/gomobile/cmd/gobind@${GOMOBILE_VERSION}"
export PATH="$(go env GOPATH)/bin:$PATH"
gomobile init

git clone --depth 1 --branch "$SINGBOX_VERSION" https://github.com/SagerNet/sing-box.git "$WORK_DIR/sing-box"
mkdir -p "$(dirname "$OUT_PATH")"
rm -rf "$OUT_PATH"

(
  cd "$WORK_DIR/sing-box"
  gomobile bind -v -target ios,iossimulator -tags with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,with_clash_api,with_tailscale -o "$OUT_PATH" ./experimental/libbox
)

echo "Built $OUT_PATH"
