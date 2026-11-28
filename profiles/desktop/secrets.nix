{
  # Profile-scoped system secret defaults. These are machine-facing and should
  # live close to the active profile instead of in the shared central config.
  defaultSopsFile = ../../secrets/hosts/Jonas-PC.yaml;

  age = {
    generateKey = true;
    keyFile = "/var/lib/sops-nix/key.txt";
    sshKeyPaths = [ ];
  };

  system = {
    tailscale-auth-key = {
      key = "tailscale/auth_key";
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [ "tailscaled.service" ];
    };

    # Credentials for root-run nix fetches of https:// flake inputs
    # (private j0lab repos). Inputs are pinned to git+ssh in flake.nix,
    # but Renovate digest updates and any stray https URL would otherwise
    # prompt for credentials during `sudo nixos-rebuild` (root has no
    # ~/.netrc). Wired via nix.settings.netrc-file in nix/system/nix.
    nix-netrc = {
      key = "nix/netrc";
      owner = "root";
      group = "root";
      mode = "0400";
    };
  };
}
