# hermes-policy.nix - declarative hermes config management for the
# workstation (the server's managedConfig pattern, scaled down).
#
# The server (nixos-server-base hermes.nix) renders /etc/hermes/
# config.yaml fully from structured settings. On the workstation the
# config is user-owned (wizard edits, model switches, channel config),
# so the split is per leaf instead of per file: the hermes package's
# config-sync module owns exactly the leaves declared in settings —
# providers, pinned settings blocks and secret pointers — and leaves
# the rest of the file alone (per-leaf manifest + prune, idempotent,
# atomic, mode-preserving, one rolling backup).
#
# The mechanism lives in the hermes package
# (nixos/modules/config-sync.nix, scripts/config_sync.py, guarded by
# the eval + end-to-end checks in flake/checks.nix); this module only
# supplies policy and the activation hook — the same posture as the MCP
# plugin modules, which render entries but never write config files.
#
# Policy lives in settings:
#   settings.dev.ai.hermesConfig = {
#     managedBlocks.agent.max_turns = 500;
#     providers.scadsai = { api = "..."; keyEnv = "SCADSAI_API_KEY"; };
#     secrets.enable = true;
#     secretSources.SCADSAI_API_KEY = "%h/.config/sops-nix/secrets/scads-api-key";
#   };
{
  lib,
  pkgs,
  settings,
  inputs,
  ...
}:
let
  # settings layout: the AI block lives under dev (settings.dev.ai.*).
  aiSettings = ((settings.dev or { }).ai or { });
  cfg = aiSettings.hermesConfig or { };
  enabled = cfg.enable or false;
  # The mechanism lives in the hermes package (nixos/modules/config-sync.nix),
  # so it only exists when the curated hermes input is present. The public
  # mirror strips that input (scripts/publish-public-github.sh) — there the
  # policy must degrade instead of breaking evaluation, and an enabled
  # policy must say loudly that its mechanism is missing.
  # Two inputs, one mechanism: hermes owns the renderer/verifier, ai-config
  # owns the data (providers, the shared agent policy). Both are private
  # inputs, so the public mirror strips both — see
  # scripts/publish-public-github.sh.
  available =
    (inputs ? hermes) && (inputs.hermes ? outPath)
    && (inputs ? ai-config) && (inputs.ai-config ? moduleBundle);

  # Declarative config sync. The module renders one payload (providers,
  # managed blocks, secret pointers) and ships the writer + verifier;
  # everything host-specific stays here as policy. lib.evalModules does
  # not evaluate config.assertions on its own, so they are surfaced
  # below and fire through home-manager's assertions.
  configSyncEval =
    if !available then
      null
    else
      lib.evalModules {
        specialArgs = { inherit pkgs; };
        modules =
          # Providers, the shared managed blocks, the plugin union and the
          # secret plumbing come from NixOS/ai-config. The bundle is a flake
          # output, not a path: a rename inside that repo cannot leave this
          # import pointing at nothing.
          (inputs.ai-config.moduleBundle or [ ])
          ++ [
            (import (inputs.hermes + "/nixos/modules/config-sync.nix"))
            { config._module.check = false; }
            {
              # sops belongs to this tree (sops-nix home-manager module), so
              # ai-config must not render `sops.secrets` a second time; the
              # prefix keeps the pointers identical to what sops-nix writes
              # (`%h` is expanded by the generated helper at runtime).
              ai.sops.enable = false;
              ai.secretPathPrefix = "%h/.config/sops-nix/secrets/";
              ai.hermes.enable = true;
              ai.hermesProfile.enable = true;

              # Host-specific extras only. `providers`, `secretSources` and
              # the shared policy live in ai-config now — passing them here
              # as well would be the second copy this split exists to avoid.
              # `ai.providers` is the exception that proves it: the attrset
              # merges into the registry defaults, so a host can add a
              # provider ai-config does not carry (an operator .env key)
              # without restating the ones it does.
              ai.providers = cfg.providers or { };
              j0lab.hermes.configSync = {
                enable = true;
                managedBlocks = cfg.managedBlocks or { };
                externalEnv = cfg.externalEnv or [ ];
                # Union leaf (package-side): host additions are appended to
                # the policy layer's names, never replacing them.
                plugins.enable = cfg.plugins.enable or [ ];
              };
            }
          ];
      };
  configSync = if available then configSyncEval.config.j0lab.hermes.configSync else null;

  # Server-framework parity for the workstation memory stack: render
  # $HERMES_HOME/mem0.json declaratively (mirrors nixos-server-base
  # hermes-mem0.nix renderMemoryBlock for the OSS mode — the mem0
  # plugin's native config file; secrets never enter store paths, the
  # OSS providers here are loopback-only ollama/qdrant). Fully managed
  # file (no user merge): a write only happens on content change.
  mem0Config = aiSettings.hermesMem0 or { };
  mem0Enabled = mem0Config.enable or false;
  mem0Json = builtins.toJSON {
    mode = "oss";
    user_id = mem0Config.userId or "jonas";
    agent_id = mem0Config.agentId or "hermes-jonas-pc";
    sync_max_chars = mem0Config.syncMaxChars or 1800;
    oss = {
      llm = {
        provider = (mem0Config.oss or { }).llm.provider or "ollama";
        config = {
          model = (mem0Config.oss or { }).llm.model or "";
          ollama_base_url = (mem0Config.oss or { }).llm.baseUrl or "http://127.0.0.1:11434";
        };
      };
      embedder = {
        provider = (mem0Config.oss or { }).embedder.provider or "ollama";
        config = {
          model = (mem0Config.oss or { }).embedder.model or "";
          ollama_base_url = (mem0Config.oss or { }).embedder.baseUrl or "http://127.0.0.1:11434";
          embedding_dims = (mem0Config.oss or { }).embedder.dims or 768;
        };
      };
      vector_store = {
        provider = "qdrant";
        config =
          if (mem0Config.oss or { }).qdrantUrl != null then
            { url = mem0Config.oss.qdrantUrl; }
          else
            { path = (mem0Config.oss or { }).qdrantPath or ""; };
      };
    };
  };

  mem0ConfigWriter = pkgs.writeShellApplication {
    name = "hermes-mem0-config";
    runtimeInputs = [
      (pkgs.python3.withPackages (pythonPackages: [ pythonPackages.pyyaml ]))
    ];
    text = ''
      config_file="$HOME/.hermes/mem0.json"
      mkdir -p "$(dirname "$config_file")"
      HERMES_MEM0_DESIRED=${lib.escapeShellArg mem0Json} \
        HERMES_MEM0_FILE="$config_file" \
        ${pkgs.python3.withPackages (pythonPackages: [ pythonPackages.pyyaml ])}/bin/python <<'PY'
      import json
      import os
      from pathlib import Path

      path = Path(os.environ["HERMES_MEM0_FILE"])
      desired = json.loads(os.environ["HERMES_MEM0_DESIRED"])
      try:
          current = json.loads(path.read_text(encoding="utf-8"))
      except (OSError, ValueError):
          current = None
      if current == desired:
          raise SystemExit(0)
      backup = path.with_suffix(".json.pre-policy")
      if path.exists():
          backup.write_text(path.read_text(encoding="utf-8"), encoding="utf-8")
      path.write_text(json.dumps(desired, indent=2) + "\n", encoding="utf-8")
      PY
    '';
  };
