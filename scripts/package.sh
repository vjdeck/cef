#!/bin/bash
# Package a minimal CEF distribution (scripts/build.sh official output) as the archive that
# VJDeck's scripts/fetch-cef.sh downloads from this repository's Releases.
#
# Usage: scripts/package.sh <cef_binary_..._minimal dir> <output dir>
#
# The archive unpacks straight into VJDeck's .cef/ with the layout Xcode embeds and links:
#   Release/Chromium Embedded Framework.framework   versioned (Versions/A + symlinks); make_distrib
#                                                    ships it flat, which Xcode's embed step rejects
#   build/libcef_dll_wrapper/Release/libcef_dll_wrapper.a   prebuilt (Release, arm64)
#   include/, LICENSE.txt, CREDITS.html, README.txt
# so VJDeck needs neither CMake nor Ninja. Building the wrapper here needs both.
set -euo pipefail

DIST="${1:?usage: $0 <cef_binary_..._minimal dir> <output dir>}"
OUT_DIR="${2:?usage: $0 <cef_binary_..._minimal dir> <output dir>}"
DIST="$(cd "$DIST" && pwd)"
NAME="$(basename "$DIST")"
case "$NAME" in
    cef_binary_*_macosarm64_minimal) ;;
    *) echo "ERROR: $DIST is not a cef_binary_..._macosarm64_minimal directory" >&2; exit 1 ;;
esac
for f in "Release/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
         include/cef_version.h include/cef_video_export.h CMakeLists.txt libcef_dll; do
    [ -e "$DIST/$f" ] || { echo "ERROR: $DIST/$f missing" >&2; exit 1; }
done
command -v cmake > /dev/null && command -v ninja > /dev/null \
    || { echo "ERROR: cmake and ninja are required (brew install cmake ninja)" >&2; exit 1; }
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
ARCHIVE="$OUT_DIR/${NAME%_minimal}_vjdeck.tar.xz"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"
mkdir -p "$STAGE"

for item in Release include LICENSE.txt CREDITS.html README.txt; do
    rsync -a "$DIST/$item" "$STAGE/"
done

fw="$STAGE/Release/Chromium Embedded Framework.framework"
if [ ! -d "$fw/Versions" ]; then
    mkdir -p "$fw/Versions/A"
    for name in "Chromium Embedded Framework" Libraries Resources; do
        mv "$fw/$name" "$fw/Versions/A/"
        ln -s "Versions/Current/$name" "$fw/$name"
    done
    ln -s A "$fw/Versions/Current"
fi

echo "=== Building libcef_dll_wrapper (Release, arm64) ==="
cmake -S "$DIST" -B "$WORK/cmake" -G Ninja -DCMAKE_BUILD_TYPE=Release -DPROJECT_ARCH=arm64 > /dev/null
cmake --build "$WORK/cmake" --target libcef_dll_wrapper
mkdir -p "$STAGE/build/libcef_dll_wrapper/Release"
cp "$WORK/cmake/libcef_dll_wrapper/libcef_dll_wrapper.a" "$STAGE/build/libcef_dll_wrapper/Release/"

echo "=== Writing $ARCHIVE ==="
rm -f "$ARCHIVE"
# No AppleDouble or extended-attribute entries; extraction must not depend on macOS metadata.
COPYFILE_DISABLE=1 tar --no-mac-metadata --uid 0 --gid 0 --uname "" --gname "" \
    --options xz:threads=0 -cJf "$ARCHIVE" -C "$STAGE" Release build include LICENSE.txt CREDITS.html README.txt
ls -l "$ARCHIVE"
shasum -a 256 "$ARCHIVE"
