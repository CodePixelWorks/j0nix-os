#!/usr/bin/env bash
# Repair stale Autodesk Fusion launchers left behind by the upstream Wine
# installer.
#
# The upstream installer drops shortcuts that hardcode a WINEPREFIX
# (~/.local/share/Autodesk-Unofficial/wineprefixes/fusion-2) and the path of
# its own helper script. Both stop existing as soon as the installation
# directory moves, and because the entries run with Terminal=false nothing is
# ever printed: Wine creates an empty prefix, cannot find the .lnk, exits, and
# the user sees "Fusion does not start". The managed Home Manager entry keeps
# working, so the failure is invisible until somebody compares both launchers.
#
# Policy:
#   * a stale Fusion entry on the Desktop is replaced by a symlink to the
#     managed entry, so the icon stays where the user expects it and starts
#     the current installation
#   * a stale Fusion entry anywhere else (application menu) is moved out of
#     the XDG data path into a quarantine directory
#   * entries that are not Fusion shortcuts are never touched
#
# Usage: prune-stale-launchers.sh [--dry-run] [--selftest]
#
# Exit status is always 0 unless --selftest fails: this runs inside a Home
# Manager activation, where a non-zero step aborts the whole generation.

set -uo pipefail

MANAGED_ENTRY_NAME="autodesk-fusion.desktop"
DRY_RUN=0

say() { printf 'autodesk-fusion prune: %s\n' "$*" >&2; }

state_file() {
  printf '%s/j0nix/autodesk-fusion-prune.log' "${XDG_STATE_HOME:-${HOME:-}/.local/state}"
}

note() {
  say "$*"
  local file dir
  file="$(state_file)"
  dir="${file%/*}"
  mkdir -p "$dir" 2>/dev/null || return 0
  printf '%s %s\n' "$(date -Is 2>/dev/null || date)" "$*" >>"$file" 2>/dev/null || true
}

applications_dir() {
  printf '%s/applications' "${XDG_DATA_HOME:-${HOME:-}/.local/share}"
}

desktop_dir() {
  local cfg dir
  cfg="${XDG_CONFIG_HOME:-${HOME:-}/.config}/user-dirs.dirs"
  dir=""
  if [ -r "$cfg" ]; then
    dir="$(sed -n 's/^XDG_DESKTOP_DIR="\(.*\)"$/\1/p' "$cfg" | head -n1)"
    dir="${dir/#\$HOME/${HOME:-}}"
  fi
  [ -n "$dir" ] || dir="${HOME:-}/Desktop"
  printf '%s' "$dir"
}

quarantine_dir() {
  printf '%s/j0nix/fusion-launcher-quarantine' "${XDG_STATE_HOME:-${HOME:-}/.local/state}"
}

managed_entry() {
  printf '%s/%s' "$(applications_dir)" "$MANAGED_ENTRY_NAME"
}

# Only files that carry an upstream-installer signature are considered.
is_fusion_launcher() {
  local file="$1"
  [ -f "$file" ] || return 1
  grep -q 'Autodesk Fusion\.lnk' "$file" 2>/dev/null && return 0
  grep -q 'swap_desktop_files\.sh' "$file" 2>/dev/null && return 0
  return 1
}

