#!/usr/bin/env bash
set -euo pipefail

# Packages the built Linux Flutter bundle (with bundled core/sing-box) into a
# .deb archive that installs under /opt/strata and grants CAP_NET_ADMIN to
# sing-box in postinst so TUN mode works without running the GUI as root.

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_DIR="${1:-$REPO_ROOT/app/build/linux/x64/release/bundle}"
OUT_DIR="${2:-$REPO_ROOT/dist}"
VERSION="${STRATA_VERSION:-0.1.0}"
ARCH="amd64"
PKG_ROOT="$(mktemp -d)"
trap 'rm -rf "$PKG_ROOT"' EXIT

if [[ ! -x "$BUNDLE_DIR/strata" ]]; then
  echo "Linux release binary not found at $BUNDLE_DIR/strata" >&2
  exit 1
fi
if [[ ! -x "$BUNDLE_DIR/core/sing-box" ]]; then
  echo "Bundled sing-box core not found at $BUNDLE_DIR/core/sing-box" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
mkdir -p "$PKG_ROOT/DEBIAN"
mkdir -p "$PKG_ROOT/opt/strata"
mkdir -p "$PKG_ROOT/usr/local/bin"
mkdir -p "$PKG_ROOT/usr/share/applications"

cp -a "$BUNDLE_DIR/." "$PKG_ROOT/opt/strata/"
chmod 0755 "$PKG_ROOT/opt/strata/strata" "$PKG_ROOT/opt/strata/core/sing-box"

ln -s /opt/strata/strata "$PKG_ROOT/usr/local/bin/strata"
install -m 0644 "$REPO_ROOT/scripts/strata.desktop" \
  "$PKG_ROOT/usr/share/applications/strata.desktop"

cat > "$PKG_ROOT/DEBIAN/control" <<EOF
Package: strata
Version: $VERSION
Section: net
Priority: optional
Architecture: $ARCH
Maintainer: Tanishq Karnawat <https://github.com/TanishqKarnawat/VPN>
Depends: libgtk-3-0, libstdc++6
Description: Cross-platform proxy and VPN client built on sing-box
 Strata is an open-source Flutter VPN client powered by unmodified upstream
 sing-box, supporting VLESS/REALITY, VMess, Trojan, Shadowsocks, TUIC,
 Hysteria2, AnyTLS, WireGuard, SSH, SOCKS5, WARP chains, and DNS-only mode.
EOF

cat > "$PKG_ROOT/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v setcap >/dev/null 2>&1 && [ -x /opt/strata/core/sing-box ]; then
  setcap cap_net_admin,cap_net_raw+ep /opt/strata/core/sing-box || true
fi
exit 0
EOF
chmod 0755 "$PKG_ROOT/DEBIAN/postinst"

DEB_PATH="$OUT_DIR/strata_${VERSION}_${ARCH}.deb"
dpkg-deb --build --root-owner-group "$PKG_ROOT" "$DEB_PATH"
echo "Created $DEB_PATH"
