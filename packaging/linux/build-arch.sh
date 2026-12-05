#!/usr/bin/env bash
# Build KrubOffice for Arch Linux (x86_64 or aarch64, whichever this machine is):
# writes dist/kruboffice-<version>-1-<arch>.pkg.tar.zst and dist/KrubOffice-<version>-linux-<arch>.tar.gz.
#
#   packaging/linux/build-arch.sh                          # compile from sources/ and package
#   packaging/linux/build-arch.sh --from-dir DIR           # package already-compiled binaries in DIR
#   packaging/linux/build-arch.sh --source-root DIR        # compile from an upstream checkout in DIR
#   packaging/linux/build-arch.sh --out-dir DIR            # write release artifacts to DIR
#
# Uses `makepkg` when available (Arch Linux), or falls back to `bsdtar` + `zstd` (Ubuntu/Debian CI runners).
set -euo pipefail

SCRIPT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ROOT="$SCRIPT_ROOT"
DIST=""
FROM_DIR=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --from-dir)
            FROM_DIR="${2:?--from-dir requires a directory containing kruboffice, khiankrub, khitkrub, phutkrub}"
            shift 2
            ;;
        --source-root)
            ROOT="$(cd "${2:?--source-root requires a directory}" && pwd)"
            shift 2
            ;;
        --out-dir)
            DIST="${2:?--out-dir requires a directory}"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/Cargo.toml" | head -1)"
[ -n "$VERSION" ] || { echo "version not found in $ROOT/Cargo.toml" >&2; exit 1; }
ARCH="$(uname -m)"
case "$ARCH" in x86_64|aarch64) ;; *) echo "unsupported architecture: $ARCH" >&2; exit 1 ;; esac

DIST="${DIST:-$ROOT/dist}"
mkdir -p "$DIST"
DIST="$(cd "$DIST" && pwd)"

STAGE="$DIST/arch-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE"
trap 'rm -rf "$STAGE"' EXIT

KHIANKRUB_SRC="${KHIANKRUB_SRC:-$ROOT/sources/khiankrub}"
KHITKRUB_SRC="${KHITKRUB_SRC:-$ROOT/sources/khitkrub}"
PHUTKRUB_SRC="${PHUTKRUB_SRC:-$ROOT/sources/phutkrub}"

if [ -z "$FROM_DIR" ]; then
    # Build from sources/ in ROOT (or sibling checkouts if overridden)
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
strip --strip-unneeded "$LIB"/kruboffice "$LIB"/khiankrub "$LIB"/khitkrub "$LIB"/phutkrub 2>/dev/null || true
ln -s ../lib/kruboffice/kruboffice "$PKGROOT/usr/bin/kruboffice"

for f in Sarabun-Regular.ttf Sarabun-SemiBold.ttf OFL.txt; do
    if [ -n "$FROM_DIR" ] && [ -f "$FROM_DIR/fonts/$f" ]; then
        cp "$FROM_DIR/fonts/$f" "$LIB/fonts/$f"
    else
        curl -fsSL "https://raw.githubusercontent.com/google/fonts/main/ofl/sarabun/$f" -o "$LIB/fonts/$f"
    fi
done

# Lomaputta (GPL-2+ with font exception), KhianKrub's interface font on Linux (added in v0.10.0).
if [ -f "$ROOT/packaging/lomaputta.py" ]; then
    if [ -f "$KHIANKRUB_SRC/packaging/web/lomaputta-fonts.json" ]; then
        python3 -I "$ROOT/packaging/lomaputta.py" "$LIB/fonts" "$KHIANKRUB_SRC"
    else
        for f in Lomaputta.ttf Lomaputta-Bold.ttf Lomaputta-src-20100602.tar.gz; do
            if [ -n "$FROM_DIR" ] && [ -f "$FROM_DIR/fonts/$f" ]; then
                cp "$FROM_DIR/fonts/$f" "$LIB/fonts/$f"
            else
                curl -fsSL -A "KrubOffice-build" "https://khiankrub.app/fonts/$f" -o "$LIB/fonts/$f"
            fi
        done
        if [ -f "$ROOT/packaging/fonts/LICENSE-GPL-2.0.txt" ]; then
            cp "$ROOT/packaging/fonts/LICENSE-GPL-2.0.txt" "$LIB/fonts/LICENSE-GPL-2.0.txt"
        fi
    fi
fi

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

# Smoke-check the compiled launcher binary
"$LIB/kruboffice" --version
test "$("$LIB/kruboffice" --list-types)" = "$(cat "$ROOT/packaging/types.txt")"

# Build portable tarball
TAR_NAME="KrubOffice-${VERSION}-linux-${ARCH}.tar.gz"
tar -C "$PKGROOT/usr/lib" -czf "$DIST/$TAR_NAME" kruboffice

# Build native Arch Linux .pkg.tar.zst
PKG_FILE="$DIST/kruboffice-${VERSION}-1-${ARCH}.pkg.tar.zst"
if command -v makepkg >/dev/null 2>&1; then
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
else
    # Non-Arch host (e.g. Ubuntu GitHub Actions runner): build pacman package directly with bsdtar + zstd.
    INSTALLED_SIZE="$(du -sb "$PKGROOT" | awk '{print $1}')"
    BUILDDATE="$(date -u +%s)"
    cat > "$PKGROOT/.PKGINFO" <<EOF
# Generated by kruboffice-desktop/packaging/linux/build-arch.sh
pkgname = kruboffice
pkgbase = kruboffice
xdata = pkgtype=pkg
pkgver = ${VERSION}-1
pkgdesc = KrubOffice: documents, spreadsheets and presentations in one app (KhianKrub, KhitKrub, PhutKrub)
url = https://kruboffice.app/
builddate = ${BUILDDATE}
packager = VivatVibe <https://github.com/VivatVibe/kruboffice-desktop>
size = ${INSTALLED_SIZE}
arch = ${ARCH}
license = MIT
license = Apache-2.0
depend = glibc
depend = gcc-libs
depend = alsa-lib
depend = hicolor-icon-theme
optdepend = vulkan-icd-loader: hardware-accelerated Vulkan rendering
optdepend = libxkbcommon-x11: X11 keyboard support
optdepend = xdg-desktop-portal: native file dialogs
optdepend = zenity: fallback file dialogs
optdepend = noto-fonts-thai: system Thai fonts
EOF
    (
        cd "$PKGROOT"
        LANG=C bsdtar -czf .MTREE --format=mtree \
            --options='!all,use-set,type,uid,gid,mode,time,size,md5,sha256,link' \
            --uid 0 --gid 0 \
            .PKGINFO usr
        LANG=C bsdtar -cf - --uid 0 --gid 0 .PKGINFO .MTREE usr \
            | zstd -c -T0 -19 - > "$PKG_FILE"
    )
fi

(cd "$DIST" && sha256sum "$(basename "$PKG_FILE")" "$TAR_NAME" > "SHA256SUMS-arch-${ARCH}")

echo "Built $PKG_FILE"
echo "Built $DIST/$TAR_NAME"
echo "Wrote $DIST/SHA256SUMS-arch-${ARCH}"
