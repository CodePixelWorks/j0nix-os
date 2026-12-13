#!/usr/bin/env bash
# shellcheck disable=SC2034  # consumed by the sourcing scripts, not here
# scripts/lib/public-strip.sh — the single list of what the public mirror
# must never contain.
#
# Sourced by export-public-github.sh. publish-public-github.sh runs the same
# strip inside a `git filter-branch` tree-filter, where sourcing a file from
# the work tree is not reliable (minimal PATH, per-commit subshell), so it
# carries the names as literals. scripts/ci-public-strip-check.sh fails when
# the two drift apart — they did once: the export script stripped two of the
# four private inputs, so an export of the tree still pointed at the
# SSH-credentialed hermes input.
#
# Callers pass the arrays to python via the helper below, not by hand.

# Private flake inputs (all git+ssh://git@git.j0lab.xyz, i.e. URLs that embed
# credentials). Every consumer must degrade via `(inputs.<name> or { })`.
PUBLIC_STRIP_INPUTS=(resolve-patch j0nix-identity-secrets hermes drone-ci-mcp)

# Files and trees that carry secrets or machine identity.
PUBLIC_STRIP_PATHS=(
  .sops.yaml
  settings.nix
  profiles/desktop/details.nix
  profiles/desktop/hardware-configuration.nix
)
PUBLIC_STRIP_TREES=(secrets/identity secrets/.backups)
# Which of those are actually in git. `secrets/.backups` is gitignored (local
# SOPS rekey backups), so only a working-tree export can contain it; the
# history rewrite never sees it. The check asserts publish drops the tracked
# ones and that export drops all of them.
PUBLIC_STRIP_TRACKED_TREES=(secrets/identity)
# Directories that survive as templates (*.example) only.
PUBLIC_STRIP_EXAMPLE_DIRS=(secrets/hosts secrets/users)

# public_strip_lines ARRAY_NAME — print one entry per line (for python).
public_strip_lines() {
  local -n _strip_arr="$1"
  printf '%s\n' "${_strip_arr[@]}"
}