extract_wineprefix() {
  local file="$1" raw
  raw="$(sed -n 's/.*WINEPREFIX=\("[^"]*"\|[^ "]*\).*/\1/p' "$file" 2>/dev/null | head -n1)"
  raw="${raw%\"}"
  raw="${raw#\"}"
  raw="${raw/#\$HOME/${HOME:-}}"
  printf '%s' "$raw"
}

# Prints a human readable reason and returns 0 when the launcher is stale,
# prints nothing and returns 1 when it still works.
stale_reason() {
  local file="$1" prefix helper
  if grep -q 'Autodesk Fusion\.lnk' "$file" 2>/dev/null; then
    prefix="$(extract_wineprefix "$file")"
    if [ -z "$prefix" ]; then
      printf 'shortcut has no resolvable WINEPREFIX'
      return 0
    fi
    if [ ! -d "$prefix" ]; then
      printf 'WINEPREFIX is gone: %s' "$prefix"
      return 0
    fi
    if [ ! -f "$prefix/drive_c/users/Public/Desktop/Autodesk Fusion.lnk" ]; then
      printf 'shortcut target is missing inside %s' "$prefix"
      return 0
    fi
  fi
  if grep -q 'swap_desktop_files\.sh' "$file" 2>/dev/null; then
    helper="$(grep -o '[^"'"'"' ]*swap_desktop_files\.sh' "$file" 2>/dev/null | head -n1)"
    helper="${helper/#\$HOME/${HOME:-}}"
    if [ -n "$helper" ] && [ ! -e "$helper" ]; then
      printf 'installer helper is gone: %s' "$helper"
      return 0
    fi
  fi
  return 1
}

quarantine() {
  local file="$1" target
  target="$(quarantine_dir)/$(date +%Y%m%dT%H%M%S 2>/dev/null || printf unknown)-$(basename "$file")"
  if [ "$DRY_RUN" = "1" ]; then
    note "would quarantine $file"
    return 0
  fi
  mkdir -p "$(quarantine_dir)" 2>/dev/null || { say "cannot create $(quarantine_dir); leaving $file alone"; return 0; }
  if mv -f "$file" "$target" 2>/dev/null; then
    note "quarantined $file -> $target"
  else
    say "could not move $file; leaving it alone"
  fi
}

replace_with_managed_entry() {
  local file="$1" managed="$2"
  if [ "$DRY_RUN" = "1" ]; then
    note "would point $file at $managed"
    return 0
  fi
  quarantine "$file"
  if ln -sfn "$managed" "$file" 2>/dev/null; then
    note "pointed $file at $managed"
  fi
}

# Handles one candidate file.
handle_launcher() {
  local file="$1" on_desktop="$2" managed reason
  managed="$(managed_entry)"
  reason="$(stale_reason "$file")" || return 0
  [ -n "$reason" ] || return 0

  # Never follow symlinks: a symlink already points at the managed entry.
  if [ -L "$file" ]; then
    return 0
  fi

  note "stale launcher: $file ($reason)"
  if [ "$on_desktop" = "1" ] && [ -f "$managed" ]; then
    replace_with_managed_entry "$file" "$managed"
  else
    quarantine "$file"
  fi
}

prune() {
  local desktop apps file
  desktop="$(desktop_dir)"
  apps="$(applications_dir)"

  if [ -d "$desktop" ]; then
    for file in "$desktop"/*.desktop; do
      [ -e "$file" ] || continue
      handle_launcher "$file" 1
    done
  fi

  if [ -d "$apps" ]; then
    while IFS= read -r file; do
      [ -n "$file" ] || continue
      handle_launcher "$file" 0
    done < <(find "$apps" -type f -name '*.desktop' 2>/dev/null)
  fi

  return 0
}

selftest() {
  local fails=0
  TEST_ROOT="$(mktemp -d)"
  trap 'rm -rf "${TEST_ROOT:-}"' EXIT
  root="$TEST_ROOT"
  SELF="${BASH_SOURCE[0]}"
  [ -f "$SELF" ] && SELF="$(cd "$(dirname "$SELF")" && pwd)/$(basename "$SELF")"

  # --- fixture -------------------------------------------------------------
  mkdir -p "$root/home/Desktop" \
           "$root/home/.local/share/applications/wine/Programs/Autodesk" \
           "$root/home/.config"
  printf 'XDG_DESKTOP_DIR="$HOME/Desktop"\n' >"$root/home/.config/user-dirs.dirs"
  printf '[Desktop Entry]\nName=Autodesk Fusion\nExec=/nix/store/x/bin/autodesk-fusion %%U\n' \
    >"$root/home/.local/share/applications/autodesk-fusion.desktop"
  printf '[Desktop Entry]\nName=Autodesk Fusion\nExec=env "WINEPREFIX=%s/wineprefixes/fusion-2" wine "C:\\\\\\\\users\\\\\\\\Public\\\\\\\\Desktop\\\\\\\\Autodesk Fusion.lnk"\n' \
    "$root/home/.local/share/Autodesk-Unofficial" >"$root/home/Desktop/Autodesk Fusion.desktop"
  printf '[Desktop Entry]\nName=Swap Autodesk Fusion Installation\nExec=bash -c '"'"'"$HOME/.local/share/Autodesk-Unofficial/bin/swap_desktop_files.sh" fusion'"'"'\n' \
    >"$root/home/.local/share/applications/wine/Programs/Autodesk/Swap.desktop"
  # Entries that must survive untouched:
  mkdir -p "$root/home/live-prefix/drive_c/users/Public/Desktop"
  : >"$root/home/live-prefix/drive_c/users/Public/Desktop/Autodesk Fusion.lnk"
  printf '[Desktop Entry]\nName=Autodesk Fusion\nExec=env "WINEPREFIX=%s/live-prefix" wine "C:\\\\\\\\users\\\\\\\\Public\\\\\\\\Desktop\\\\\\\\Autodesk Fusion.lnk"\n' \
    "$root/home" >"$root/home/Desktop/Working Fusion.desktop"
  printf '[Desktop Entry]\nName=Genshin Impact\nExec=lutris lutris:rungame/genshin-impact\n' \
    >"$root/home/Desktop/keep-lutris.desktop"

  # --- first run -----------------------------------------------------------
  HOME="$root/home" XDG_DATA_HOME="$root/home/.local/share" \
    XDG_CONFIG_HOME="$root/home/.config" XDG_STATE_HOME="$root/home/.local/state" \
    bash "$SELF" || true

  [ -L "$root/home/Desktop/Autodesk Fusion.desktop" ] \
    && [ "$(readlink "$root/home/Desktop/Autodesk Fusion.desktop")" = "$root/home/.local/share/applications/autodesk-fusion.desktop" ] \
    && echo "selftest ok: desktop shortcut now points at the managed entry" \
    || { echo "selftest FAILED: desktop shortcut was not relinked" >&2; fails=1; }

  [ ! -e "$root/home/.local/share/applications/wine/Programs/Autodesk/Swap.desktop" ] \
    && echo "selftest ok: stale menu entry was removed from the XDG path" \
    || { echo "selftest FAILED: stale menu entry survived" >&2; fails=1; }

  [ -f "$root/home/Desktop/Working Fusion.desktop" ] \
    && [ -f "$root/home/Desktop/keep-lutris.desktop" ] \
    && echo "selftest ok: working and unrelated launchers are untouched" \
    || { echo "selftest FAILED: unrelated launcher was modified" >&2; fails=1; }

  [ "$(find "$root/home/.local/state/j0nix/fusion-launcher-quarantine" -type f 2>/dev/null | wc -l)" -ge 1 ] \
    && echo "selftest ok: removed entries are preserved in quarantine" \
    || { echo "selftest FAILED: nothing quarantined" >&2; fails=1; }

  # --- second run must be a no-op -----------------------------------------
  local before after
  before="$(cd "$root/home" && find . -type f -o -type l | sort | xargs -r ls -ld 2>/dev/null | md5sum)"
  HOME="$root/home" XDG_DATA_HOME="$root/home/.local/share" \
    XDG_CONFIG_HOME="$root/home/.config" XDG_STATE_HOME="$root/home/.local/state" \
    bash "$SELF" || true
  after="$(cd "$root/home" && find . -type f -o -type l | sort | xargs -r ls -ld 2>/dev/null | md5sum)"
  [ "$before" = "$after" ] \
    && echo "selftest ok: second run changes nothing" \
    || { echo "selftest FAILED: second run was not idempotent" >&2; fails=1; }

  # --- no managed entry: quarantine instead of a dangling symlink ---------
  local other="$root/other"
  mkdir -p "$other/Desktop" "$other/.local/share/Autodesk-Unofficial"
  printf '[Desktop Entry]\nName=Autodesk Fusion\nExec=env "WINEPREFIX=%s/wineprefixes/fusion-2" wine "C:\\\\\\\\users\\\\\\\\Public\\\\\\\\Desktop\\\\\\\\Autodesk Fusion.lnk"\n' \
    "$other/.local/share/Autodesk-Unofficial" >"$other/Desktop/Autodesk Fusion.desktop"
  HOME="$other" XDG_DATA_HOME="$other/.local/share" XDG_STATE_HOME="$other/.local/state" \
    bash "$SELF" || true
  [ ! -L "$other/Desktop/Autodesk Fusion.desktop" ] \
    && echo "selftest ok: without a managed entry the shortcut is quarantined, not relinked" \
    || { echo "selftest FAILED: dangling symlink created" >&2; fails=1; }

  # --- --dry-run must not touch anything ---------------------------------
  local dry="$root/dry"
  mkdir -p "$dry/Desktop" "$dry/.local/share/Autodesk-Unofficial"
  printf '[Desktop Entry]\nName=Autodesk Fusion\nExec=env "WINEPREFIX=%s/wineprefixes/fusion-2" wine "C:\\\\\\\\users\\\\\\\\Public\\\\\\\\Desktop\\\\\\\\Autodesk Fusion.lnk"\n' \
    "$dry/.local/share/Autodesk-Unofficial" >"$dry/Desktop/Autodesk Fusion.desktop"
  HOME="$dry" XDG_DATA_HOME="$dry/.local/share" XDG_STATE_HOME="$dry/.local/state" \
    bash "$SELF" --dry-run || true
  [ -f "$dry/Desktop/Autodesk Fusion.desktop" ] && [ ! -L "$dry/Desktop/Autodesk Fusion.desktop" ] \
    && echo "selftest ok: --dry-run leaves the desktop alone" \
    || { echo "selftest FAILED: --dry-run modified the desktop" >&2; fails=1; }

  if [ "$fails" -ne 0 ]; then
    echo "selftest FAILED" >&2
    return 1
  fi
  echo "selftest passed"
  return 0
}

case "${1:-}" in
  --selftest) selftest; exit $? ;;
  --dry-run) DRY_RUN=1; prune; exit 0 ;;
  "") prune; exit 0 ;;
  *) printf 'usage: %s [--dry-run|--selftest]\n' "$0" >&2; exit 2 ;;
esac