in
let
  # Curated skills from the hermes package (the overlay alias
  # hermes-agent-ext = the hermes-mem0 variant) via passthru.skills —
  # the same package the runtime uses, so skills track the package.
  hermesSkillsSource =
    if (pkgs.hermes-agent-ext or null) != null
    && (pkgs.hermes-agent-ext.passthru.skills or null) != null
    then pkgs.hermes-agent-ext
    else null;

  # The package's user-plugins tree (web-donsetch, gitea, drone-ci —
  # Agent Plugins v1 + web plugin). Same package the runtime uses.
  hermesUserPluginsSource =
    if (pkgs.hermes-agent-ext or null) != null
    then "${pkgs.hermes-agent-ext}/share/hermes/user-plugins"
    else null;

  # Curated-skills sync — the server-framework pattern (hermes-skills.nix
  # syncScript semantics): rsync adds/updates the package's curated skill
  # layer into $HERMES_HOME/skills/, keeps agent-created skills outside
  # the curated tree, excludes the skill index cache. NO --delete: the
  # workstation tree also holds agent-owned skills (59 categories
  # grown since September), so a dropped/renamed package skill lingers
  # rather than vanishing. Idempotent (rsync -a skips unchanged files).
  skillsSyncScript = pkgs.writeShellApplication {
    name = "hermes-skills-sync";
    runtimeInputs = [ pkgs.rsync ];
    text = ''
      src="${hermesSkillsSource}/skills"
      dst="$HOME/.hermes/skills"
      [ -d "$src" ] || { echo "hermes-skills-sync: no curated skills in the hermes package" >&2; exit 0; }
      mkdir -p "$dst"
      ${pkgs.rsync}/bin/rsync -a \
        --exclude index-cache/ --exclude __pycache__ \
        "$src"/ "$dst"/
    '';
  };

  # User-plugins sync — the package ships its Agent Plugins v1 + web
  # plugin trees under share/hermes/user-plugins/. Workstation mirror
  # of the server hosts' ExecStartPre copy: one symlink per package
  # plugin into $HERMES_HOME/plugins/ (auto-updates on every rebuild;
  # hermes resolves plugin roots through the symlink). NO pruning: the
  # plugins dir also holds agent-owned/other-source plugins
  # (j0nix-ai-image, j0nix-donsetch), same policy as the skills sync.
  pluginsSyncScript = pkgs.writeShellApplication {
    name = "hermes-plugins-sync";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      src="${hermesUserPluginsSource}"
      dst="$HOME/.hermes/plugins"
      [ -d "$src" ] || { echo "hermes-plugins-sync: no user-plugins in the hermes package" >&2; exit 0; }
      mkdir -p "$dst"
      for plugin in "$src"/*; do
          name="$(basename "$plugin")"
          ln -sfn "$plugin" "$dst/$name"
      done
    '';
  };

  # MCP token upsert — the gitea/drone-ci agent plugins read
  # GITEA_TOKEN/DRONE_TOKEN from the profile .env via the mcp.json
  # ${VAR} interpolation (secret scope). The sops-provisioned token
  # files (~/.config/sops-nix/secrets/, user sops-nix activation) are
  # the source of truth; upsert the two keys into ~/.hermes/.env
  # idempotently, preserving every other key and the file mode. A
  # missing token file skips only its own key (server hosts use the
  # sops.secrets token-file contract instead).
  hermesMcpCfg = aiSettings.hermesMcp or { };
  giteaTokenFile = "$HOME/.config/sops-nix/secrets/${hermesMcpCfg.gitea.tokenSecretName or "gitea-mcp-token"}";
  droneTokenFile = "$HOME/.config/sops-nix/secrets/${hermesMcpCfg.droneCi.tokenSecretName or "drone-ci-mcp-token"}";
  envSyncScript = pkgs.writeShellApplication {
    name = "hermes-env-sync";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      env_file="$HOME/.hermes/.env"
      mkdir -p "$(dirname "$env_file")"
      touch "$env_file"
      chmod 0600 "$env_file"
      upsert() {
          key="$1"
          value="$2"
          if grep -q "^''${key}=" "$env_file"; then
              sed -i "s|^''${key}=.*|''${key}=$value|" "$env_file"
          else
              printf '%s=%s\n' "$key" "$value" >> "$env_file"
          fi
      }
      [ -f "${giteaTokenFile}" ] && upsert GITEA_TOKEN "$(cat "${giteaTokenFile}")"
      [ -f "${droneTokenFile}" ] && upsert DRONE_TOKEN "$(cat "${droneTokenFile}")"
      chmod 0600 "$env_file"
    '';
  };
in
{
  config = lib.mkMerge [
    # Module assertions (dangling keyEnv, empty api, noAuth+keyEnv, …) plus
    # one for the missing mechanism: enabling the policy without the curated
    # hermes input would silently manage nothing.
    {
      assertions =
        lib.optionals available (configSyncEval.config.assertions or [ ])
        ++ lib.optional (enabled && !available) {
          assertion = false;
          message = "settings.dev.ai.hermesConfig.enable = true needs two inputs: the curated hermes package (the config-sync mechanism) and ai-config (providers + shared policy). The public mirror strips both, so the policy cannot be applied — add the flake inputs or set dev.ai.hermesConfig.enable = false.";
        };
    }
    (lib.mkIf (enabled && available) {
      # Apply the declared leaves, then prove the file matches them —
      # a failed apply must fail the activation, not leave a half
      # written config behind (the writer is atomic, so the file is
      # either old or new).
      home.activation.hermesConfigSync = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        $DRY_RUN_CMD ${lib.getExe configSync.renderer}
        $DRY_RUN_CMD ${lib.getExe configSync.verifier}
      '';
    })
    (lib.mkIf mem0Enabled {
      home.activation.hermesMem0Config = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        $DRY_RUN_CMD ${lib.getExe mem0ConfigWriter}
      '';
    })
    (lib.mkIf (hermesSkillsSource != null) {
      home.activation.hermesSkillsSync = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        $DRY_RUN_CMD ${lib.getExe skillsSyncScript}
      '';
    })
    (lib.mkIf (hermesUserPluginsSource != null) {
      home.activation.hermesPluginsSync = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        $DRY_RUN_CMD ${lib.getExe pluginsSyncScript}
      '';
    })
    (lib.mkIf enabled {
      home.activation.hermesEnvSync = lib.hm.dag.entryAfter [
        "writeBoundary"
        "hermesConfigSync"
      ] ''
        $DRY_RUN_CMD ${lib.getExe envSyncScript}
      '';
    })
  ];
}
