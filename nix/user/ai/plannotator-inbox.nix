# plannotator-inbox.nix — the workstation's own Plannotator Inbox.
#
# Upstream design is one Inbox per computer ("one local window where your
# agents leave you messages"): the server side has its own stack on
# app-srv-01 (nixos-server-base modules/stacks/apps/plannotator-inbox) and
# this host cannot reach that one by MCP — its /mcp endpoint accepts
# loopback Hosts only and the registry is 0600 for its service user. So the
# workstation runs its own Inbox under the default data folder
# ($HOME/.plannotator) and the hermes MCP client (mcpPlugins.plannotator-inbox,
# see ai-cli.nix) reads the registry from there.
#
# The daemon is a systemd user unit; the MCP client autostarts a stopped
# Inbox on demand anyway, the unit just keeps one alive so the browser UI is
# there when the agent writes. The binary is Bun-compiled and expects
# /lib64/ld-linux-x86-64.so.2 — j0nix-os programs.nix-ld supplies it.
{
  config,
  inputs,
  lib,
  pkgs,
  settings,
  ...
}:
let
  ai = (settings.dev or { }).ai or { };
  mcpCfg = ai.hermesMcp or { };
  plannotatorCfg = mcpCfg.plannotator-inbox or { };
  hermesPackages = (inputs.hermes.packages or { }).${pkgs.stdenv.hostPlatform.system} or { };
  plannotatorPkg = hermesPackages.plannotator or null;
  enabled = (plannotatorCfg.enable or false) && plannotatorPkg != null;
in
lib.mkIf enabled {
  j0nix.user.software.packages = [ plannotatorPkg ];

  systemd.user.services.plannotator-inbox = {
    Unit = {
      Description = "Plannotator Inbox (agent questions and review surface)";
    };
    Service = {
      Type = "exec";
      ExecStart = "${plannotatorPkg}/bin/plannotator inbox --no-open";
      Restart = "always";
      RestartSec = 5;
      # Never open a browser tab from the service and never rewrite the
      # agent config files again on every start (that is the one-time
      # `plannotator inbox` first-run behaviour).
      Environment = [
        "PLANNOTATOR_BROWSER=none"
        "PLANNOTATOR_INBOX_CONNECT=0"
      ];
    };
    Install.WantedBy = [ "default.target" ];
  };
}
