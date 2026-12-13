#!/usr/bin/env bash
set -euo pipefail

# ci-public-strip-check.sh — every sanitizer must strip the same things.
#
# scripts/lib/public-strip.sh is the list of what the public mirror must never
# contain. export-public-github.sh sources it; the history rewriters
# (publish-public-github.sh, lib/mirror-sanitize.sh) run inside a
# `git filter-branch` tree-filter, where sourcing a file from the work tree is
# not reliable (minimal PATH, per-commit subshell), so they keep the names as
# literals. That is the only reason they can drift — and they did: the export
# kept the SSH-credentialed hermes and drone-ci-mcp inputs while the rewrite
# removed them. Drift here is a credential leak, so it fails CI instead of
# depending on somebody comparing three scripts by eye.
#
# Pure bash on purpose: the Drone step runs docker.io/nixos/nix, which ships
# grep/sort/tr/comm but neither python3 nor sed/awk/cmp. A gate that needs any
# of those passes on the developer machine and dies with exit 127 in CI — the
# failure mode that made builds 196/197 red while every local run was green.

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091  # resolved at runtime from $repo_root
. "$repo_root/scripts/lib/public-strip.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT INT TERM

failures=0
fail() {
    printf '  - %s\n' "$*"
    failures=1
}

# Names of a python tuple literal such as ('a', 'b') — one per line, sorted.
literal_names() {
    tr -d "()'\" \t" <<<"$1" | tr ',' '\n' | sort -u | { grep -v '^$' || true; }
}

# Sorted name list of a shell array, read through the public_strip_lines helper.
lib_names() {
    public_strip_lines "$1" | sort -u
}

compare_set() { # $1 = label, $2 = file with expected names, $3 = file with found
    if [ "$(cat "$2")" != "$(cat "$3")" ]; then
        fail "$1 differs from the lib: only-there=[$(comm -13 "$2" "$3" | tr '\n' ' ')] only-in-lib=[$(comm -23 "$2" "$3" | tr '\n' ' ')]"
    fi
}

lib_names PUBLIC_STRIP_INPUTS > "$work/lib-inputs"
lib_names PUBLIC_STRIP_PATHS > "$work/lib-paths"
lib_names PUBLIC_STRIP_TRACKED_TREES > "$work/lib-trees"

for rewriter in publish-public-github.sh lib/mirror-sanitize.sh; do
    src="$repo_root/scripts/$rewriter"

    # flake.nix strip: a literal NAMES tuple.
    if ! grep -qE '^NAMES = \(.*\)$' "$src"; then
        fail "$rewriter: no \`NAMES = (...)\` literal for the flake.nix strip"
    fi
    while read -r literal; do
        [ -n "$literal" ] || continue
        literal_names "${literal#NAMES = }" > "$work/found"
        compare_set "$rewriter flake.nix strip" "$work/lib-inputs" "$work/found"
    done < <(grep -E '^NAMES = \(.*\)$' "$src")

    # flake.lock strip: an inline tuple in the for-loop.
    if ! grep -qE '^for name in \(.*\):$' "$src"; then
        fail "$rewriter: no inline tuple for the flake.lock strip"
    fi
    while read -r literal; do
        [ -n "$literal" ] || continue
        literal="${literal#for name in }"
        literal_names "${literal%:}" > "$work/found"
        compare_set "$rewriter flake.lock strip" "$work/lib-inputs" "$work/found"
    done < <(grep -E '^for name in \(.*\):$' "$src")
done

publish_src="$repo_root/scripts/publish-public-github.sh"

# File wipe in the rewrite: the `rm -f` line that carries settings.nix.
wipe_line="$(grep -E '^rm -f .*settings\.nix.*$' "$publish_src" | head -1)"
if [ -z "$wipe_line" ]; then
    fail "publish: no \`rm -f … settings.nix …\` line for the file wipe"
else
    printf '%s\n' "${wipe_line#rm -f }" | tr ' ' '\n' | sort -u | { grep -v '^$' || true; } > "$work/found"
    compare_set "publish file wipe" "$work/lib-paths" "$work/found"
fi

# Trees in git must be gone entirely from the history.
while read -r tree; do
    [ -n "$tree" ] || continue
    grep -qF "rm -rf $tree" "$publish_src" || fail "publish never removes the tree $tree"
done < "$work/lib-trees"

# The export copies untracked files too, so it must remove every tree in the
# lib (not just the tracked ones) — through the shared array, not a copy.
export_src="$repo_root/scripts/export-public-github.sh"
for array in PUBLIC_STRIP_INPUTS PUBLIC_STRIP_PATHS PUBLIC_STRIP_TREES; do
    grep -qF "$array" "$export_src" || fail "export: does not use the shared $array array"
done

if [ "$failures" -ne 0 ]; then
    echo "ci-public-strip-check: FAIL"
    exit 1
fi

echo "ci-public-strip-check: ok (export, publish and mirror-sanitize strip the same things)"
