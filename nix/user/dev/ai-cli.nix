{
  config,
  inputs,
  lib,
  pkgs,
  settings,
  ...
}:
let
  dev = settings.dev or { };
  ai = dev.ai or { };
  imageCfg = ai.image or { };
  imageEnabled = imageCfg.enable or false;
  imageBaseDir = imageCfg.baseDir or "/mnt/LinuxData/ai";
  imageModelsDir = imageCfg.modelsDir or "${imageBaseDir}/models";
  imageDownloadsDir = imageCfg.downloadsDir or "${imageBaseDir}/downloads";
  imageOutputsDir = imageCfg.outputsDir or "${imageBaseDir}/outputs";
  imageInputsDir = imageCfg.inputsDir or "${imageBaseDir}/input";
  imageWorkflowsDir = imageCfg.workflowsDir or "${imageBaseDir}/workflows";
  imageCacheDir = imageCfg.cacheDir or "${imageBaseDir}/cache";
  imageStateDir = imageCfg.stateDir or "${imageBaseDir}/state";
  imageHost = imageCfg.host or "127.0.0.1";
  imageRuntime = imageCfg.runtime or "rootful";
  imageRootlessUser = imageCfg.rootlessUser or null;
  rootlessComfyEnabled = imageEnabled
    && imageRuntime == "rootless"
    && imageRootlessUser == (settings.username or "");
  imageApps = imageCfg.apps or { };
  imageComfyEnabled = (imageApps.comfyui or { }).enable or true;
  imageComfyPort = (imageApps.comfyui or { }).port or 8188;
  imageComfy = imageApps.comfyui or { };
  imageComfyImage = imageComfy.image or "ghcr.io/ai-dock/comfyui:latest-cuda";
  imageComfyContainerPort = imageComfy.containerPort or 8188;
  imageComfyArgs = imageComfy.comfyArgs or "--listen 0.0.0.0";
  imageComfyEnvironment = imageComfy.environment or { };
  imageComfyVolumes = [
    "${imageStateDir}/comfyui:/workspace"
    "${imageModelsDir}:/workspace/ComfyUI/models"
    "${imageDownloadsDir}:/workspace/ComfyUI/models/downloads"
    "${imageOutputsDir}/comfyui:/workspace/ComfyUI/output"
    "${imageInputsDir}:/workspace/ComfyUI/input"
    "${imageWorkflowsDir}/comfyui:/workspace/ComfyUI/user/default/workflows"
    "${imageCacheDir}:/data/cache"
  ] ++ (imageComfy.volumes or [ ]);
  imageReloadOnModelChanges = imageCfg.reloadOnModelChanges or true;
  imageModelWatchDirs = lib.unique (builtins.attrValues imageModelDirs);
  rootlessComfyStart = pkgs.writeShellApplication {
    name = "j0nix-rootless-comfyui-start";
    runtimeInputs = [ pkgs.docker ];
    text = ''
      set -eu
      export DOCKER_HOST="unix://''${XDG_RUNTIME_DIR}/docker.sock"
      exec docker run \
        --name ai-comfyui \
        --rm \
        --pull missing \
        ${lib.concatMapStringsSep " " (volume: "-v ${lib.escapeShellArg volume}") imageComfyVolumes} \
        -e COMFYUI_ARGS=${lib.escapeShellArg imageComfyArgs} \
        -e COMFYUI_PORT_HOST=${toString imageComfyContainerPort} \
        -e HF_HOME=/data/cache/huggingface \
        -e HUGGINGFACE_HUB_CACHE=/data/cache/huggingface/hub \
        -e PGID=${toString (imageCfg.gid or 100)} \
        -e PUID=${toString (imageCfg.uid or 1000)} \
        -e TRANSFORMERS_CACHE=/data/cache/huggingface/transformers \
        -e WEB_ENABLE_AUTH=false \
        -e XDG_CACHE_HOME=/data/cache/xdg \
        ${lib.concatStringsSep " " (lib.mapAttrsToList (name: value: "-e ${lib.escapeShellArg "${name}=${toString value}"}") imageComfyEnvironment)} \
        -p ${lib.escapeShellArg "${imageHost}:${toString imageComfyPort}:${toString imageComfyContainerPort}"} \
        --device=nvidia.com/gpu=all \
        ${lib.escapeShellArg imageComfyImage}
    '';
  };
  rootlessComfyStop = pkgs.writeShellApplication {
    name = "j0nix-rootless-comfyui-stop";
    runtimeInputs = [ pkgs.docker ];
    text = ''
      export DOCKER_HOST="unix://''${XDG_RUNTIME_DIR}/docker.sock"
      docker stop ai-comfyui 2>/dev/null || true
    '';
  };
  rootlessComfyModelWatcher = pkgs.writeShellApplication {
    name = "j0nix-rootless-comfyui-model-watcher";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.inotify-tools
      pkgs.systemd
    ];
    text = ''
      set -eu

      model_dirs=(${lib.concatMapStringsSep " " lib.escapeShellArg imageModelWatchDirs})
      for model_dir in "''${model_dirs[@]}"; do
        mkdir -p "$model_dir"
      done

      # A model is only considered visible after its temporary download has
      # been closed/moved. Ignore partial files to avoid restarting repeatedly.
      inotifywait --monitor --recursive \
        --event close_write,moved_to,create,delete,move \
        --format '%w%f' \
        "''${model_dirs[@]}" | while IFS= read -r changed_path; do
          case "$changed_path" in
            *.part|*.partial|*.tmp)
              continue
              ;;
          esac
          sleep 2
          systemctl --user try-restart ai-comfyui.service || true
        done
    '';
  };
  imageInvokePort = (imageApps.invoke or { }).port or 9090;
  imageModelSubdirs = imageCfg.modelSubdirs or [
    "checkpoints"
    "clip"
    "clip_vision"
    "controlnet"
    "diffusion_models"
    "embeddings"
    "loras"
    "unet"
    "upscale_models"
    "vae"
  ];
  imageModelDirs = imageCfg.modelDirs or (
    builtins.listToAttrs (
      map (name: {
        inherit name;
        value = "${imageModelsDir}/${name}";
      }) imageModelSubdirs
    )
  );
  enabled = (dev.enable or true) && (ai.enable or true);
  installScope = ai.installScope or "system"; # "system" | "user"
  preferredTerminal = settings.preferredTerminal or "kitty";
  codex = import ../../system/dev/codex.nix {
    inherit
      inputs
      lib
      pkgs
      settings
      ;
  };
  codexEnabled = codex.enabled;
  ncpEnabled = ai.ncp or true;
  kiloCodeEnabled = ai.kiloCode or true;
  opencodeEnabled = ai.opencode or true;
  claudeCodeEnabled = ai.claudeCode or true;
  antigravityEnabled = ai.antigravity or (ai.gemini or true);
  antigravityDesktopEntry = ai.antigravityDesktopEntry or (ai.geminiDesktopEntry or true);
  hermesEnabled = ai.hermes or true;
  hermesImageEnabled = hermesEnabled && imageEnabled;
  hermesMcpCfg = ai.hermesMcp or { };
  hermesGiteaCfg = hermesMcpCfg.gitea or { };
  hermesGiteaEnabled = hermesEnabled && (hermesGiteaCfg.enable or false);
  # The donsetch web_search/web_extract backends are provided by the
  # web-donsetch plugin shipped with the curated hermes-package (see
  # flake.nix hermes input), synced into ~/.hermes/plugins/.
  # It is NOT auto-enabled: a plugin only registers its provider when its
  # name sits in `plugins.enabled` in config.yaml. Enabling is policy and
  # lives in the hermes package's config-sync module
  # (settings.dev.ai.hermesConfig.plugins.enable — a union leaf, so the
  # list cannot be emptied by a pin and a renamed plugin cannot silently
  # lose its provider).
  # We deliberately do NOT register a second donsetch MCP server here:
  # that would expose a parallel `mcp__donsetch__*` tool surface on top
  # of the built-in web tools that already route to donsetch via the
  # backend plugin. For the same reason there is no
  # settings.dev.ai.hermesMcp.donsetch block — the renderer would ignore
  # it and it would read like a knob that does nothing.
  # The retired standalone plugin name (pre-package). Only the prune
  # remains here: the list itself is rendered by the package's
  # config-sync union (see above), this is host history.
  hermesRetiredPlugins = [ "j0nix-donsetch" ];
  # ── hermesMcp settings reads (kept; consumed by the plugin eval) ─
  hermesOpnsenseCfg = hermesMcpCfg.opnsense or { };
  hermesOpnsenseEnabled = hermesEnabled && (hermesOpnsenseCfg.enable or false);
  hermesOpnsenseApiKeySecretName = hermesOpnsenseCfg.apiKeySecretName or "opnsense-api-key";
  hermesOpnsenseApiSecretSecretName = hermesOpnsenseCfg.apiSecretSecretName or "opnsense-api-secret";
  hermesOpnsenseApiKeySecretAvailable = lib.hasAttrByPath [ hermesOpnsenseApiKeySecretName ] (
    config.sops.secrets or { }
  );
  hermesOpnsenseApiSecretSecretAvailable = lib.hasAttrByPath [ hermesOpnsenseApiSecretSecretName ] (
    config.sops.secrets or { }
  );
  hermesOpnsenseApiKeySecretPath =
    if hermesOpnsenseApiKeySecretAvailable then
      config.sops.secrets.${hermesOpnsenseApiKeySecretName}.path
    else
      "/missing/${hermesOpnsenseApiKeySecretName}";
  hermesOpnsenseApiSecretSecretPath =
    if hermesOpnsenseApiSecretSecretAvailable then
      config.sops.secrets.${hermesOpnsenseApiSecretSecretName}.path
    else
      "/missing/${hermesOpnsenseApiSecretSecretName}";
  hermesOpnsenseUrl = hermesOpnsenseCfg.url or "";
  hermesOpnsenseUrlHost = lib.head (
    lib.splitString ":" (
      lib.head (
        lib.splitString "/" (
          lib.removePrefix "https://" (lib.removePrefix "http://" hermesOpnsenseUrl)
        )
      )
    )
  );
  hermesOpnsenseUrlPrivate =
    lib.hasPrefix "localhost" hermesOpnsenseUrlHost
    || builtins.match "10\\..*" hermesOpnsenseUrlHost != null
    || builtins.match "192\\.168\\..*" hermesOpnsenseUrlHost != null
    || builtins.match "172\\.(1[6-9]|2[0-9]|3[0-1])\\..*" hermesOpnsenseUrlHost != null
    || builtins.match "127\\..*" hermesOpnsenseUrlHost != null
    || builtins.match "169\\.254\\..*" hermesOpnsenseUrlHost != null
    || hermesOpnsenseUrlHost == "[::1]"
    || lib.hasPrefix "fe80:" hermesOpnsenseUrlHost
    || lib.hasPrefix "fc" hermesOpnsenseUrlHost
    || lib.hasPrefix "fd" hermesOpnsenseUrlHost;
  hermesGiteaHost = hermesGiteaCfg.host or "https://gitea.com";
  hermesGiteaTokenSecretName = hermesGiteaCfg.tokenSecretName or "gitea-mcp-token";
  # Workstation fallback: the fleet tokens live as user-readable sops
  # files in ~/.config/sops-nix/secrets/ (same files the token wrappers
  # read). The NixOS sops.secrets scope only exists on server hosts —
  # without this fallback the rendered entry pointed at /missing/… and
  # the hermes-mcp-sync REMOVED the gitea server from the config.
  hermesGiteaTokenFileFallback =
    "/home/jonas/.config/sops-nix/secrets/${hermesGiteaTokenSecretName}";
  hermesGiteaTokenAvailable = lib.hasAttrByPath [ hermesGiteaTokenSecretName ] (
    config.sops.secrets or { }
  );
  hermesGiteaTokenPath =
    if hermesGiteaTokenAvailable then
      config.sops.secrets.${hermesGiteaTokenSecretName}.path
    else
      hermesGiteaTokenFileFallback;
  # Drone CI MCP — fleet's Drone instance exposed as MCP tools; the
  # plugin module's token wrapper reads the sops-provisioned file at
  # runtime (no native *_FILE support in the binary).
  hermesDroneCfg = hermesMcpCfg.droneCi or { };
  hermesDroneEnabled = hermesEnabled && (hermesDroneCfg.enable or false);
  hermesDroneServerUrl = hermesDroneCfg.serverUrl or "https://ci.j0lab.xyz";
  hermesDroneTokenSecretName = hermesDroneCfg.tokenSecretName or "drone-ci-mcp-token";
  hermesDroneTokenAvailable = lib.hasAttrByPath [ hermesDroneTokenSecretName ] (
    config.sops.secrets or { }
  );
  hermesDroneTokenPath =
    if hermesDroneTokenAvailable then
      config.sops.secrets.${hermesDroneTokenSecretName}.path
    else
      "/missing/${hermesDroneTokenSecretName}";
  hermesDronePackage = pkgs.drone-ci-mcp or null;
  # Default to the full tool surface (6 read + 4 write). Set
  # `hermesMcp.droneCi.enableWrites = false` to opt back into the
  # readonly 6-tool profile (build_restart/promote/stop, cron_trigger
  # hidden from the model entirely).
  hermesDroneEnableWrites = hermesDroneCfg.enableWrites or true;
  # ── MCP plugin modules (hermes-package nixosModules) ─────────────
  # The hand-written per-server wiring (wrapper scripts, env
  # rendering, per-server assertions) is replaced by the typed plugin
  # modules from the curated hermes-package (nixos/modules/mcp):
  # settings stay in settings.nix (hermesMcp.<name>.*), rendering
  # happens in lib.evalModules per user via the tested modules, and
  # this file only maps settings -> plugin options and reads the
  # rendered entries. Contract: nixos/modules/mcp/README.md.
  # The curated hermes-package (flake input) provides the plugin
  # modules AND the server packages (flake/packages.nix outputs). The
  # host overlay exposes gitea-mcp/comfy-mcp/drone-ci-mcp; opnsense-mcp
  # ships only as a hermes-package package output (not in the host
  # overlay), so resolve it from the flake input directly. The public
  # mirror has no hermes input: plugin rendering falls back to empty
  # and the servers stay unconfigured (same behavior as before — the
  # old npx wrapper path is gone with the hand-written wiring).
  hermesSystem = pkgs.stdenv.hostPlatform.system;
  hermesMcpPackageFromHermes = name:
    (((inputs.hermes or { }).packages or { }).${hermesSystem} or { }).${name} or null;
  # Dev-workspace MCP servers (Rust/* flake inputs, same pins as
  # server-base). Each input exposes packages.<system>.<name>.
  devMcpPackageFromInput = name: input:
    (((inputs.${input} or { }).packages or { }).${hermesSystem} or { }).${name} or null;
  hermesNilMcpPackage = devMcpPackageFromInput "nil-mcp" "nil-mcp";
  hermesRustAnalyzerMcpPackage = devMcpPackageFromInput "rust-analyzer-mcp" "rust-analyzer-mcp";
  hermesFileToolboxMcpPackage = devMcpPackageFromInput "file-toolbox-mcp" "file-toolbox-mcp";
  hermesNilCfg = hermesMcpCfg.nil or { };
  hermesNilEnabled = hermesEnabled && (hermesNilCfg.enable or false) && hermesNilMcpPackage != null;
  hermesRustAnalyzerCfg = hermesMcpCfg.rust-analyzer or { };
  hermesRustAnalyzerEnabled = hermesEnabled && (hermesRustAnalyzerCfg.enable or false) && hermesRustAnalyzerMcpPackage != null;
  hermesFileToolboxCfg = hermesMcpCfg.file-toolbox or { };
  hermesFileToolboxEnabled = hermesEnabled && (hermesFileToolboxCfg.enable or false) && hermesFileToolboxMcpPackage != null;
  hermesNextDevtoolsPackage = hermesMcpPackageFromHermes "next-devtools-mcp";
  hermesNextDevtoolsCfg = hermesMcpCfg.next-devtools or { };
  hermesNextDevtoolsEnabled = hermesEnabled && (hermesNextDevtoolsCfg.enable or false) && hermesNextDevtoolsPackage != null;
  # Awwwards design-inspiration MCP (search / design DNA / motion
  # evidence / rebuild verification). Package ships in the curated
  # hermes-package (pkgs/awwwards-mcp.nix); profile trims the tool
  # surface (full 42 | core 14 | v2 15).
  hermesAwwwardsCfg = hermesMcpCfg.awwwards or { };
  hermesAwwwardsPackage = hermesMcpPackageFromHermes "awwwards-mcp";
  hermesAwwwardsEnabled = hermesEnabled && (hermesAwwwardsCfg.enable or false) && hermesAwwwardsPackage != null;
  # CodeGraph — local code-intelligence graph (one MCP tool: codegraph_explore).
  # Package ships in the hermes package (pkgs/codegraph.nix).
  hermesCodegraphPackage = hermesMcpPackageFromHermes "codegraph";
  hermesCodegraphCfg = hermesMcpCfg.codegraph or { };
  hermesCodegraphEnabled = hermesEnabled && (hermesCodegraphCfg.enable or false) && hermesCodegraphPackage != null;
  # Plannotator Inbox — MCP client for the local Inbox (stdio, reads the
  # 0600 registry under $HOME/.plannotator). Package ships in the hermes
  # package (pkgs/plannotator.nix, same pin as the server Inbox stack).
  hermesPlannotatorPackage = hermesMcpPackageFromHermes "plannotator";
  hermesPlannotatorCfg = hermesMcpCfg.plannotator-inbox or { };
  hermesPlannotatorEnabled = hermesEnabled && (hermesPlannotatorCfg.enable or false) && hermesPlannotatorPackage != null;
  # Hindsight memory MCP — url-only plugin (no package needed): the
  # j0lab tailnet Hindsight API (document/interaction recall, second
  # memory bank next to mem0).
  hermesHindsightCfg = hermesMcpCfg.hindsight or { };
  hermesHindsightEnabled = hermesEnabled && (hermesHindsightCfg.enable or false);
  hermesOpnsensePackageFromHermes = hermesMcpPackageFromHermes "opnsense-mcp";
  hermesGiteaPackageFromHermes = hermesMcpPackageFromHermes "gitea-mcp";
  # AiDex — persistent code index MCP (33 tools, tree-sitter, 14
  # languages). Shipped in the curated hermes-package since PR #196
  # (pkgs/aidex-mcp.nix); opt-in per consumer, NOT bundled in the
  # default hermes closure.
  hermesAidexCfg = hermesMcpCfg.aidex or { };
  hermesAidexEnabled = hermesEnabled && (hermesAidexCfg.enable or false);
  hermesAidexPackageFromHermes = hermesMcpPackageFromHermes "aidex-mcp";
  hermesAidexPackageAvailable = hermesAidexPackageFromHermes != null;
  hermesAidexStateDir = hermesAidexCfg.stateDir or "/var/lib/aidex";
  hermesOpnsensePackageAvailable = hermesOpnsensePackageFromHermes != null;
  # Plugin-module eval runs whenever the private hermes input exists
  # (its nixos/module.nix + nixos/modules/mcp are imported from there).
  hermesMcpPluginsAvailable = (inputs ? hermes) && (inputs.hermes ? outPath);
  # gitea-mcp: prefer the curated hermes-package build (1.7.0, matches the
  # plugin module's contract); fall back to the local overlay build so the
  # public mirror keeps a working gitea MCP.
  hermesGiteaMcpPackage =
    if hermesGiteaPackageFromHermes != null then hermesGiteaPackageFromHermes else hermesGiteaPackage;
  # ComfyUI MCP — consumed from the curated hermes-package
  # (inputs.hermes, pkgs.comfy-mcp): the package bundles both the MCP
  # server and its comfy-cli engine binary, so the local uvx wrapper
  # (which pulled unpinned PyPI packages at runtime) is gone. The
  # public j0nix-os mirror keeps working: this falls back to the uvx
  # path when the private hermes input is absent.
  comfyMcpPackage =
    if (pkgs ? comfy-mcp) && pkgs.comfy-mcp != null then
      pkgs.comfy-mcp
    else
      pkgs.writeShellApplication {
        name = "comfy-mcp";
        runtimeInputs = [ pkgs.uv ];
        text = ''
          exec ${pkgs.uv}/bin/uvx \\
            --from comfy-mcp \\
            --from 'comfy-cli>=1.14.0' \\
            comfy-mcp "$@"
        '';
      };
  ncpPackage = pkgs.writeShellApplication {
    name = "ncp";
    runtimeInputs = [ pkgs.nodejs ];
    text = ''
      exec ${pkgs.nodejs}/bin/npx --yes @portel/ncp "$@"
    '';
  };
  kiloCodePackage = pkgs.writeShellApplication {
    name = "kilocode";
    runtimeInputs = [ pkgs.nodejs ];
    text = ''
      exec ${pkgs.nodejs}/bin/npx --yes @kilocode/cli@alpha "$@"
    '';
  };
  opencodePackage = if builtins.hasAttr "opencode" pkgs then pkgs.opencode else null;
  claudeCodePackage = if builtins.hasAttr "claude-code" pkgs then pkgs."claude-code" else null;
  antigravityInstaller = pkgs.writeShellApplication {
    name = "antigravity-install";
    runtimeInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.curl
    ];
    text = ''
      target_dir="''${ANTIGRAVITY_INSTALL_DIR:-''${XDG_BIN_HOME:-$HOME/.local/bin}}"
      tmp_dir="$(mktemp -d)"
      trap 'rm -rf "$tmp_dir"' EXIT

      install_script="$tmp_dir/install.sh"
      curl -fsSL -o "$install_script" https://antigravity.google/cli/install.sh

      if [ "$#" -eq 0 ]; then
        set -- --dir "$target_dir"
      fi

      exec bash "$install_script" "$@"
    '';
  };
  antigravityLauncher = pkgs.writeShellApplication {
    name = "antigravity-launcher";
    runtimeInputs = [ antigravityInstaller ];
    text = ''
      target_dir="''${ANTIGRAVITY_INSTALL_DIR:-''${XDG_BIN_HOME:-$HOME/.local/bin}}"
      binary_path="$target_dir/agy"

      if ! command -v agy >/dev/null 2>&1 && [ ! -x "$binary_path" ]; then
        antigravity-install
      fi

      if command -v agy >/dev/null 2>&1; then
        exec agy "$@"
      elif [ -x "$binary_path" ]; then
        exec "$binary_path" "$@"
      else
        echo "Antigravity CLI not found after installation"
        exit 1
      fi
    '';
  };


  hermesPluginEval =
    let
      lib' = pkgs.lib;
      hermesModule = import (inputs.hermes + "/nixos/module.nix");
      evalModulesArgs = {
        specialArgs = { pkgs = pkgs; };
        modules = [
          hermesModule
          { config._module.check = false; }
          {
            j0lab.hermes.mcpPlugins =
              (lib'.optionalAttrs hermesGiteaEnabled {
                gitea = {
                  enable = true;
                  package = hermesGiteaMcpPackage;
                  host = hermesGiteaHost;
                  tokenFile = hermesGiteaTokenPath;
                };
              })
              // (lib'.optionalAttrs (hermesOpnsenseEnabled && hermesOpnsensePackageAvailable) {
                opnsense = {
                  enable = true;
                  package = hermesOpnsensePackageFromHermes;
                  url = hermesOpnsenseCfg.url or "https://opnsense.example.invalid";
                  apiKeyFile = hermesOpnsenseApiKeySecretPath;
                  apiSecretFile = hermesOpnsenseApiSecretSecretPath;
                  verifySsl = hermesOpnsenseCfg.verifySsl or true;
                  # private-address HTTP bypass: the plugin module's
                  # own assertion requires insecureAck when verifySsl
                  # is false — acknowledge explicitly (RFC1918 targets
                  # only, guarded by this file's URL assertion).
                  insecureAck = if (hermesOpnsenseCfg.verifySsl or true) then null else "private-lan";
                };
              })
              // (lib'.optionalAttrs (hermesDroneEnabled && hermesDronePackage != null) {
                drone-ci = {
                  enable = true;
                  package = hermesDronePackage;
                  serverUrl = hermesDroneServerUrl;
                  tokenFile = hermesDroneTokenPath;
                  enableWrites = hermesDroneEnableWrites;
                };
              })
              // (lib'.optionalAttrs (hermesAidexEnabled && hermesAidexPackageAvailable) {
                aidex = {
                  enable = true;
                  package = hermesAidexPackageFromHermes;
                  stateDir = hermesAidexStateDir;
                };
              })
              // (lib'.optionalAttrs hermesNilEnabled {
                nil = {
                  enable = true;
                  package = hermesNilMcpPackage;
                  workspaceUri = hermesNilCfg.workspaceUri or "file:///home/jonas";
                };
              })
              // (lib'.optionalAttrs hermesRustAnalyzerEnabled {
                rust-analyzer = {
                  enable = true;
                  package = hermesRustAnalyzerMcpPackage;
                  workspaceUri = hermesRustAnalyzerCfg.workspaceUri or "file:///home/jonas";
                };
              })
              // (lib'.optionalAttrs hermesFileToolboxEnabled {
                file-toolbox = {
                  enable = true;
                  package = hermesFileToolboxMcpPackage;
                  root = hermesFileToolboxCfg.root or "/home/jonas/projects";
                };
              })
              // (lib'.optionalAttrs hermesNextDevtoolsEnabled {
                next-devtools = {
                  enable = true;
                  package = hermesNextDevtoolsPackage;
                };
              })
              // (lib'.optionalAttrs hermesAwwwardsEnabled {
                awwwards = {
                  enable = true;
                  package = hermesAwwwardsPackage;
                  profile = hermesAwwwardsCfg.profile or "full";
                  atlas = hermesAwwwardsCfg.atlas or false;
                };
              })
              // (lib'.optionalAttrs hermesCodegraphEnabled {
                codegraph = {
                  enable = true;
                  package = hermesCodegraphPackage;
                  projectPath = hermesCodegraphCfg.projectPath or null;
                  watch = hermesCodegraphCfg.watch or true;
                  telemetry = hermesCodegraphCfg.telemetry or false;
                };
              })
              // (lib'.optionalAttrs hermesPlannotatorEnabled {
                plannotator-inbox = {
                  enable = true;
                  package = hermesPlannotatorPackage;
                  dataDir = hermesPlannotatorCfg.dataDir or null;
                };
              })
              // (lib'.optionalAttrs hermesHindsightEnabled {
                hindsight = {
                  enable = true;
                  url = hermesHindsightCfg.url or "https://hindsight-api.tn.j0lab.xyz/mcp/";
                };
              })
              // (lib'.optionalAttrs hermesImageEnabled {
                comfy = {
                  enable = true;
                  package = comfyMcpPackage;
                  host = imageHost;
                  port = imageComfyPort;
                  remoteSharedModels = true;
                };
              });
          }
        ];
      };
    in
    if hermesMcpPluginsAvailable then
      lib'.evalModules evalModulesArgs
    else
      null;

  # Rendered { command, args, env } entries from the plugin modules —
  # replaces the hand-written hermesGiteaServer/hermesOpnsenseServer/
  # hermesDroneServer/hermesComfyServer attrsets.
  hermesRenderedServers =
    if hermesPluginEval != null then
      hermesPluginEval.config.j0lab.hermes.renderedMcpServers or { }
    else
      { };
  # Fail loudly when a server is enabled here but the hermes package does not
  # know its mcpPlugins option. The eval runs with `_module.check = false`, so
  # an unknown plugin name is silently ignored, the server is missing from
  # renderedMcpServers and the config sync then *removes* it from config.yaml —
  # exactly how file-toolbox and rust-analyzer vanished without a trace.
  hermesRenderedGuardAssertions =
    let
      expected = lib.filter (name: name != null) [
        (if hermesNilEnabled then "nil" else null)
        (if hermesRustAnalyzerEnabled then "rust-analyzer" else null)
        (if hermesFileToolboxEnabled then "file-toolbox" else null)
        (if hermesNextDevtoolsEnabled then "next-devtools" else null)
        (if hermesAwwwardsEnabled then "awwwards" else null)
        (if hermesCodegraphEnabled then "codegraph" else null)
        (if hermesPlannotatorEnabled then "plannotator-inbox" else null)
        (if hermesHindsightEnabled then "hindsight" else null)
      ];
      missing = lib.filter (name: !(builtins.hasAttr name hermesRenderedServers)) expected;
    in
    map (name: {
      assertion = false;
      message = "hermes: MCP server '${name}' is enabled in j0nix-os but the hermes package rendered no entry for it — its mcpPlugins.${name} option is missing (the config sync would drop the server from config.yaml)";
    }) missing;
  # Plugin-module assertions (drone-ci privacy/writes combo, opnsense
  # verifySsl+insecureAck pair) — lib.evalModules does not evaluate
  # config.assertions on its own, so surface them here and let the
  # host's assertions list fire them.
  hermesPluginAssertions =
    (if hermesPluginEval != null then hermesPluginEval.config.assertions or [ ] else [ ])
    ++ hermesRenderedGuardAssertions;

  mcpRemotes = ai.mcpRemotes or { };
  hermesPackage = pkgs.hermes-agent-ext or null;
  hermesGiteaPackage = pkgs.gitea-mcp or null;
  # resolved before the plugin eval: hermesGiteaMcpPackage above.
  hermesImagePrompt = ''
    Local image-generation stack:
    - ComfyUI API/UI: http://${imageHost}:${toString imageComfyPort}
    - InvokeAI UI: http://${imageHost}:${toString imageInvokePort}
    - Read the current paths and service state with `ai-image-info`.
    - Shared model root: ${imageModelsDir}
    - Stage downloaded files in: ${imageDownloadsDir}
    - Put active model files into their category directory:
      ${lib.concatStringsSep "\n" (map (name: "  ${name}: ${imageModelDirs.${name}}") imageModelSubdirs)}
    - Prefer ComfyUI's HTTP API for workflow execution and use the shared
      workflow directory. Do not download duplicate copies into UI state dirs.
    - Ask before downloading or deleting large model files.
  '';
  hermesMcpSyncPython = pkgs.python3.withPackages (pythonPackages: [ pythonPackages.pyyaml ]);
  hermesMcpSync = pkgs.writeShellApplication {
    name = "hermes-mcp-sync";
    runtimeInputs = [ hermesMcpSyncPython ];
    text = ''
      config_file="$HOME/.hermes/config.yaml"
      mkdir -p "$(dirname "$config_file")"

      HERMES_CONFIG_FILE="$config_file" \
        HERMES_MANAGED_SERVERS=${lib.escapeShellArg (builtins.toJSON hermesRenderedServers)} \
        HERMES_RETIRED_PLUGINS=${lib.escapeShellArg (builtins.toJSON hermesRetiredPlugins)} \
        ${hermesMcpSyncPython}/bin/python <<'PY'
      import json
      import os
      from pathlib import Path
      import tempfile
      import yaml

      path = Path(os.environ["HERMES_CONFIG_FILE"])
      if path.exists():
          config = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
          mode = path.stat().st_mode & 0o777
      else:
          config = {}
          mode = 0o600

      servers = config.setdefault("mcp_servers", {})
      desired_servers = json.loads(os.environ["HERMES_MANAGED_SERVERS"])
      changed = False
      for name, desired in desired_servers.items():
          if servers.get(name) != desired:
              servers[name] = desired
              changed = True

      # Remove managed servers that are no longer desired so disabling a
      # hermesMcp block in settings actually removes the config entry.
      for name in list(servers.keys()):
          if name in ("gitea", "donsetch", "opnsense", "comfy", "drone-ci", "aidex", "nil", "rust-analyzer", "file-toolbox", "next-devtools", "awwwards", "hindsight", "codegraph", "plannotator-inbox") and name not in desired_servers:
              del servers[name]
              changed = True

      # Retire the j0nix-donsetch standalone plugin: web research routing
      # now lives in the web-donsetch backend plugin from hermes-package.
      # Only the retirement lives here — enabling is the package's
      # config-sync union (settings.dev.ai.hermesConfig.plugins.enable),
      # so there is exactly one writer for that list.
      plugins = config.get("plugins") or {}
      enabled_plugins = plugins.get("enabled") or []
      for name in json.loads(os.environ.get("HERMES_RETIRED_PLUGINS") or "[]"):
          if name in enabled_plugins:
              enabled_plugins.remove(name)
              changed = True

      if enabled_plugins:
          if plugins.get("enabled") != enabled_plugins:
              plugins["enabled"] = enabled_plugins
              changed = True
          config["plugins"] = plugins
      else:
          plugins.pop("enabled", None)
          if plugins:
              config["plugins"] = plugins
          else:
              config.pop("plugins", None)

      if changed:
          path.parent.mkdir(parents=True, exist_ok=True)
          with tempfile.NamedTemporaryFile(
              mode="w", encoding="utf-8", dir=path.parent, delete=False
          ) as handle:
              yaml.safe_dump(config, handle, sort_keys=False, allow_unicode=True)
              temporary_path = Path(handle.name)
          temporary_path.chmod(mode)
          temporary_path.replace(path)
      PY
    '';
  };
  # Behavioural guard for what is left of the plugins.enabled handling:
  # the retired j0nix-donsetch name (renamed to web-donsetch in the
  # package) is pruned here, and nothing else touches the list — the
  # package's config-sync owns the entries as a union leaf. The check runs
  # in the activation so a regression cannot reach a switched system.
  # (The "backend without its plugin" failure class is covered by the
  # package's own checks: flake/checks.nix hermes-config-sync-verify.)
  hermesMcpSyncSelftest = pkgs.writeShellApplication {
    name = "hermes-mcp-sync-selftest";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gawk
    ];
    text = ''
      sync=${lib.getExe hermesMcpSync}
      root="$(mktemp -d)"
      trap 'rm -rf "$root"' EXIT

      fail() {
        echo "hermes-mcp-sync-selftest: $*" >&2
        exit 1
      }
      plugins_of() {
        awk '/^plugins:/{p=1;next} p&&/^[^ ]/{p=0} p&&/^[[:space:]]+- /{gsub(/^[[:space:]]+- /,"");printf "%s,",$0}' "$1" | sed 's/,$//'
      }

      # 1: the retired plugin name is pruned, foreign entries are kept
      mkdir -p "$root/a/.hermes"
      printf 'plugins:\n  enabled:\n    - j0nix-donsetch\n    - gitea\n' > "$root/a/.hermes/config.yaml"
      HOME="$root/a" "$sync"
      got="$(plugins_of "$root/a/.hermes/config.yaml")"
      [ "$got" = "gitea" ] || fail "case 1: plugins.enabled = '$got', want 'gitea'"

      # 2: idempotent — a second run must not rewrite the file
      before="$(sha256sum "$root/a/.hermes/config.yaml" | cut -d' ' -f1)"
      HOME="$root/a" "$sync"
      after="$(sha256sum "$root/a/.hermes/config.yaml" | cut -d' ' -f1)"
      [ "$after" = "$before" ] || fail "case 2: second run rewrote config.yaml"

      # 3: no plugins block -> no plugins block (the sync must not invent
      #    one; the package's union is the only writer for that leaf)
      mkdir -p "$root/b/.hermes"
      printf 'model:\n  default: x\n' > "$root/b/.hermes/config.yaml"
      HOME="$root/b" "$sync"
      grep -q '^plugins:' "$root/b/.hermes/config.yaml" && fail "case 3: sync invented a plugins block"
      grep -q 'default: x' "$root/b/.hermes/config.yaml" || fail "case 3: foreign config keys were dropped"

      # 4: retired managed mcp_servers entry is still pruned
      mkdir -p "$root/c/.hermes"
      printf 'mcp_servers:\n  donsetch:\n    command: /bin/false\n' > "$root/c/.hermes/config.yaml"
      HOME="$root/c" "$sync"
      if grep -qE '^  donsetch:' "$root/c/.hermes/config.yaml"; then
        fail "case 4: managed mcp_servers entry 'donsetch' survived"
      fi

      echo "hermes-mcp-sync-selftest: 4/4 ok (retired plugin pruned, idempotent, no invented plugins block, mcp prune)"
    '';
  };
  codexMcpSync = pkgs.writeShellApplication {
    name = "codex-mcp-sync";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
            if [ "''${1:-}" = "--remove-all" ]; then
              mode="remove-all"
            elif [ -z "''${1:-}" ] || [ "''${1:-}" = "sync" ]; then
              mode="sync"
            else
              echo "Usage: codex-mcp-sync [sync|--remove-all]" >&2
              exit 2
            fi

            config_file="$HOME/.codex/config.toml"
            mkdir -p "$(dirname "$config_file")"

            MCP_MODE="$mode" MCP_CONFIG_FILE="$config_file" MCP_SERVERS_JSON='${builtins.toJSON codex.mcpServers}' MCP_MANAGED_NAMES_JSON='${
              builtins.toJSON (codex.mcpManagedServerNames ++ builtins.attrNames mcpRemotes)
            }' MCP_REMOTES_JSON='${builtins.toJSON mcpRemotes}' ${pkgs.python3}/bin/python <<'PY'
      from pathlib import Path
      import os
      import re
      import json

      path = Path(os.environ["MCP_CONFIG_FILE"])
      mode = os.environ["MCP_MODE"]
      servers = json.loads(os.environ["MCP_SERVERS_JSON"])
      managed_names = json.loads(os.environ["MCP_MANAGED_NAMES_JSON"])

      text = path.read_text(encoding="utf-8") if path.exists() else ""

      def render_block(name, server):
          lines = [f"[mcp_servers.{name}]", f'command = "{server["command"]}"']
          return "\n".join(lines) + "\n"

      def render_remote_block(name, url):
          lines = [f"[mcp_servers.{name}]", f'url = "{url}"']
          return "\n".join(lines) + "\n"

      updated = text
      for name in managed_names:
          pattern = re.compile(rf'(?ms)^\[mcp_servers\.{re.escape(name)}\]\n.*?(?=^\[|\Z)')
          updated = pattern.sub("", updated, count=1)

      if mode != "remove-all":
          for name, server in servers.items():
              block = render_block(name, server)
              suffix = ""
              if updated and not updated.endswith("\n"):
                  suffix += "\n"
              if updated and not updated.endswith("\n\n"):
                  suffix += "\n"
              updated = f"{updated}{suffix}{block}"

          if "MCP_REMOTES_JSON" in os.environ:
              remotes = json.loads(os.environ["MCP_REMOTES_JSON"])
              for name, url in remotes.items():
                  block = render_remote_block(name, url)
                  suffix = ""
                  if updated and not updated.endswith("\n"):
                      suffix += "\n"
                  if updated and not updated.endswith("\n\n"):
                      suffix += "\n"
                  updated = f"{updated}{suffix}{block}"

      updated = re.sub(r"\n{3,}", "\n\n", updated).lstrip("\n")

      if updated != text:
          path.write_text(updated, encoding="utf-8")
      PY
    '';
  };
