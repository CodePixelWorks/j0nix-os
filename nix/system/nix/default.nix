{ config, lib, settings, ... }:
let
  cfg = config.j0nix.desktop.nix;
  users = builtins.attrNames (settings.userSettings or { });
in
{
  options.j0nix.desktop.nix = {
    allowUnfree = lib.mkOption {
      type = lib.types.bool;
      default = true;
    };

    experimentalFeatures = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "nix-command" "flakes" ];
    };

    substituters = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
    };

    trustedPublicKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
    };

    trustedUsers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "root" ];
    };

    gc = {
      automatic = lib.mkOption {
        type = lib.types.bool;
        default = true;
      };
      dates = lib.mkOption {
        type = lib.types.str;
        default = "weekly";
      };
      options = lib.mkOption {
        type = lib.types.str;
        default = "--delete-older-than 14d";
      };
    };

    optimise.automatic = lib.mkOption {
      type = lib.types.bool;
      default = true;
    };
  };

  config = {
    j0nix.desktop.nix = {
      allowUnfree = lib.mkDefault true;
      experimentalFeatures = lib.mkDefault [ "nix-command" "flakes" ];
      trustedUsers = lib.mkDefault ([ "root" ] ++ users);
      substituters = [
        # CachyOS kernel binary cache (see nix-cachyos-kernel README;
        # cache hits require the flake's own nixpkgs rev via the pinned
        # overlay). Appended to by hyprland.nix (hyprland.cachix.org),
        # aagl.nix (its own nixConfig) and the fleet attic below.
        "https://cache.lantian.pub/lantian"
        # Fleet attic (cache.j0lab.xyz) — CI-pushed packages and local
        # builds shared with the servers.
        "https://cache.j0lab.xyz"
      ];
      trustedPublicKeys = [
        "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ="
        # fleet attic signing key (attic cache 'default')
        "default:5H4f5V5KItu2HsoWWFVZv7gl6gW8F7hmp2vbjSvzQKA="
      ];
      gc = {
        automatic = lib.mkDefault true;
        dates = lib.mkDefault "weekly";
        options = lib.mkDefault "--delete-older-than 14d";
      };
      optimise.automatic = lib.mkDefault true;
    };

    nixpkgs.config.allowUnfree = cfg.allowUnfree;

    # Let sudo pass SSH_AUTH_SOCK so nix-daemon can use the user's
    # SSH agent for private git+ssh:// flake inputs.
    security.sudo.extraConfig = "Defaults env_keep += SSH_AUTH_SOCK";

    nix.settings = {
      experimental-features = cfg.experimentalFeatures;
      substituters = cfg.substituters;
      trusted-public-keys = cfg.trustedPublicKeys;
      trusted-users = cfg.trustedUsers;
    } // lib.optionalAttrs (settings.secrets.system ? "nix-netrc") {
      # Root-run fetches of https:// flake inputs (private repos) read
      # credentials from a netrc file; without it `sudo nixos-rebuild`
      # prompts for a username. The ssh:// pins in flake.nix make this a
      # rarely-needed fallback (SSH_AUTH_SOCK covers the normal path).
      netrc-file = "/run/secrets/nix-netrc";
    };

    nix.gc = {
      inherit (cfg.gc) automatic dates options;
    };

    nix.optimise.automatic = cfg.optimise.automatic;
  };
}
