#!/bin/bash
# Apply VJDeck patches to the checkout made by scripts/checkout.sh.
#   patches/cef/*.patch       -> applied to src/cef with git apply -p0, in name
#                                order. They stack: a later patch may change
#                                lines an earlier one added.
#   patches/chromium/*.patch  -> copied into src/cef/patch/patches/. CEF's
#                                patcher applies them to Chromium (scripts/
#                                build.sh runs it) because a CEF patch registers
#                                them in patch.cfg.
# A CEF patch and the Chromium patches it registers form one step.
#
# Safe to re-run. The script first works out which steps src/cef already has:
# it reads the working tree into a temporary index (GIT_INDEX_FILE) and
# reverts the steps there, last one first. The tree has exactly the first k
# steps when reverting steps k..1 gives HEAD. Only the steps after k are then
# applied. Any other state (a step partly applied or reverted, an older
# version of a patch, other edits to the files the patches touch) is an error
# and nothing is changed.
# Note: checkout.sh copies chromium_git/cef over src/cef, which drops these
# changes; run this script again after a checkout.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
ROOT="${CEF_BUILD_ROOT:-$(dirname "$REPO_DIR")}"
CEF="$ROOT/chromium_git/chromium/src/cef"
[ -d "$CEF" ] || { echo "ERROR: $CEF missing. Run scripts/checkout.sh first." >&2; exit 1; }
# git -C must not fall through to the Chromium repository around src/cef.
[ "$(git -C "$CEF" rev-parse --show-toplevel)" = "$(cd "$CEF" && pwd -P)" ] ||
    { echo "ERROR: $CEF is not the root of a git checkout." >&2; exit 1; }

shopt -s nullglob
cef_patches=("$REPO_DIR"/patches/cef/*.patch)
chromium_patches=("$REPO_DIR"/patches/chromium/*.patch)
shopt -u nullglob
n=${#cef_patches[@]}

# Names of the Chromium patches that CEF patch $1 adds to patch.cfg.
registered() {
    awk '
        /^\+\+\+ / { in_cfg = ($2 == "patch/patch.cfg"); next }
        in_cfg && /^\+[ \t]*.name.[ \t]*:/ { print }
    ' "$1" | sed -E "s/.*'name'[[:space:]]*:[[:space:]]*'([^']+)'.*/\1/"
}

# Every Chromium patch must be registered by exactly one CEF patch.
for p in ${chromium_patches[@]+"${chromium_patches[@]}"}; do
    name="$(basename "$p" .patch)"
    count=0
    for c in ${cef_patches[@]+"${cef_patches[@]}"}; do
        if registered "$c" | grep -qxF "$name"; then count=$((count + 1)); fi
    done
    [ "$count" -eq 1 ] || {
        echo "ERROR: patches/chromium/$name.patch is registered in patch.cfg by $count CEF patches (expected 1)." >&2
        exit 1
    }
done
for c in ${cef_patches[@]+"${cef_patches[@]}"}; do
    for name in $(registered "$c"); do
        [ -f "$REPO_DIR/patches/chromium/$name.patch" ] || {
            echo "ERROR: $(basename "$c") registers $name, but patches/chromium/$name.patch is missing." >&2
            exit 1
        }
    done
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
GIT_DIR_ABS="$(git -C "$CEF" rev-parse --absolute-git-dir)"
HEAD_TREE="$(git -C "$CEF" rev-parse 'HEAD^{tree}')"

# Every path the patches touch and every Chromium patch copy must be a regular
# file when it exists: a symlink (even a dangling one) or a directory there is an
# error before anything is changed.
require_regular() {
    if [ -L "$CEF/$1" ] || { [ -e "$CEF/$1" ] && [ ! -f "$CEF/$1" ]; }; then
        echo "ERROR: $CEF/$1 is a symlink or not a regular file." >&2
        exit 1
    fi
}

