# herdr.nix — Herdr, the terminal workspace manager for coding agents.
#
# herdr lives in your terminal: workspaces, tabs and real panes, every pane
# marked working / blocked / idle, detach without killing the agents
# (a background server keeps the PTYs), plus plugins. hermes, claude, codex
# and friends are detected from their terminals, nothing wraps them.
#
# Packaging: nixpkgs carries herdr (pkgs.herdr, 0.9.5). The binary stays in
# the store, so the background updater is off — move versions with the nix
# flake lock like every other tool.
#
# Herdr app (desktop GUI, herdrdev/herdr-app) is the second product: a
# separate window with spaces/tabs/panes that runs its own herdr-core
# (nixpkgs pkgs.herdr-core) instead of the TUI's server — sessions are not
# shared, both can run side by side. It is not packaged in nixpkgs and has
# no GitHub release assets: upstream serves the Linux tarball from
# releases.herdr.dev (manifest latest.json carries version + sha256), so we
# pin that tarball here. The wrapper sets HERDR_APP_NO_UPDATE=1 (nix owns
# the version; the in-app updater would replace the store binary) and
# HERDR_TELEMETRY=0 (usage telemetry is on by default upstream). Needs a
# desktop session with a working Vulkan driver; libvulkan/EGL/wayland are
# dlopen()ed, so they go into LD_LIBRARY_PATH via the wrapper.
#
# Workstation integration:
#   * Hermes reports its resumable session id to its herdr pane through a
#     tiny plugin (`herdr integration install hermes` →
#     ~/.hermes/plugins/herdr-agent-state). It only acts inside a herdr
#     pane (HERDR_ENV=1), so it is inert in plain terminals and gateways.
#     Seeded on activation when missing; herdr owns the file content so it
#     tracks the herdr version. The hermes package's own user-plugin sync
#     only adds/updates its own files and never prunes this one.
#   * config.toml is managed here. Herdr's in-app settings editor writes
#     into config.toml — with a store symlink it cannot persist; put
#     changes into this module and run `herdr server reload-config`.
#   * Plugins are built here in the store and registered with
#     `herdr plugin link` on activation (the registry is
#     ~/.config/herdr/plugins.json; linking a store path is what `herdr
#     plugin install` would do after cloning, minus the build hook and
#     the network):
#       official.browser     — ogulcancelik/herdr-browser, Chrome views in
#                              a pane over CDP + Kitty graphics
#       official.plannotator — plannotator/herdr-plannotator, Plannotator
#                              reviews open in a official.browser pane
#                              (needs plannotator ≥ v0.29.28 for the
#                              external presenter; older builds fall back
#                              to the browser window)
#       annotate             — plannotator/herdr-annotate, terminal
#                              selection annotations + plannotator-tui
#                              document/reply/diff reviews (prebuilt
#                              release binaries, copied from the store)
#     The plugins' TypeScript runs on bun (profile); their own
#     dependencies are type-only. `plugins.enable = false` turns the
#     plugin set off (binary and config stay).
{
  config,
  lib,
  pkgs,
  settings,
  ...
}:
let
  ai = (settings.dev or { }).ai or { };
  cfg = ai.herdr or { };
  enabled = cfg.enable or false;
  pluginsEnabled = (cfg.plugins or { }).enable or true;
  # Same theme family as the desktop (settings.theme / stylix scheme).
  theme = settings.theme or "catppuccin";

  # ── herdr plugins (pinned upstream, built without network) ──────────────
  # herdr-browser is deprecated upstream (ab5c60b, 2026-08-22 dropped the
  # manifest in favour of terminal-browser), but Plannotator's
  # herdr-plannotator still drives the official.browser plugin and its
  # viewer.ts (the HERDR_BROWSER_INITIAL_URL check); pin the last commit
  # that ships the manifest.
  pluginBrowser = pkgs.stdenvNoCC.mkDerivation {
    pname = "herdr-plugin-browser";
    version = "0.1.0-be6888b";
    src = pkgs.fetchFromGitHub {
      owner = "ogulcancelik";
      repo = "herdr-browser";
      rev = "be6888b71cf4eb5939ee79a746bd1a1c22ade046";
      hash = "sha256-4Dlo4YQpLPJKEPuXSS4EO5LMCmUn/tezEiIqlFXhCxo=";
    };
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -a . $out/
      runHook postInstall
    '';
  };

  pluginPlannotator = pkgs.stdenvNoCC.mkDerivation {
    pname = "herdr-plugin-plannotator";
    version = "0.1.0-e10b969";
    src = pkgs.fetchFromGitHub {
      owner = "plannotator";
      repo = "herdr-plannotator";
      rev = "e10b969ea1655dbfce25d1464eef6f27c790bb79";
      hash = "sha256-npXxoQLzd4tg3KOBI6nWe394iJf+qUi2M+COHoOQF5Y=";
    };
    nativeBuildInputs = [ pkgs.bun ];
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -a . $out/
      # bin/herdr-plannotator-present is #!/usr/bin/env bun; point it at the
      # store bun so the presenter works without PATH assumptions.
      patchShebangs $out/bin
      runHook postInstall
    '';
  };

  # herdr-annotate's build hooks download prebuilt releases; fetch them in
  # the store instead (verified hashes) and feed them to the plugin's own
  # scripts. Both binaries want /lib64/ld-linux-x86-64.so.2 → programs.nix-ld
  # runs them unpatched, like the plannotator CLI itself.
  herdrAnnotateBin = pkgs.fetchurl {
    url = "https://github.com/plannotator/herdr-annotate/releases/download/rust-lite-v0.2.4/herdr-annotate-x86_64-unknown-linux-gnu";
    hash = "sha256-ggpribpM1MTXhu2HWdrSDA01tZT1PNJ4vnu/8lx7EGI=";
  };
  plannotatorTuiBin = pkgs.fetchurl {
    url = "https://github.com/plannotator/plannotator-tui/releases/download/v0.23.0/plannotator-tui-x86_64-unknown-linux-gnu";
    hash = "sha256-rx1bzl6HJkjnMLs3UVFpD7Aey6MZmkL40r/T9sUWdQY=";
  };
  pluginAnnotate = pkgs.stdenvNoCC.mkDerivation {
    pname = "herdr-plugin-annotate";
    version = "0.23.0";
    src = pkgs.fetchFromGitHub {
      owner = "plannotator";
      repo = "herdr-annotate";
      rev = "66d652ee6fb9dc030f10d102219dda8f9ee103ea";
      hash = "sha256-Mbnys/a8xkoiQ0gk72JugtY8wzpWWd4IHznzSqNkYbs=";
    };
    nativeBuildInputs = [ pkgs.bash ];
    dontConfigure = true;
    dontFixup = true;
    buildPhase = ''
      runHook preBuild
      # fetchurl outputs are read-only; the plugin scripts want an executable.
      cp ${herdrAnnotateBin} ./herdr-annotate-linux-bin
      cp ${plannotatorTuiBin} ./plannotator-tui-linux-bin
      chmod +x ./herdr-annotate-linux-bin ./plannotator-tui-linux-bin
      HERDR_ANNOTATE_BIN=./herdr-annotate-linux-bin bash scripts/fetch-herdr-annotate.sh
      PLANNOTATOR_TUI_BIN=./plannotator-tui-linux-bin bash scripts/fetch-plannotator-tui.sh
      rm -f ./herdr-annotate-linux-bin ./plannotator-tui-linux-bin
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -a . $out/
      runHook postInstall
    '';
  };

  # Registers the store plugins in ~/.config/herdr/plugins.json. `plugin
  # link` is idempotent and rewrites a link when the store path changes
  # (nix update); it does not need a running herdr server.
  pluginSync = pkgs.writeShellApplication {
    name = "herdr-plugin-sync";
    runtimeInputs = [
      pkgs.herdr
      pkgs.jq
    ];
    text = ''
      link() {
        id="$1"
        root="$2"
        current="$(herdr plugin list --json 2>/dev/null | jq -r --arg id "$id" '.result.plugins[]? | select(.plugin_id == $id) | .plugin_root' || true)"
        if [ "$current" != "$root" ]; then
          herdr plugin link "$root" >/dev/null
          echo "herdr: linked $id -> $root"
        fi
      }
      link official.browser ${pluginBrowser}
      link official.plannotator ${pluginPlannotator}
      link annotate ${pluginAnnotate}
    '';
  };

  # The plannotator plugin's own configure action writes the presenter
  # pointer into ~/.local/share/plannotator/config.json and the integration
  # record into its herdr plugin config dir. Run it with bun directly (it
  # finds herdr through HERDR_BIN_PATH) until the presenter is in place.
  plannotatorConfigure = pkgs.writeShellApplication {
    name = "herdr-plannotator-configure";
    runtimeInputs = [
      pkgs.bun
      pkgs.herdr
      pkgs.jq
    ];
    text = ''
      root=${pluginPlannotator}
      want="$root/bin/herdr-plannotator-present"
      cfg="''${XDG_DATA_HOME:-$HOME/.local/share}/plannotator/config.json"
      if [ -f "$cfg" ] && jq -e --arg want "$want" '.presenter.command == $want and .presenter.when == "herdr"' "$cfg" >/dev/null 2>&1; then
        exit 0
      fi
      export HERDR_BIN_PATH="${pkgs.herdr}/bin/herdr"
      cd "$root"
      bun run src/actions/configure.ts
    '';
  };
  # ── herdr app (desktop GUI, pinned release tarball) ────────────────────
  # releases.herdr.dev/app/latest.json → 0.1.21, linux-x86_64 tarball sha256
  # bcd5055b…; layout herdr-app/{herdr-app,herdr-app.svg,LICENSE,
  # THIRD-PARTY-NOTICES}. Upstream's installer unpacks it to
  # ~/.local/share/herdr-app and links ~/.local/bin/herdr-app; here the
  # tarball lives in the store and a wrapper covers the store-wise concerns.
  herdrApp = pkgs.stdenvNoCC.mkDerivation {
    pname = "herdr-app";
    version = "0.1.21";
    src = pkgs.fetchurl {
      url = "https://releases.herdr.dev/app/0.1.21/herdr-app-linux-x86_64.tar.gz";
      hash = "sha256-vNUFWyMJJozdnn+ktt36Pjq8XG/7Ez3L5hzqRKSlHTU=";
    };
    sourceRoot = "herdr-app";
    nativeBuildInputs = [
      pkgs.autoPatchelfHook
      pkgs.makeWrapper
    ];
    buildInputs = [
      pkgs.libxcb
      pkgs.libxkbcommon
      pkgs.libgcc.lib
    ];
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/herdr-app $out/bin
      cp -a . $out/lib/herdr-app/
      makeWrapper $out/lib/herdr-app/herdr-app $out/bin/herdr-app \
        --set HERDR_APP_NO_UPDATE 1 \
        --set HERDR_TELEMETRY 0 \
        --prefix LD_LIBRARY_PATH : "${
          lib.makeLibraryPath [
            pkgs.vulkan-loader
            pkgs.libglvnd
            pkgs.wayland
            pkgs.libxkbcommon
            pkgs.libxcb
          ]
        }"
      runHook postInstall
    '';
  };
