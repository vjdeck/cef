#!/bin/bash
# Build CEF from the checkout made by scripts/checkout.sh.
#
# Usage: scripts/build.sh dev|official [ninja targets...]
#
#   dev       Release build without official-build optimizations (no LTO/PGO)
#             and without symbols, in out/Dev_GN_arm64. Fast to link; use it
#             while writing and testing patches.
#   official  Official build (LTO + PGO, proprietary codecs) in
#             out/Release_GN_arm64, then a minimal binary distribution in
#             $ROOT/dist. Use it for releases.
#
# Default target: cefclient (builds the framework, helpers and a test app).
set -euo pipefail

MODE="${1:-}"
shift || true
case "$MODE" in
    dev|official) ;;
    *) echo "Usage: $0 dev|official [ninja targets...]" >&2; exit 64 ;;
esac
TARGETS=("$@")
[ "${#TARGETS[@]}" -gt 0 ] || TARGETS=(cefclient)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
ROOT="${CEF_BUILD_ROOT:-$(dirname "$REPO_DIR")}"
SRC="$ROOT/chromium_git/chromium/src"
[ -d "$SRC/cef" ] || { echo "ERROR: $SRC/cef missing. Run scripts/checkout.sh first." >&2; exit 1; }

export PATH="$ROOT/depot_tools:$PATH"
export DEPOT_TOOLS_UPDATE=0

COMMON_DEFINES="proprietary_codecs=true ffmpeg_branding=Chrome"
if [ "$MODE" = dev ]; then
    export GN_DEFINES="$COMMON_DEFINES is_official_build=false symbol_level=0 blink_symbol_level=0 v8_symbol_level=0"
    OUT=Dev_GN_arm64
else
    # symbol_level=1: function names and line tables for crash stacks, much
    # smaller and faster to link than full debug info.
    export GN_DEFINES="$COMMON_DEFINES is_official_build=true symbol_level=1"
    OUT=Release_GN_arm64
fi

# Same steps as CEF's gclient hook (cef_create_projects.sh), minus its fixed
# out dirs: refresh generated CEF files, apply CEF's Chromium patches, gn gen.
(cd "$SRC/cef" && python3 tools/version_manager.py -u --fast-check && python3 tools/patcher.py)
python3 "$SCRIPT_DIR/gen_out.py" "$SRC" "$OUT"

cd "$SRC"
echo "=== $MODE: autoninja -C out/$OUT ${TARGETS[*]} ==="
time caffeinate -i autoninja -C "out/$OUT" "${TARGETS[@]}"

if [ "$MODE" = official ]; then
    DIST="$ROOT/dist"
    mkdir -p "$DIST"
    (cd "$SRC/cef/tools" && python3 make_distrib.py \
        --output-dir="$DIST" --ninja-build --arm64-build --minimal --no-docs)
    echo "=== Distribution written to $DIST ==="
fi
