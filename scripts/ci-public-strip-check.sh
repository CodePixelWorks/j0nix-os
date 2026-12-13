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

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091  # resolved at runtime from $repo_root
. "$repo_root/scripts/lib/public-strip.sh"

STRIP_INPUTS="$(public_strip_lines PUBLIC_STRIP_INPUTS)" \
STRIP_PATHS="$(public_strip_lines PUBLIC_STRIP_PATHS)" \
STRIP_TRACKED_TREES="$(public_strip_lines PUBLIC_STRIP_TRACKED_TREES)" \
python3 - \
  "$repo_root/scripts/publish-public-github.sh" \
  "$repo_root/scripts/lib/mirror-sanitize.sh" \
  "$repo_root/scripts/export-public-github.sh" <<'PY'
import ast
import os
import re
import sys

rewriters, export_path = sys.argv[1:-1], sys.argv[-1]
inputs = set(filter(None, os.environ["STRIP_INPUTS"].splitlines()))
paths = set(filter(None, os.environ["STRIP_PATHS"].splitlines()))
tracked_trees = set(filter(None, os.environ["STRIP_TRACKED_TREES"].splitlines()))

failures = []


def compare(where, found):
    if found != inputs:
        failures.append(
            f"{where} differs from the lib: only-there={sorted(found - inputs)} "
            f"only-in-lib={sorted(inputs - found)}"
        )


for path in rewriters:
    label = os.path.basename(path)
    src = open(path).read()

    # flake.nix strip: a literal NAMES tuple.
    found_names = re.findall(r"^NAMES = (\(.*\))$", src, re.MULTILINE)
    if not found_names:
        failures.append(f"{label}: no `NAMES = (...)` literal for the flake.nix strip")
    for literal in found_names:
        compare(f"{label} flake.nix strip", set(ast.literal_eval(literal)))

    # flake.lock strip: an inline tuple in the for-loop.
    found_loops = re.findall(r"^for name in (\(.*\)):$", src, re.MULTILINE)
    if not found_loops:
        failures.append(f"{label}: no inline tuple for the flake.lock strip")
    for literal in found_loops:
        compare(f"{label} flake.lock strip", set(ast.literal_eval(literal)))

# File wipe in the rewrite: the `rm -f` line that carries settings.nix.
publish_src = open(rewriters[0]).read()
m = re.search(r"^rm -f (.*settings\.nix.*)$", publish_src, re.MULTILINE)
if not m:
    failures.append("publish: no `rm -f … settings.nix …` line for the file wipe")
else:
    found = set(m.group(1).split())
    if found != paths:
        failures.append(
            f"publish file wipe differs from the lib: only-there={sorted(found - paths)} "
            f"only-in-lib={sorted(paths - found)}"
        )

# Trees in git must be gone entirely from the history.
for tree in sorted(tracked_trees):
    if f"rm -rf {tree}" not in publish_src:
        failures.append(f"publish never removes the tree {tree}")

# The export copies untracked files too, so it must remove every tree in the
# lib (not just the tracked ones) — through the shared array, not a copy.
export_src = open(export_path).read()
for array in ("PUBLIC_STRIP_INPUTS", "PUBLIC_STRIP_PATHS", "PUBLIC_STRIP_TREES"):
    if array not in export_src:
        failures.append(f"export: does not use the shared {array} array")

if failures:
    print("ci-public-strip-check: FAIL")
    for failure in failures:
        print("  - " + failure)
    sys.exit(1)

print("ci-public-strip-check: ok (export, publish and mirror-sanitize strip the same things)")
PY
