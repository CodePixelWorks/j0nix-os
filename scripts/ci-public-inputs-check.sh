#!/usr/bin/env bash
set -euo pipefail

# ci-public-inputs-check.sh — guard: the user modules must still EVALUATE
# when the private flake inputs are absent.
#
# Why: scripts/publish-public-github.sh strips the private inputs (hermes,
# drone-ci-mcp, j0nix-identity-secrets, resolve-patch) from the public
# mirror, and every consumer is supposed to degrade via
# `(inputs.<name> or { })`. A plain `(inputs.hermes + "/…")` breaks that
# silently: the private build stays green because the input exists there,
# while the public mirror dies with "attribute 'hermes' missing".
#
# This check evaluates nix/user/ai/hermes-policy.nix with inputs = { }
# (the public-mirror situation) and two policy settings:
#   1. disabled  -> the module must evaluate and register NO activation
#   2. enabled   -> it must FAIL with its own assertion (the mechanism it
#                   needs ships in the hermes package), not with an
#                   evaluation error about a missing attribute
#
# The verdict is computed inside the Nix expression (`throw`), so this script
# needs nothing but nix itself: the Drone step runs in docker.io/nixos/nix,
# which has no python3, and a python post-processor there fails with exit 127.
#
# Cheap on purpose: no export, no host eval, ~seconds.

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT INT TERM

emit() {
    # $1 = enable flag, $2 = output file, $3 = verdict name
    enable=$1
    out=$2
    verdict=$3

    {
        printf 'let\n'
        printf '  flake = builtins.getFlake "git+file://%s";\n' "$repo_root"
        cat <<'NIX'
  pkgs = flake.inputs.nixpkgs.legacyPackages.x86_64-linux;
  # hermes-policy passes lib through to lib.hm.dag (home-manager extends
  # lib with that); stub it so no home-manager checkout is needed here.
  lib = flake.inputs.nixpkgs.lib.extend (
    _final: _prev: { hm.dag.entryAfter = _after: value: value; }
  );
  eval = lib.evalModules {
    modules = [
NIX
        printf '      (import %s/nix/user/ai/hermes-policy.nix)\n' "$repo_root"
        cat <<'NIX'
      # The policy only contributes home.activation entries and assertions;
      # declare just those so no home-manager checkout is needed.
      {
        options.home.activation = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
        options.assertions = lib.mkOption {
          type = lib.types.listOf lib.types.unspecified;
          default = [ ];
        };
      }
    ];
    specialArgs = {
      inherit lib pkgs;
NIX
        printf '      settings.dev.ai.hermesConfig = { enable = %s; };\n' "$enable"
        cat <<'NIX'
      # exactly what the public mirror has: no hermes input
      inputs = { };
    };
  };
  activations = builtins.attrNames eval.config.home.activation;
  # only the assertions the policy itself contributes
  failing = map (a: a.message) (builtins.filter (a: !a.assertion) eval.config.assertions);
in
NIX
        case "$verdict" in
            no-activation)
                cat <<'NIX'
if activations != [ ] then
  throw "FAIL: policy registered ${builtins.toJSON activations} without the hermes input"
else
  "  ok: no hermesConfig activation without the hermes input"
NIX
                ;;
            assertion)
                cat <<'NIX'
if failing == [ ] then
  throw "FAIL: enabled policy without the hermes input produced no failing assertion"
else
  "  ok: enabled policy fails with its own assertion instead of an eval error"
NIX
                ;;
            *)
                echo "emit: unknown verdict $verdict" >&2
                return 1
                ;;
        esac
    } > "$out"
}

emit false "$work/disabled.nix" no-activation
emit true "$work/enabled.nix" assertion

echo ">>> hermes policy without private inputs (public mirror): disabled"
nix eval --impure --raw --file "$work/disabled.nix"

echo ">>> hermes policy without private inputs (public mirror): enabled"
nix eval --impure --raw --file "$work/enabled.nix"

echo "ci-public-inputs-check: ok (hermes policy degrades without the private input)"
