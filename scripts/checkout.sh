#!/bin/bash
# Check out Chromium + CEF for a CEF branch without building.
# Usage: scripts/checkout.sh [cef-branch]
# The checkout lives next to this repo on the same volume ($ROOT/chromium_git).
set -euo pipefail

CEF_BRANCH="${1:-8195}"   # 8195 = Chromium 160
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
ROOT="${CEF_BUILD_ROOT:-$(dirname "$REPO_DIR")}"

case "$ROOT" in *" "*) echo "ERROR: build root must not contain spaces: $ROOT" >&2; exit 1;; esac

mkdir -p "$ROOT/automate"
AUTOMATE="$ROOT/automate/automate-git.py"
curl -sfL https://raw.githubusercontent.com/chromiumembedded/cef/master/tools/automate/automate-git.py -o "$AUTOMATE"

# Same flags as scripts/build.sh so cef_create_projects generates matching GN args.
export GN_DEFINES="is_official_build=true proprietary_codecs=true ffmpeg_branding=Chrome"
export CEF_ARCHIVE_FORMAT=tar.bz2

exec caffeinate -i python3 "$AUTOMATE" \
    --download-dir="$ROOT/chromium_git" \
    --depot-tools-dir="$ROOT/depot_tools" \
    --branch="$CEF_BRANCH" \
    --arm64-build \
    --with-pgo-profiles \
    --no-chromium-history \
    --no-build \
    --no-distrib
