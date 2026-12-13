#!/bin/sh
# Static lint gate for the Nix tree — the Drone counterpart of `deadnix`.
#
# Why this exists: deadnix found 41 unused declarations (dead let
# bindings carrying up to 64 lines each, unused module arguments) that no
# pipeline step ever noticed, because the flake has no `checks` output and
# ci-flake-check.sh only evaluates. Evaluation cannot see dead code, so
# the class grows back silently. This gate makes it loud.
#
# The tools come from the flake's own nixpkgs input (--inputs-from .), so
# the version is pinned by flake.lock and the derivation is already in the
# store of any machine that builds this flake — no separate tool pin.
#
# statix is intentionally NOT gated yet: it reports ~226 stylistic
# findings (manual_inherit, useless_has_attr, parens), i.e. a baseline that
# has to be worked down with an explicit ignore list first. Gating it now
# would only teach everyone to ignore a red pipeline.

set -eu

cd "$(dirname "$0")/.."

lint_tool() {
    tool=$1
    shift
    nix run --inputs-from . "nixpkgs#$tool" -- "$@"
}

echo ">>> deadnix (unused declarations)"
lint_tool deadnix --no-underscore --fail .
echo "ci-lint: ok (no unused declarations)"
