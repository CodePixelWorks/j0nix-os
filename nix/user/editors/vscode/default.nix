{ config, inputs, pkgs, lib, settings, ... }:
let
  mkExt = set: path: lib.attrByPath path null set;
  pick = ext: lib.optional (ext != null) ext;

  marketplace = pkgs.nix-vscode-extensions.vscode-marketplace or {};

  vscodeCfg = settings.vscode or { };
  themeCfg = vscodeCfg.theme or { };
  extensionCfg = vscodeCfg.extensions or { };
  aiCfg = ((settings.dev or { }).ai or { });
  codex = import ../../../system/dev/codex.nix { inherit inputs lib pkgs settings; };
  kiloCodeEnabled = aiCfg.kiloCode or true;
  kiloCodeExtension = mkExtFromId marketplace "kilocode.kilo-code";
  openVSXIds = extensionCfg.openVSX or [ ];
  marketplaceIds = extensionCfg.marketplace or [ ];
  colorTheme = themeCfg.colorTheme or null;
  hasValue = value: value != null && value != "";
  seededUserSettings = {
    "editor.fontLigatures" = true;
    "editor.formatOnSave" = true;
    "files.autoSave" = "onFocusChange";
    "editor.codeActionsOnSave" = {
      "source.fixAll" = "explicit";
      "source.organizeImports" = "explicit";
    };
    "terminal.integrated.defaultProfile.linux" = "zsh";
    "docker.languageserver.formatter.ignoreMultilineInstructions" = true;
    "nix.enableLanguageServer" = true;
    "nix.serverPath" = "nixd";
    "rust-analyzer.check.command" = "clippy";
    "python.analysis.typeCheckingMode" = "basic";
    "yaml.format.enable" = true;
  } // lib.optionalAttrs (hasValue colorTheme) {
    "workbench.colorTheme" = colorTheme;
  };
  seededUserSettingsFile = pkgs.writeText "vscode-seeded-settings.json" (builtins.toJSON seededUserSettings);
  vscodeWaylandWrapper = pkgs.vscode.overrideAttrs (old: {
    postFixup = (old.postFixup or "") + ''
      wrapProgram "$out/bin/code" \
        --set ELECTRON_OZONE_PLATFORM_HINT wayland \
        --add-flags "--ozone-platform=wayland" \
        --add-flags "--enable-features=UseOzonePlatform" \
        --add-flags "--use-wayland-ime"
    '';
  });

  mkExtFromId = set: extId:
    let
      parts = lib.splitString "." extId;
    in
      if builtins.length parts < 2 then
        null
      else
        mkExt set [
          (builtins.elemAt parts 0)
          (lib.concatStringsSep "." (lib.drop 1 parts))
        ];

  resolveExts = set: ids: lib.concatMap (id: pick (mkExtFromId set id)) ids;

  # VS Code's settings.json is written by the *application* (settings UI,
  # extensions such as Kilo Code) — so this module may only ever ADD missing
  # defaults, never replace the file. A replacement seeding step (heredoc, or
  # `rm -f` on the Home-Manager symlink plus `cat >`) destroys everything the
  # app wrote on every activation and drops the theme/fonts that only the store
  # copy carries; that is how a settings file ends up reset on every boot with
  # a trail of `*.backup-<timestamp>` files behind it.
  #
  # settings-merge.py merges JSONC-tolerantly, keeps every existing key, is a
  # byte-identical no-op on repeat runs, converts a leftover store symlink into
  # a real app-writable file (keeping the store content) and refuses to write
  # if a merge would drop a key.
  # The wrapper is deliberately a single store *file*, not `$out/bin/<name>`:
  # the activation below interpolates it as a command, so a directory output
  # would fail with "Is a directory" (exit 126) and abort the whole
  # home-manager generation. Emitting the script itself makes that class of
  # mistake impossible.
  settingsMerge = pkgs.runCommandLocal "vscode-settings-merge" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    # The merge contract is proven in this build: a merge that drops a key, a
    # rewrite on a no-op run, or a symlink conversion that loses the store
    # content fails the build here instead of destroying someone's settings.
    python3 ${./settings-merge.py} --selftest

    printf '#!%s\nexec %s %s "$@"\n' \
      ${pkgs.runtimeShell} ${pkgs.python3}/bin/python ${./settings-merge.py} \
      > $out
    chmod +x $out
  '';

in {
  programs.vscode = {
    enable = true;
    package = vscodeWaylandWrapper;
    profiles.default = {
      extensions =
        resolveExts pkgs.vscode-extensions openVSXIds
        ++ resolveExts marketplace marketplaceIds
        ++ lib.optionals (kiloCodeEnabled && kiloCodeExtension != null) [ kiloCodeExtension ]
        ++ lib.optionals (codex.enabled && codex.vscodeEnable && codex.vscodeExtension != null) [ codex.vscodeExtension ];
      # Stylix auto-enables its vscode target, which fills userSettings with the
      # theme/font keys — that turns settings.json into a store symlink and makes
      # it impossible for the editor (or an extension) to persist anything.
      # The generated theme *extension* stays (that is what the target installs
      # besides the settings), the settings file stays app-owned.
      userSettings = lib.mkForce { };
    };
  };

  # Merge the declarative defaults into the app-owned settings file.
  # Idempotent: after the first run this prints "nothing to add" and touches
  # nothing, so a rebuild never rewrites the file behind a running editor.
  home.activation.vscodeSeedUserSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    for settings_file in \
      "$HOME/.config/Code/User/settings.json" \
      "$HOME/.config/VSCodium/User/settings.json" \
      "$HOME/.config/code-server/User/settings.json"
    do
      $DRY_RUN_CMD ${settingsMerge} "$settings_file" "${seededUserSettingsFile}"
    done
  '';

  assertions = [
    # Guard against the class of bug this module exists to prevent: a
    # Home-Manager-managed symlink at the settings path plus the merge
    # activation above means linkGeneration replaces the file (moving the app's
    # content to *.backup-<timestamp>) on every boot and every switch. Pick one
    # owner — the application.
    {
      assertion =
        !(builtins.any
          (name: builtins.match ".*/(Code|VSCodium|code-server)/User/settings\\.json" name != null)
          (builtins.attrNames config.home.file));
      message = ''
        vscode: the User settings.json must stay app-writable, but something declares it
        as a home.file (a programs.vscode userSettings definition such as the auto-enabled
        stylix vscode target, or an xdg.configFile). Managed symlink + the settings merge
        activation = every app-written setting is wiped on each activation and boot.
        Keep the theme extension, drop the settings definition
        (see nix/user/editors/vscode/default.nix).
      '';
    }
    {
      assertion = (!codex.enabled) || (!codex.vscodeEnable) || codex.vscodeExtension != null;
      message = "Codex VSCode integration is enabled, but the OpenAI VSCode extension is unavailable in nix-vscode-extensions.";
    }
    {
      assertion = (!kiloCodeEnabled) || kiloCodeExtension != null;
      message = "settings.dev.ai.kiloCode=true but the Kilo Code VS Code extension is unavailable in nix-vscode-extensions.";
    }
  ];
}
