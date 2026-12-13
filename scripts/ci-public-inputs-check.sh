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
# Cheap on purpose: no export, no host eval, ~seconds.

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT INT TERM

emit() {
  # $1 = enable flag, $2 = output file
  cat > "$2" <<NIX
let
  flake = builtins.getFlake "git+file://${repo_root}";
  pkgs = flake.inputs.nixpkgs.legacyPackages.x86_64-linux;
  # hermes-policy passes lib through to lib.hm.dag (home-manager extends
  # lib with that); stub it so no home-manager checkout is needed here.
  lib = flake.inputs.nixpkgs.lib.extend (
    _final: _prev: { hm.dag.entryAfter = _after: value: value; }
  );
  eval = lib.evalModules {
    modules = [
      (import ${repo_root}/nix/user/ai/hermes-policy.nix)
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
      settings.dev.ai.hermesConfig = { enable = $1; };
      # exactly what the public mirror has: no hermes input
      inputs = { };
    };
  };
in {
  activation = builtins.attrNames eval.config.home.activation;
  assertions = map (a: a.assertion) eval.config.assertions;
}
NIX
}

emit false "$work/disabled.nix"
emit true "$work/enabled.nix"

echo ">>> hermes policy without private inputs (public mirror): disabled"
nix eval --impure --json --file "$work/disabled.nix" > "$work/disabled.json"
python3 - "$work/disabled.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
active = [name for name in data["activation"] if name.startswith("hermesConfig")]
if active:
    sys.exit(f"FAIL: policy registered {active} without the hermes input")
print("  ok: no hermesConfig activation without the hermes input")
PY

echo ">>> hermes policy without private inputs (public mirror): enabled"
nix eval --impure --json --file "$work/enabled.nix" > "$work/enabled.json"
python3 - "$work/enabled.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
failed = [a for a in data["assertions"] if not a]
if not failed:
    sys.exit("FAIL: enabled policy without the hermes input produced no failing assertion")
print("  ok: enabled policy fails with its own assertion instead of an eval error")
PY

echo "ci-public-inputs-check: ok (hermes policy degrades without the private input)"
