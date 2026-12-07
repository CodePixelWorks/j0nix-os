{
  description = "j0nix-os (independent gaming/dev NixOS)";

  outputs = inputs:
    import ./nix/system/lib/flake/outputs.nix {
      baseDir = ./.;
      inherit inputs;
    };

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";

    nix-cachyos-kernel = {
      # `release` branch = the Hydra-built kernels that are guaranteed
      # present in the upstream binary cache. Do NOT follow our
      # nixpkgs: the pinned overlay uses the flake's own nixpkgs
      # revision, and cache hits require exactly that revision.
      url = "github:xddxdd/nix-cachyos-kernel/release";
    };
    home-manager = {
      # master tracks the nixpkgs 26.11 cycle (HM cuts release-26.11 only
      # at release time; release.json: release=26.11, isReleaseBranch=false)
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-vscode-extensions = {
      url = "git+https://github.com/nix-community/nix-vscode-extensions?rev=69a9ce1fa6fec39b405660df82fd25994e67730a";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # ArtCraft apps (pdfcraft etc. — AppImage-packaged, verified mirrors,
    # github:ipeglin/artcraft-nix). Only the pdfcraft package is consumed.
    artcraft = {
      url = "github:ipeglin/artcraft-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    codex-cli-nix = {
      url = "git+https://github.com/sadjow/codex-cli-nix?rev=0ba1b93ea032580f9cf19ab26fb8a1b5d0f97f99";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    open-design = {
      # Community flake packaging Open Design from source (upstream
      # retired their own Nix distribution 2026-08-31, #7644 — the
      # nexu-io repo has no flake.nix anymore, which also killed
      # Renovate's lockFileMaintenance on this input). Keep its OWN
      # nixpkgs pin — it needs the current pnpm fetcher (v4) and
      # electron_44 from nixpkgs-unstable.
      url = "github:lasse-herzog/opendesign-flake";
    };
    mcp-language-server-src = {
      url = "git+https://github.com/isaacphi/mcp-language-server?rev=e4395849a52e18555361abab60a060802c06bf50";
      flake = false;
    };
    # Dev-workspace MCP servers (same pinned releases as server-base):
    # nil (Nix LSP tools), rust-analyzer (Rust LSP tools), file-toolbox
    # (fs ops/search/patch/git/code analysis). Consumed by ai-cli.nix as
    # hermes mcp_servers entries.
    nil-mcp = {
      url = "git+ssh://git@git.j0lab.xyz/Rust/nil-mcp.git?rev=98503297cdd6ea3cac79854139f294d69206d5d6";
    };
    rust-analyzer-mcp = {
      url = "git+ssh://git@git.j0lab.xyz/Rust/rust-analyzer-mcp.git?rev=b00bf3fe69fe9c0a5c5912fc45ca053828e72c6c";
    };
    file-toolbox-mcp = {
      url = "git+ssh://git@git.j0lab.xyz/Rust/file-toolbox-mcp.git?rev=25b4e17883023d8fc425f25b261a1568ec7f867d";
    };
    sops-nix = {
      url = "git+https://github.com/Mic92/sops-nix?rev=a1438ca361b05d1e70854d5495abcb34fdf6ff47";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    stylix = {
      url = "git+https://github.com/danth/stylix?rev=926063673683f3ed4810ae3edac4d69df7adf42a";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    ags = {
      url = "git+https://github.com/Aylur/ags?rev=bbee2f18939f1ec7ff720e717cf305e73635628f";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    dank-material-shell = {
      url = "git+https://github.com/AvengeMedia/DankMaterialShell?rev=c4aea85296a3a20e34be7e467170265c0c29dc38";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    quickshell-overview = {
      url = "git+https://github.com/Shanu-Kumawat/quickshell-overview?rev=47f0d402822b26805ed0ecea4a770c38c537b728";
      flake = false;
    };
    noctalia = {
      url = "git+https://github.com/noctalia-dev/noctalia-shell?rev=0d234d64e7e568ffdd9470292a68b8d0f40ea79a";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hyprmcp-src = {
      url = "git+https://github.com/stefanoamorelli/hyprmcp?rev=13d5195e6a474078183cb031771be7a71b330bb6";
      flake = false;
    };
    quickshell-stable = {
      url = "github:quickshell-mirror/quickshell?ref=v0.3.2";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    quickshell-dev = {
      url = "github:quickshell-mirror/quickshell?ref=master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    caelestia-shell = {
      url = "git+https://github.com/caelestia-dots/shell?rev=e72df8eb687246aa6c6ec6daa631073b374e5215";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.quickshell.follows = "quickshell-stable";
    };
    caelestia-shell-dev = {
      url = "github:caelestia-dots/shell?ref=main";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.quickshell.follows = "quickshell-dev";
    };
    hyprland = {
      url = "git+https://github.com/hyprwm/Hyprland?ref=refs/tags/v0.55.4&submodules=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixvim = {
      url = "git+https://github.com/nix-community/nixvim?rev=5980a626794486abad69fca7667f9c11dfbc3bd7";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hyprland-plugins = {
      url = "git+https://github.com/hyprwm/hyprland-plugins?rev=d2427d4d15b36df40468f5a58bbd67cdba19835d";
      inputs.hyprland.follows = "hyprland";
    };
    hypr-dynamic-cursors = {
      url = "git+https://github.com/VirtCode/hypr-dynamic-cursors?rev=2a8d0b735328d874a78ca93b2f201649f712a74a";
      inputs.hyprland.follows = "hyprland";
    };
    hyprkcs = {
      url = "git+https://github.com/kosa12/hyprKCS?rev=6319243ebf8da4b8456f49d36f07b5c24e032548";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hyprland-minimizer-orteip = {
      url = "git+https://github.com/0rteip/hyprland_minimizer?rev=3859257bab455e09742e7aec5bd5f70e8880ebf1";
      flake = false;
    };
    plasma-manager = {
      url = "git+https://github.com/nix-community/plasma-manager?rev=a19a2a029fa180911bd89c554dca1616e10f4c1d";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    zen-browser = {
      url = "git+https://github.com/0xc000022070/zen-browser-flake?rev=9342d127aa8c585e82f3f57ddb25800fd546029f";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    aagl = {
      url = "git+https://github.com/ezKEa/aagl-gtk-on-nix?rev=d82d6d6f66caf4b63fb154e62fad83c627874127";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
}