# Reads the working tree into index $1: tracked files, files the CEF patches
# add and the Chromium patch copies. Other untracked files are left out.
read_worktree() {
    local idx="$1" c path name
    cp "$GIT_DIR_ABS/index" "$idx"
    GIT_INDEX_FILE="$idx" git -C "$CEF" add -u
    for c in ${cef_patches[@]+"${cef_patches[@]}"}; do
        git -C "$CEF" apply -p0 --numstat "$c" | cut -f3 | while IFS= read -r path; do
            require_regular "$path"
            if [ -e "$CEF/$path" ]; then
                GIT_INDEX_FILE="$idx" git -C "$CEF" add -f -- "$path"
            fi
        done
        for name in $(registered "$c"); do
            path="patch/patches/$name.patch"
            require_regular "$path"
            if [ -e "$CEF/$path" ]; then
                GIT_INDEX_FILE="$idx" git -C "$CEF" add -f -- "$path"
            fi
        done
    done
}

# True if reverting steps $1..1 in index $2 gives HEAD.
has_first_steps() {
    local k="$1" idx="$2" i name blob
    for ((i = k; i >= 1; i--)); do
        for name in $(registered "${cef_patches[i-1]}"); do
            # The copy must be in the tree and byte for byte the file in this
            # repository (cmp, since git's input filters such as autocrlf could
            # hide a difference from a blob comparison).
            GIT_INDEX_FILE="$idx" git -C "$CEF" rev-parse -q --verify ":patch/patches/$name.patch" >/dev/null || return 1
            cmp -s "$CEF/patch/patches/$name.patch" "$REPO_DIR/patches/chromium/$name.patch" || return 1
            GIT_INDEX_FILE="$idx" git -C "$CEF" rm -q --cached -- "patch/patches/$name.patch" >/dev/null
        done
        GIT_INDEX_FILE="$idx" git -C "$CEF" apply --cached --reverse -p0 "${cef_patches[i-1]}" 2>/dev/null || return 1
    done
    [ "$(GIT_INDEX_FILE="$idx" git -C "$CEF" write-tree)" = "$HEAD_TREE" ]
}

read_worktree "$TMP/worktree"
applied=-1
for ((k = n; k >= 0; k--)); do
    cp "$TMP/worktree" "$TMP/try"
    if has_first_steps "$k" "$TMP/try"; then
        applied=$k
        break
    fi
done
if [ "$applied" -lt 0 ]; then
    echo "ERROR: $CEF is not HEAD plus the first k VJDeck patch steps for any k." >&2
    echo "  Something else changed the files the patches touch, or an older version of a" >&2
    echo "  patch is applied. Revert it by hand (git -C src/cef status shows the files)." >&2
    exit 1
fi

# Try the remaining steps on a copy of the index first, so a failure leaves
# the tree untouched.
cp "$TMP/worktree" "$TMP/forward"
for ((i = applied; i < n; i++)); do
    GIT_INDEX_FILE="$TMP/forward" git -C "$CEF" apply --cached -p0 "${cef_patches[i]}" || {
        echo "ERROR: $(basename "${cef_patches[i]}") does not apply to $CEF; nothing was changed." >&2
        exit 1
    }
done

for ((i = 0; i < n; i++)); do
    p="${cef_patches[i]}"
    if ((i < applied)); then
        echo "cef: $(basename "$p") already applied (skipping)"
        for name in $(registered "$p"); do
            echo "chromium: $name.patch already in cef/patch/patches/ (skipping)"
        done
        continue
    fi
    git -C "$CEF" apply -p0 "$p"
    echo "cef: $(basename "$p") applied"
    for name in $(registered "$p"); do
        cp "$REPO_DIR/patches/chromium/$name.patch" "$CEF/patch/patches/"
        echo "chromium: $name.patch copied to cef/patch/patches/"
    done
done

# The tree must now hold every step.
read_worktree "$TMP/worktree"
has_first_steps "$n" "$TMP/worktree" || {
    echo "ERROR: $CEF does not match the patches after applying them." >&2
    exit 1
}
echo "All $n VJDeck patch steps are in $CEF."
