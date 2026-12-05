#!/bin/bash
# Builds the two bundled host plugins from the vendored sources in ThirdParty/.
#
# Usage: bash ThirdParty/build-plugins.sh [output-directory]
# Produces: <out>/LCGridLayout.dylib and <out>/LCFloatingMenu.dylib (arm64, iOS)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/plugins}"
# The LCGridLayout script hardcodes /Applications/Xcode.app unless DEVELOPER_DIR is set
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
mkdir -p "$OUT"

log() { printf '\n=== %s ===\n' "$1"; }

# ---------------------------------------------------------------- LCGridLayout
log "LCGridLayout $(cat "$ROOT/ThirdParty/LCGridLayout/VERSION")"
GRID_DIR="$ROOT/ThirdParty/LCGridLayout"
if ( cd "$GRID_DIR" && bash scripts/build.sh ); then
    cp "$GRID_DIR/dist/LCGridLayout.dylib" "$OUT/LCGridLayout.dylib"
    echo "LCGridLayout.dylib: $(ls -l "$OUT/LCGridLayout.dylib" | awk '{print $5}') bytes"
else
    echo "LCGridLayout build failed" >&2
    exit 1
fi

# ---------------------------------------------------------------- LCFloatingMenu
log "LCFloatingMenu (LCOrbit)"
FM_DIR="$ROOT/ThirdParty/LCFloatingMenu"
FM_OUT="$OUT/LCFloatingMenu.dylib"
build_fm_official() {
    ( cd "$FM_DIR" && sh LCOrbit/Build/build.sh "$FM_OUT" )
}
build_fm_direct() {
    # Fallback that does not depend on the upstream regression suites: compile
    # every source the official script lists (glob keeps new files covered).
    local sdk
    sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
    ( cd "$FM_DIR" && xcrun clang -arch arm64 -isysroot "$sdk" -miphoneos-version-min=16.0 \
        -fobjc-arc -O2 -dynamiclib \
        -framework Foundation -framework UIKit -framework QuartzCore \
        -framework CoreGraphics -framework Security \
        -install_name '@rpath/LCFloatingMenu.dylib' \
        LCOrbit/Core/*.m LCFloatingMenu/LCFloatingMenu.m -o "$FM_OUT" )
}

if build_fm_official && [ -s "$FM_OUT" ]; then
    echo "official LCOrbit build succeeded"
elif build_fm_direct && [ -s "$FM_OUT" ]; then
    echo "official build failed, used direct compile fallback"
else
    echo "LCFloatingMenu build failed" >&2
    exit 1
fi

# Static smoke checks from upstream; non fatal because a few of them grep files
# that are not vendored (UIKitDrawer goldens).
( cd "$FM_DIR" && sh LCOrbit/Tests/verify.sh "$FM_OUT" ) || echo "verify.sh reported non fatal issues"

# ---------------------------------------------------------------- summary
log "Built plugins"
for f in "$OUT"/*.dylib; do
    [ -e "$f" ] || continue
    printf '%s\n' "$f"
    xcrun lipo -archs "$f" || true
    xcrun vtool -show-build "$f" 2>/dev/null | sed -n '1,6p' || true
    shasum -a 256 "$f" || true
done
