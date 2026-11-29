#!/usr/bin/env bash
# Build KrubOffice for Arch Linux (x86_64 or aarch64, whichever this machine is):
# writes dist/kruboffice-<version>-1-<arch>.pkg.tar.zst and dist/KrubOffice-<version>-linux-<arch>.tar.gz.
#
#   packaging/linux/build-arch.sh                    # compile from sources/ and package
#   packaging/linux/build-arch.sh --from-dir DIR     # package already-compiled binaries in DIR
#
# Needs Arch build tools (`pacman -S base-devel rust git python libxkbcommon wayland libx11 alsa-lib curl`).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/Cargo.toml" | head -1)"
[ -n "$VERSION" ] || { echo "version not found in Cargo.toml" >&2; exit 1; }
ARCH="$(uname -m)"
case "$ARCH" in x86_64|aarch64) ;; *) echo "unsupported architecture: $ARCH" >&2; exit 1 ;; esac

FROM_DIR=""
if [ "${1:-}" = "--from-dir" ]; then
    FROM_DIR="${2:?--from-dir requires a directory containing kruboffice, khiankrub, khitkrub, phutkrub}"
fi

DIST="$ROOT/dist"
STAGE="$DIST/arch-stage"
rm -rf "$STAGE"
mkdir -p "$DIST" "$STAGE"

if [ -z "$FROM_DIR" ]; then
    # Build from sources/ in this repo (or sibling checkouts if overridden)
    KHIANKRUB_SRC="${KHIANKRUB_SRC:-$ROOT/sources/khiankrub}"
    KHITKRUB_SRC="${KHITKRUB_SRC:-$ROOT/sources/khitkrub}"
    PHUTKRUB_SRC="${PHUTKRUB_SRC:-$ROOT/sources/phutkrub}"
    export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/target}"
    export WORDCRAFT_BUILD_SHA="${WORDCRAFT_BUILD_SHA:-$(python3 -c "import json; print(json.load(open('$ROOT/packaging/sources.json'))['khiankrub']['ref'])")}"
    export GRIDCRAFT_BUILD_SHA="${GRIDCRAFT_BUILD_SHA:-$(python3 -c "import json; print(json.load(open('$ROOT/packaging/sources.json'))['khitkrub']['ref'])")}"
    export DECKCRAFT_BUILD_SHA="${DECKCRAFT_BUILD_SHA:-$(python3 -c "import json; print(json.load(open('$ROOT/packaging/sources.json'))['phutkrub']['ref'])")}"

    (cd "$ROOT" && cargo build --release --locked -p kruboffice)
    (cd "$KHIANKRUB_SRC" && cargo build --release --locked -p wordcraft)
    (cd "$KHITKRUB_SRC" && cargo build --release --locked -p gridcraft)
    (cd "$PHUTKRUB_SRC" && cargo build --release --locked -p deckcraft)

    BIN_KRUB="$CARGO_TARGET_DIR/release/kruboffice"
    BIN_KHIAN="$CARGO_TARGET_DIR/release/wordcraft"
    BIN_KHIT="$CARGO_TARGET_DIR/release/gridcraft"
    BIN_PHUT="$CARGO_TARGET_DIR/release/deckcraft"
else
    BIN_KRUB="$FROM_DIR/kruboffice"
    BIN_KHIAN="$FROM_DIR/khiankrub"
    BIN_KHIT="$FROM_DIR/khitkrub"
    BIN_PHUT="$FROM_DIR/phutkrub"
fi

# Assemble rootfs layout in $STAGE/pkgroot
PKGROOT="$STAGE/pkgroot"
LIB="$PKGROOT/usr/lib/kruboffice"
mkdir -p "$LIB/fonts" "$LIB/icons" "$PKGROOT/usr/bin" "$PKGROOT/usr/share/applications" \
         "$PKGROOT/usr/share/icons/hicolor/512x512/apps" \
         "$PKGROOT/usr/share/icons/hicolor/192x192/apps" \
         "$PKGROOT/usr/share/doc/kruboffice" \
         "$PKGROOT/usr/share/licenses/kruboffice"