in
lib.mkIf enabled {
  j0nix.user.software.packages =
    lib.optionals (installScope == "user" && codexEnabled && codex.cliPackage != null) [
      codex.cliPackage
    ]
    ++ lib.optionals (installScope == "user" && codexEnabled) (
      map (server: server.package) (builtins.attrValues codex.mcpServers)
    )
    ++ lib.optionals (
      installScope == "user" && codexEnabled && codex.mcpLspEnable
    ) codex.mcpLspRuntimePackages
    ++ lib.optionals (installScope == "user" && ncpEnabled) [ ncpPackage ]
    ++ lib.optionals (installScope == "user" && kiloCodeEnabled) [ kiloCodePackage ]
    ++ lib.optionals (installScope == "user" && opencodeEnabled && opencodePackage != null) [
      opencodePackage
    ]
    ++ lib.optionals (installScope == "user" && claudeCodeEnabled && claudeCodePackage != null) [
      claudeCodePackage
    ]
    ++ lib.optionals (installScope == "user" && antigravityEnabled) [
      antigravityInstaller
      antigravityLauncher
    ]
    ++ lib.optionals (installScope == "user" && hermesEnabled && hermesPackage != null) [
      hermesPackage
    ]
    ++ lib.optionals hermesGiteaEnabled [ hermesGiteaPackage ]
    ++ lib.optionals (hermesOpnsenseEnabled && hermesOpnsensePackageAvailable) [ hermesOpnsensePackageFromHermes ]
    ++ lib.optionals hermesImageEnabled [ comfyMcpPackage ]
    ++ lib.optionals (installScope == "user") [ pkgs.bubblewrap ];

  home.activation.codexMcpSync = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${codexMcpSync}/bin/codex-mcp-sync
  '';

  home.activation.hermesMcpSync = lib.mkIf (
    hermesRetiredPlugins != [ ]
    || hermesGiteaEnabled
    || hermesDroneEnabled
    || hermesOpnsenseEnabled
    || hermesImageEnabled
    || hermesAidexEnabled
    || hermesAwwwardsEnabled
  ) (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD ${hermesMcpSyncSelftest}/bin/hermes-mcp-sync-selftest
      $DRY_RUN_CMD ${hermesMcpSync}/bin/hermes-mcp-sync
    ''
  );

  home.file.".hermes/plugins/j0nix-ai-image/plugin.yaml" = lib.mkIf hermesImageEnabled {
    text = ''
      name: j0nix-ai-image
      kind: standalone
      version: 1.0.0
      description: Shared ComfyUI and InvokeAI workspace guidance
      author: j0nix-os
    '';
  };

  home.file.".hermes/plugins/j0nix-ai-image/__init__.py" = lib.mkIf hermesImageEnabled {
    text = ''
      PROMPT = ${builtins.toJSON hermesImagePrompt}

      def register(ctx):
          ctx.register_system_prompt_section(
              "j0nix.ai-image.shared-workspace",
              PROMPT,
              position="after_memory",
              max_chars=2500,
          )
    '';
  };

  xdg.configFile."codex/mcp-remotes.json" = lib.mkIf (mcpRemotes != { }) {
    text = builtins.toJSON {
      inherit mcpRemotes;
    };
  };

  systemd.user.services.ai-comfyui = lib.mkIf rootlessComfyEnabled {
    Unit = {
      Description = "Rootless ComfyUI container";
      After = [ "docker.service" ];
      Wants = [ "docker.service" ];
    };
    Service = {
      Type = "simple";
      ExecStart = lib.getExe rootlessComfyStart;
      ExecStop = lib.getExe rootlessComfyStop;
      Restart = "on-failure";
      RestartSec = 10;
      TimeoutStartSec = "30min";
    };
  };

  systemd.user.services.ai-comfyui-model-watcher = lib.mkIf (rootlessComfyEnabled && imageReloadOnModelChanges) {
    Unit = {
      Description = "Reload ComfyUI when managed models change";
      After = [ "ai-comfyui.service" ];
    };
    Service = {
      Type = "simple";
      ExecStart = lib.getExe rootlessComfyModelWatcher;
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };

  xdg.desktopEntries.antigravity-cli = lib.mkIf (antigravityEnabled && antigravityDesktopEntry) {
    name = "Antigravity CLI";
    genericName = "AI Assistant Terminal";
    comment = "Launch Antigravity CLI in terminal";
    exec = "${preferredTerminal} -e antigravity-launcher";
    icon = "utilities-terminal";
    terminal = false;
    type = "Application";
    categories = [
      "Development"
      "Utility"
    ];
  };

  xdg.desktopEntries.comfyui = lib.mkIf (imageEnabled && imageComfyEnabled) {
    name = "ComfyUI";
    genericName = "AI Image Generation";
    comment = "Open the local ComfyUI image-generation workspace";
    exec = "ai-comfyui open";
    icon = "applications-graphics";
    terminal = false;
    type = "Application";
    categories = [
      "Graphics"
      "Photography"
    ];
  };

  assertions = [
    {
      assertion = codex.validProvider;
      message = codex.providerMessage;
    }
    {
      assertion = (!codexEnabled) || codex.provider != "compat" || codex.compatAvailable;
      message = codex.compatMessage;
    }
    {
      assertion = (!codex.mcpNixosEnable) || codex.mcpNixosPackage != null;
      message = "settings.dev.ai.codex.mcp.nixos=true but pkgs.mcp-nixos is unavailable";
    }
    {
      assertion = (!codex.mcpGithubEnable) || codex.mcpGithubPackage != null;
      message = "settings.dev.ai.codex.mcp.github=true but pkgs.github-mcp-server is unavailable";
    }
    {
      assertion = (!codex.mcpHyprlandEnable) || codex.mcpHyprlandPackage != null;
      message = "settings.dev.ai.codex.mcp.hyprland=true but the hyprmcp wrapper package is unavailable";
    }
    {
      assertion = (!codex.mcpLspEnable) || codex.mcpLspPackage != null;
      message = "settings.dev.ai.codex.mcp.lsp.enable=true but pkgs.mcp-language-server-j0nix is unavailable";
    }
    {
      assertion = codex.validMcpLspLanguages;
      message = "settings.dev.ai.codex.mcp.lsp.languages contains unsupported values. Supported languages: ${lib.concatStringsSep ", " codex.supportedMcpLspLanguages}";
    }
    {
      assertion = (!opencodeEnabled) || opencodePackage != null;
      message = "settings.dev.ai.opencode=true but pkgs.opencode is unavailable";
    }
    {
      assertion = (!claudeCodeEnabled) || claudeCodePackage != null;
      message = "settings.dev.ai.claudeCode=true but pkgs.\"claude-code\" is unavailable";
    }
    {
      assertion = (!hermesEnabled) || hermesPackage != null;
      message = "settings.dev.ai.hermes=true but inputs.hermes-agent package is unavailable for this system";
    }
    {
      assertion = (!hermesGiteaEnabled) || hermesGiteaPackage != null;
      message = "Hermes Gitea MCP is enabled but pkgs.gitea-mcp is unavailable";
    }
    {
      assertion = (!hermesDroneEnabled) || hermesDronePackage != null;
      message = "Hermes Drone CI MCP is enabled but pkgs.drone-ci-mcp is unavailable";
    }
    {
      assertion = (!hermesDroneEnabled) || hermesDroneTokenAvailable;
      message = "Hermes Drone CI MCP requires the configured user SOPS secret: ${hermesDroneTokenSecretName}";
    }
    {
      assertion = (!hermesOpnsenseEnabled) || ((hermesOpnsenseCfg.url or null) != null);
      message = "Hermes OPNsense MCP requires settings.userSettings.<name>.dev.ai.hermesMcp.opnsense.url";
    }
    {
      assertion = (!hermesOpnsenseEnabled) || hermesOpnsenseApiKeySecretAvailable;
      message = "Hermes OPNsense MCP requires the configured API key SOPS secret";
    }
    {
      assertion = (!hermesOpnsenseEnabled) || hermesOpnsenseApiSecretSecretAvailable;
      message = "Hermes OPNsense MCP requires the configured API secret SOPS secret";
    }
    {
      assertion = (!hermesOpnsenseEnabled) || lib.hasPrefix "http://" hermesOpnsenseUrl || lib.hasPrefix "https://" hermesOpnsenseUrl;
      message = "settings.userSettings.<name>.dev.ai.hermesMcp.opnsense.url must start with http:// or https://";
    }
    {
      # OPNsense 26.7+ serves the REST API only under /api/*; requests to the
      # bare path 302-redirect to the web UI and the MCP server then fails with
      # "Failed to parse OPNsense version from firmware status". Keep the
      # prefix in the base URL so httpx builds /api/core/... correctly.
      assertion =
        (!hermesOpnsenseEnabled)
        || lib.hasSuffix "/api" hermesOpnsenseUrl
        || lib.hasSuffix "/api/" hermesOpnsenseUrl;
      message = "settings.userSettings.<name>.dev.ai.hermesMcp.opnsense.url must end with /api (OPNsense 26.7+ requires the API prefix)";
    }
    {
      assertion =
        (!hermesOpnsenseEnabled)
        || lib.hasPrefix "https://" hermesOpnsenseUrl
        || hermesOpnsenseUrlPrivate;
      message = "settings.userSettings.<name>.dev.ai.hermesMcp.opnsense.url must use HTTPS unless it points to a private network address (RFC 1918, loopback, link-local, ULA)";
    }
    {
      assertion = (!hermesGiteaEnabled) || hermesGiteaTokenAvailable;
      message = "Hermes Gitea MCP requires the configured user SOPS secret: ${hermesGiteaTokenSecretName}";
    }
    {
      assertion = (!hermesGiteaEnabled) || lib.hasPrefix "https://" hermesGiteaHost;
      message = "settings.userSettings.<name>.dev.ai.hermesMcp.gitea.host must use HTTPS";
    }
    {
      assertion = builtins.elem installScope [
        "system"
        "user"
      ];
      message = "settings.dev.ai.installScope must be one of: system, user";
    }
  ] ++ hermesPluginAssertions;
}