in
lib.mkIf enabled {
  j0nix.user.software.packages =
    [
      pkgs.herdr
      # Desktop app's terminal backend (`herdr-core`, `hc`); the app finds a
      # core on PATH and does not install its own. 0.1.20 ≥ core_min 0.1.11.
      pkgs.herdr-core
      herdrApp
    ]
    ++ lib.optionals pluginsEnabled [ pkgs.bun ];

  # Desktop entry + icon, matching upstream's installer (Categories,
  # StartupWMClass and icon name).
  xdg.dataFile."applications/herdr-app.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=Herdr
    Comment=Terminals and coding agents that keep running
    Exec=${herdrApp}/bin/herdr-app
    Icon=herdr-app
    Terminal=false
    Categories=Development;
    StartupWMClass=herdr-app
  '';
  xdg.dataFile."icons/hicolor/scalable/apps/herdr-app.svg".source =
    "${herdrApp}/lib/herdr-app/herdr-app.svg";

  xdg.configFile."herdr/config.toml".text = ''
    # Managed by j0nix-os (nix/user/ai/herdr.nix). Only overrides live here;
    # `herdr --default-config` prints the full annotated reference and
    # `herdr config check` validates the merged file.
    onboarding = false

    [theme]
    name = "${theme}"

    [terminal]
    # Kitty graphics for images inside panes — herdr-plannotator opens
    # Plannotator reviews in a official.browser pane through it.
    kitty_graphics = true

    [update]
    # nix owns the binary; never check herdr.dev in the background.
    version_check = false
    manifest_check = false
  ''
  + lib.optionalString pluginsEnabled ''

    # annotate plugin (plannotator/herdr-annotate, full set): terminal
    # selection annotations, document/reply/diff review in plannotator-tui.
    [[keys.command]]
    key = "prefix+a"
    type = "plugin_action"
    command = "annotate.capture"
    description = "annotate text"

    [[keys.command]]
    key = "prefix+shift+a"
    type = "plugin_action"
    command = "annotate.copy-context"
    description = "copy annotations as context"

    [[keys.command]]
    key = "prefix+ctrl+a"
    type = "plugin_action"
    command = "annotate.copy-archive"
    description = "copy annotations as context and archive them"

    [[keys.command]]
    key = "prefix+ctrl+v"
    type = "plugin_action"
    command = "annotate.paste-archive"
    description = "paste annotations into the agent's prompt and archive them"

    [[keys.command]]
    key = "prefix+ctrl+s"
    type = "plugin_action"
    command = "annotate.send-archive"
    description = "send annotations to the agent and archive them"

    [[keys.command]]
    key = "prefix+m"
    type = "plugin_action"
    command = "annotate.manage"
    description = "manage annotations"

    [[keys.command]]
    key = "prefix+d"
    type = "plugin_action"
    command = "annotate.open"
    description = "review documents in this folder"

    [[keys.command]]
    key = "prefix+shift+o"
    type = "plugin_action"
    command = "annotate.last"
    description = "review the agent's last reply"

    [[keys.command]]
    key = "prefix+ctrl+o"
    type = "plugin_action"
    command = "annotate.last-newest"
    description = "review the agent's newest reply"
  '';

  home.activation.herdrHermesIntegration = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ ! -f "$HOME/.hermes/plugins/herdr-agent-state/__init__.py" ] && [ -x "${pkgs.herdr}/bin/herdr" ]; then
      $DRY_RUN_CMD ${pkgs.herdr}/bin/herdr integration install hermes >/dev/null 2>&1 || true
    fi
  '';

  home.activation.herdrPlugins =
    lib.mkIf pluginsEnabled (lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD ${lib.getExe pluginSync}
      $DRY_RUN_CMD ${lib.getExe plannotatorConfigure}
    '');
}