install -m 0755 "$BIN_KRUB" "$LIB/kruboffice"
install -m 0755 "$BIN_KHIAN" "$LIB/khiankrub"
install -m 0755 "$BIN_KHIT" "$LIB/khitkrub"
install -m 0755 "$BIN_PHUT" "$LIB/phutkrub"
strip --strip-unneeded "$LIB"/kruboffice "$LIB"/khiankrub "$LIB"/khitkrub "$LIB"/phutkrub
ln -s ../lib/kruboffice/kruboffice "$PKGROOT/usr/bin/kruboffice"

for f in Sarabun-Regular.ttf Sarabun-SemiBold.ttf OFL.txt; do
    if [ -n "$FROM_DIR" ] && [ -f "$FROM_DIR/fonts/$f" ]; then
        cp "$FROM_DIR/fonts/$f" "$LIB/fonts/$f"
    else
        curl -fsSL "https://raw.githubusercontent.com/google/fonts/main/ofl/sarabun/$f" -o "$LIB/fonts/$f"
    fi
done

cp "$ROOT/sources/khiankrub/assets/app-icon/khiankrub-192.png" \
   "$ROOT/sources/khitkrub/assets/app-icon/khitkrub-192.png" \
   "$ROOT/sources/phutkrub/assets/app-icon/phutkrub-192.png" \
   "$LIB/icons/"

cp "$ROOT/packaging/windows/kruboffice-512.png" "$PKGROOT/usr/share/icons/hicolor/512x512/apps/kruboffice.png"
for app in khiankrub khitkrub phutkrub; do
    cp "$LIB/icons/$app-192.png" "$PKGROOT/usr/share/icons/hicolor/192x192/apps/kruboffice-$app.png"
done

python3 -I "$ROOT/packaging/linux/make_desktop.py" "$ROOT/packaging/types.txt" "$PKGROOT/usr/share/applications/kruboffice.desktop"
cp "$ROOT/LICENSE-MIT" "$ROOT/LICENSE-APACHE" "$PKGROOT/usr/share/licenses/kruboffice/"
cp "$ROOT/LICENSE-MIT" "$ROOT/LICENSE-APACHE" "$PKGROOT/usr/share/doc/kruboffice/"

# Build portable tarball
TAR_NAME="KrubOffice-${VERSION}-linux-${ARCH}.tar.gz"
tar -C "$PKGROOT/usr/lib" -czf "$DIST/$TAR_NAME" kruboffice

# Build native Arch Linux .pkg.tar.zst via makepkg
cat > "$STAGE/PKGBUILD" <<EOF
pkgname=kruboffice
pkgver=${VERSION}
pkgrel=1
pkgdesc="KrubOffice: documents, spreadsheets and presentations in one app (KhianKrub, KhitKrub, PhutKrub)"
arch=('${ARCH}')
url="https://kruboffice.app/"
license=('MIT' 'Apache-2.0')
depends=('glibc' 'gcc-libs' 'alsa-lib' 'hicolor-icon-theme')
optdepends=(
  'vulkan-icd-loader: hardware-accelerated Vulkan rendering'
  'libxkbcommon-x11: X11 keyboard support'
  'xdg-desktop-portal: native file dialogs'
  'zenity: fallback file dialogs'
  'noto-fonts-thai: system Thai fonts'
)
options=('!strip' '!debug')

package() {
  cp -a "${PKGROOT}/usr" "\${pkgdir}/"
}
EOF

(cd "$STAGE" && PKGDEST="$DIST" PKGEXT='.pkg.tar.zst' makepkg -f --nodeps --skipinteg)
PKG_FILE="$DIST/kruboffice-${VERSION}-1-${ARCH}.pkg.tar.zst"
(cd "$DIST" && sha256sum "$(basename "$PKG_FILE")" "$TAR_NAME" > "SHA256SUMS-arch-${ARCH}")
rm -rf "$STAGE"

echo "Built $PKG_FILE"
echo "Built $DIST/$TAR_NAME"
echo "Wrote $DIST/SHA256SUMS-arch-${ARCH}"
