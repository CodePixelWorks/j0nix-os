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
#   * Plugins (Plannotator's herdr-annotate / herdr-plannotator, herdr-browser
#     and the marketplace) are installed from GitHub imperatively with
#     `herdr plugin install <owner/repo> --yes`; they live in the user's
#     herdr data dir and run their own build hooks. Not managed here.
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
  # Same theme family as the desktop (settings.theme / stylix scheme).
  theme = settings.theme or "catppuccin";
in
lib.mkIf enabled {
  j0nix.user.software.packages = [ pkgs.herdr ];

  xdg.configFile."herdr/config.toml".text = ''
    # Managed by j0nix-os (nix/user/ai/herdr.nix). Only overrides live here;
    # `herdr --default-config` prints the full annotated reference and
    # `herdr config check` validates the merged file.
    onboarding = false

    [theme]
    name = "${theme}"

    [terminal]
    # Kitty graphics for images inside panes — Plannotator's
    # herdr-plannotator plugin opens reviews in a herdr-browser pane
    # through it (herdr-browser stays a separately installed plugin).
    kitty_graphics = true

    [update]
    # nix owns the binary; never check herdr.dev in the background.
    version_check = false
    manifest_check = false
  '';

  home.activation.herdrHermesIntegration = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ ! -f "$HOME/.hermes/plugins/herdr-agent-state/__init__.py" ] && [ -x "${pkgs.herdr}/bin/herdr" ]; then
      $DRY_RUN_CMD ${pkgs.herdr}/bin/herdr integration install hermes >/dev/null 2>&1 || true
    fi
  '';
}
