{
  baseDir,
  inputs,
  nixpkgs,
}:
let
  vscodeOverlay = inputs.nix-vscode-extensions.overlays.default;

  localFixesOverlay = final: prev: {
    # NOTE: nixos-26.11 pin (2026-11-30). The 27.05-cycle workarounds
    # (ollama-cuda nvml merge, gtksourceview4/5 + crush + fwupd +
    # feedparser test skips, rpm output cycle) were dropped with the pin
    # — the 26.11 branches ship versions that build from Hydra's binary
    # cache as-is. Re-add individually only if a build actually fails.
    # ⚠ Cache-verification must use THIS flake's pkgs flavor, not plain
    # legacyPackages: stylix's postFixup injects a base16 stylesheet into
    # gtksourceview4/5, so our drv never matches Hydra's cache — those
    # packages (plus libjcat/fwupd in our closure and the rpm CMake
    # output cycle, which only bites on local builds) rebuild locally
    # and need the test skips below. Verified 2026-11-30 via
    # nix derivation show diff: only diff = stylix postFixup.
    # rpm 6.1.0: the multi-output split (out/man/dev) creates an
    # output-reference cycle in the CMake-based build — collapse to
    # out+man; nothing in the j0nix-os closure links against rpm
    # headers.
    rpm = prev.rpm.overrideAttrs (_old: {
      outputs = [ "out" "man" ];
    });
    # gtksourceview 4.8.4 / 5.22.0: tests abort with SIGABRT under
    # xvfb-run in the nix sandbox (GTK/GLib environment issue).
    gtksourceview4 = prev.gtksourceview4.overrideAttrs (_old: {
      doCheck = false;
    });
    gtksourceview5 = prev.gtksourceview5.overrideAttrs (_old: {
      doCheck = false;
    });
    # libjcat 0.2.6: jcat-self-test SIGABRTs in the nix sandbox; blocks
    # fwupd's build as a dependency.
    libjcat = prev.libjcat.overrideAttrs (_old: {
      doCheck = false;
    });
    # fwupd 2.1.10: 2/142 tests abort with SIGABRT in the nix sandbox
    # (fwupd-client-test, fu-engine-gtypes-test).
    fwupd = prev.fwupd.overrideAttrs (_old: {
      doCheck = false;
    });
    # crush 0.101.0 (also in 26.11): agent tests fail with "mkdir
    # /tmp/crush-test/...: permission denied" in the nix sandbox (test
    # fixture needs writable /tmp dirs) — environment issue, not a
    # package defect.
    crush = prev.crush.overrideAttrs (_old: {
      doCheck = false;
    });
    # zfs 2.4.4 (CachyOS source) picks the bash-completion install dir by
    # VENDOR case; the sandbox resolves to the arch branch
    # (/usr/share/bash-completion/completions) and `make install` dies with
    # "mkdir: cannot create directory '/usr/share'". nixpkgs' postPatch only
    # rewrites the legacy fallback branch. Force the store path via make
    # override — command-line assignment beats the configure-derived value.
    zfs = prev.zfs.overrideAttrs (old: {
      makeFlags = (old.makeFlags or [ ]) ++ [
        "bashcompletiondir=$(out)/share/bash-completion/completions"
      ];
    });
    j0nix-wallpapers = final.callPackage (baseDir + "/nix/system/software/pkgs/assets/j0nix-wallpapers.nix") { };
    mauiman4 = final.callPackage (baseDir + "/nix/system/software/pkgs/maui/mauiman4.nix") { };
    mauikit4 = final.callPackage (baseDir + "/nix/system/software/pkgs/maui/mauikit4.nix") { };
    naps2 = prev.naps2.overrideAttrs (old: {
      postInstall = (old.postInstall or "") + ''
        substituteInPlace $out/lib/naps2/appsettings.xml \
          --replace-fail '<Theme mode="default">Default</Theme>' \
                         '<Theme mode="default">Dark</Theme>'
      '';
    });
    # pdfcraft 0.23.2: the pinned nixpkgs carries 0.21.1, and the previous
    # consumer (inputs.artcraft, AppImage from github:ipeglin/artcraft-nix)
    # was stuck at 0.4.0 — the artcraft mirror never moved past it. Carry
    # the upstream nixpkgs expression forward until the pin moves: same
    # derivation shape, only version, hashes and the 0.22/0.23 upstream
    # build fixes differ (krilla patch entry, startup-update-check string,
    # bundled AWS-LC instead of the system library + cmake to build it).
    # Drop this entry once the pin's pkgs.pdfcraft.version is >= 0.23.2.
    pdfcraft = prev.pdfcraft.overrideAttrs (old: {
      version = "0.23.2";
      src = final.fetchFromGitHub {
        owner = "storytold";
        repo = "pdfcraft";
        tag = "v0.23.2";
        hash = "sha256-vtTyfe4I65pcPxSBg9jaXex8LF9s23sFitPBT3/GXOw=";
      };
      cargoHash = "sha256-XmJ1BXzxoIokmqZmYdVOMMfn2XkcVBwjH9N8ZlraGOs=";
      postPatch = ''
        sed -i -E '/^(egui_demo_lib|egui_inspection|egui_system_font_provider|krilla) = /d' Cargo.toml

        # No upstream opt-out yet: https://github.com/storytold/craft-libs/issues/492
        substituteInPlace apps/pdfcraft/src/main.rs \
          --replace-fail 'app.set_startup_update_check(!is_nightly());' 'app.set_startup_update_check(false);'
      ''
      + final.lib.optionalString prev.stdenv.hostPlatform.isx86_64 ''
            # rten-gemm uses AVX512-VNNI intrinsics that fail to compile with nixpkgs rustc.
            substituteInPlace "$cargoDepsCopy"/source-registry-0/rten-gemm-*/src/i8dot.rs \
              --replace-fail \
              '            if let Some(isa) = x86_64::Avx512VnniIsa::new() {
                        return unsafe { dispatch_avx512_vnni(isa, self) };
                    }
        ' \
              ""
      '';
      nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ final.cmake ];
      buildInputs = [ ];
      preBuild = "unset AWS_LC_SYS_USE_SYSTEM";
    });
    bettersoundcloud = final.callPackage (baseDir + "/nix/system/software/pkgs/audio/better-soundcloud.nix") { };
    mcp-language-server-j0nix = final.callPackage (baseDir + "/nix/system/software/pkgs/dev/mcp-language-server.nix") {
      src = inputs.mcp-language-server-src;
    };
    # Gitea MCP server: consumed from the curated hermes-package (private
    # stand, 1.7.0 — matches the plugin module's contract), like
    # drone-ci-mcp/comfy-mcp. The local pinned build (gitea-mcp.nix,
    # gitea.com upstream) stays as fallback for the public mirror, where
    # the private hermes input is absent.
    gitea-mcp =
      let
        system = final.stdenv.hostPlatform.system;
        pkg = ((inputs.hermes or { }).packages or { }).${system} or null;
        hgm = if pkg != null then pkg.gitea-mcp or null else null;
      in
      if hgm != null then
        hgm
      else
        final.callPackage (baseDir + "/nix/system/software/pkgs/dev/gitea-mcp.nix") { };
    donsetch = final.callPackage (baseDir + "/nix/system/software/pkgs/dev/donsetch.nix") { };
    # Drone CI MCP server (Rust/drone-ci-mcp): consumed from the curated
    # hermes-package (private stand), like comfy-mcp — the hermes input
    # carries the aws-lc-sys fix (dontCargoUseSystemLibs + cmake). The
    # direct flake input stays as fallback for the public mirror (no
    # private hermes input there; its own nixpkgs predates the
    # AWS_LC_SYS_USE_SYSTEM hook force, so it builds without the fix).
    # ai-cli.nix has no uvx fallback for drone — an assertion covers the
    # unavailability case.
    drone-ci-mcp =
      let
        system = final.stdenv.hostPlatform.system;
        pkg = ((inputs.hermes or { }).packages or { }).${system} or null;
        dcm = if pkg != null then pkg.drone-ci-mcp or null else null;
        ipkg = ((inputs.drone-ci-mcp or { }).packages or { }).${system} or null;
        icm = if ipkg != null then ipkg.drone-ci-mcp or null else null;
      in
      if dcm != null then dcm else icm;
    # ComfyUI MCP server from the curated hermes-package input (bundles
    # the comfy-cli engine). Null when the private input is absent —
    # ai-cli.nix falls back to the uvx wrapper in that case, so the
    # public mirror keeps a working comfy MCP.
    comfy-mcp =
      let
        system = final.stdenv.hostPlatform.system;
        pkg = ((inputs.hermes or { }).packages or { }).${system} or null;
      in
      if pkg != null then pkg.comfy-mcp or null else null;
    nexus-collection-dl = final.callPackage (baseDir + "/nix/system/software/pkgs/gaming/nexus-collection-dl.nix") { };
    # GDLauncher Carbon on the current upstream release: nixpkgs still
    # ships 2.0.24 (Feb 2025, no bump since); the official CDN carries
    # 2.0.40 (Jul 2026, last-modified verified). Re-extract the AppImage
    # with the bumped version and keep nixpkgs' whole packaging
    # (wrapper, bundled Javas, desktop items) via overrideAttrs.
    gdlauncher-carbon = prev.gdlauncher-carbon.overrideAttrs (_old: {
      version = "2.0.40";
      src = final.appimageTools.extract {
        pname = "gdlauncher-carbon";
        version = "2.0.40";
        src = final.fetchurl {
          url = "https://cdn-raw.gdl.gg/launcher/GDLauncher__2.0.40__linux__x64.AppImage";
          hash = "sha256-3XwB8zPOX83zxpPiRtLoKb+CBJF6ax7y3WfQyEXbAzY=";
        };
      };
    });
    nms-amumss = final.callPackage (baseDir + "/nix/system/software/pkgs/gaming/nms-amumss.nix") { };
    openldap = prev.openldap.overrideAttrs (_: {
      doCheck = false;
      doInstallCheck = false;
      dontCheck = true;
    });
    udisks = prev.udisks.overrideAttrs (_: {
      # udisks 2.11.1 currently aborts one spawned-job unit test on this nixpkgs
      # revision, which blocks the system closure through gvfs/udiskie.
      doCheck = false;
    });
    qmlgreet = final.callPackage (baseDir + "/nix/system/software/pkgs/greetd/qmlgreet.nix") { };
    bubblewrap-ai = final.callPackage (baseDir + "/nix/system/dev/pkgs/bubblewrap-ai.nix") { };
    vagrant-with-libvirt = final.callPackage (baseDir + "/nix/system/software/pkgs/dev/vagrant-with-libvirt.nix") {
      nixpkgsSrc = nixpkgs.outPath;
    };
    bambu-studio-appimage = final.callPackage (baseDir + "/nix/system/software/pkgs/printing/bambu-studio-appimage.nix") { };
    # Workstation hermes: the curated hermes-mem0 variant from the
    # NixOS/hermes input (private Gitea, see flake.nix) — consumed
    # DIRECTLY, no extra wrapper. History: this was hermes-agent-ext, a
    # wrapper that injected an extra ollama-client PYTHONPATH env; the
    # hermes-mem0 package variant carries the whole mem0 dependency
    # group (ollama client included) in its own sealed venv, so the
    # wrapper only duplicated dependency maintenance and broke on a
    # Python ABI mismatch (pydantic_core 3.12 vs 3.14). Single source
    # of truth: the package itself.
    hermes-agent-ext =
      let
        system = final.stdenv.hostPlatform.system;
        hermesPkg =
          if (inputs ? hermes)
             && (inputs.hermes ? packages)
             && (inputs.hermes.packages.${system} or null) != null
             && (inputs.hermes.packages.${system} ? hermes-mem0)
          then inputs.hermes.packages.${system}.hermes-mem0
          else null;
      in
      hermesPkg;
    hyprland-minimizer-orteip = prev.rustPlatform.buildRustPackage {
      pname = "hyprland_minimizer";
      version = "unstable";
      src = inputs."hyprland-minimizer-orteip";
      cargoLock = {
        lockFile = "${inputs."hyprland-minimizer-orteip"}/Cargo.lock";
      };
      meta = with prev.lib; {
        description = "Hyprland minimizer implementation by 0rteip";
        homepage = "https://github.com/0rteip/hyprland_minimizer";
        license = licenses.mit;
        maintainers = [ ];
        mainProgram = "hyprland-minimizer";
        platforms = platforms.linux;
      };
    };
    lager = prev.lager.overrideAttrs (old: {
      cmakeFlags = (old.cmakeFlags or [ ]) ++ [
        "-DBoost_NO_BOOST_CMAKE=ON"
        "-Dlager_BUILD_TESTS=OFF"
      ];
    });
  };
  resolveOverlay =
    if (inputs ? resolve-patch) then
      final: prev: {
        davinci-resolve-studio = final.callPackage (inputs.resolve-patch + "/package.nix") {
          davinci-resolve-studio = prev.davinci-resolve-studio;
        };
      }
    else
      _final: _prev: { };
in
{
  inherit vscodeOverlay localFixesOverlay resolveOverlay;

  default = [
    vscodeOverlay
    localFixesOverlay
    resolveOverlay
  ];
}
