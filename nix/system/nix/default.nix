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
        # In-house attic caches (mirror of the CACHES table in the
        # Rust-MCP pipelines): mcp-pkgs (MCP package outputs pushed by
        # the Rust repos' release builds), fleet (shared fleet
        # packages) and default (davinci-resolve-studio-patch CI — the
        # ~4 GB DaVinci closure must never be rebuilt locally; the
        # patch-repo pipeline builds it against the repo's nixpkgs and
        # pushes inner + patched to this bucket). Attic serves each
        # cache under its own route; a bare-host or wrong-route URL
        # returns 404 for nix-cache-info and every lookup fails
        # silently (nix falls through).
        "https://cache.j0lab.xyz/mcp-pkgs"
        "https://cache.j0lab.xyz/fleet"
        "https://cache.j0lab.xyz/default"
      ];
      trustedPublicKeys = [
        "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ="
        # mcp-pkgs + fleet attic signing keys (same as the CACHES table
        # in the Rust-MCP pipelines)
        "mcp-pkgs:4ukmQiXmYrnLQG88pCvleSGT+fDMdeUjTtNSjT3Nxwk="
        "fleet:paxYbbjwD+72mViscm/YFqofdqoPMfGVX4PPVeOsIJs="
        # default attic cache (davinci-resolve-studio-patch pipeline)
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
    };

    nix.gc = {
      inherit (cfg.gc) automatic dates options;
    };

    nix.optimise.automatic = cfg.optimise.automatic;
  };
}
