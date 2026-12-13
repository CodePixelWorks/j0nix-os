# PdfCraft (storytold/pdfcraft) — open-source PDF workbench (Rust).
#
# Packaged natively in nixpkgs. The pin carries 0.21.1; the `pdfcraft`
# override in lib/flake/overlays.nix carries it to the current upstream
# release (see there for the drop condition).
#
# History: this module used to consume the artcraft-nix AppImage, which was
# stuck at 0.4.0 upstream — hence the flake input and the
# fonts.fontDir.enable = mkForce workaround are gone. The native package
# carries its own fonts (CRAFT_FONTS_DIR -> pkgs.craft-fonts); nothing here
# depends on /usr/share/fonts.
{ pkgs, ... }:
{
  environment.systemPackages = [ pkgs.pdfcraft ];
}
