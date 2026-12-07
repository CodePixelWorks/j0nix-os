#!/usr/bin/env python3
"""Merge the Home-Manager seed keys into a live VS Code settings file.

Why this exists
---------------
``~/.config/Code/User/settings.json`` is written by the *application* (VS Code
settings UI, extensions such as Kilo Code) and seeded by Nix. A seeding step
that replaces the file — ``cat >``, or ``rm -f`` on a Home-Manager symlink plus
a heredoc — throws away everything the app wrote on every activation and every
boot, and leaves a ``*.backup-<timestamp>`` trail behind. That is data loss,
not "seeding".

Contract enforced here:

* **Merge, never replace.** Only keys missing from the current file are added.
* **Never drop a key.** If the merged result would lose a key that the current
  file already has, abort without writing (defence against a later
  "simplification" that turns this back into a seed).
* **JSONC tolerant.** VS Code writes comments and trailing commas; a strict
  ``json.load`` turns that into a wiped file.
* **Byte-stable when nothing changes.** No write, no mtime bump, no file-watcher
  churn on every activation.
* **App-writable result.** A Home-Manager symlink is converted into a real file
  that carries the store content, so theme/fonts survive the conversion.

Usage:
    settings-merge.py <settings-file> <seed-file> [--quiet]
    settings-merge.py --selftest
"""

from __future__ import annotations

import json
import os
import re
import sys
import tempfile

USAGE = "usage: settings-merge.py <settings-file> <seed-file> [--quiet] | --selftest"

BACKUP_SUFFIX = ".pre-vscode-seed"


def strip_jsonc(text: str) -> str:
    """Remove // and /* */ comments plus trailing commas, string-aware."""
    out: list[str] = []
    i = 0
    in_string = False
    escaped = False
    while i < len(text):
        ch = text[i]
        nxt = text[i + 1] if i + 1 < len(text) else ""
        if in_string:
            out.append(ch)
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_string = False
            i += 1
            continue
        if ch == '"':
            in_string = True
            out.append(ch)
            i += 1
            continue
        if ch == "/" and nxt == "/":
            i += 2
            while i < len(text) and text[i] != "\n":
                i += 1
            continue
        if ch == "/" and nxt == "*":
            i += 2
            while i + 1 < len(text) and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i += 2
            continue
        out.append(ch)
        i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


def load(path: str) -> dict:
    with open(path, "r", encoding="utf-8-sig") as handle:
        raw = handle.read()
    if not raw.strip():
        return {}
    parsed = json.loads(strip_jsonc(raw))
    if not isinstance(parsed, dict):
        raise ValueError(f"{path}: top level is not an object")
    return parsed


def render(data: dict) -> str:
    return json.dumps(data, indent=2, sort_keys=True, ensure_ascii=False) + "\n"


def write_atomic(path: str, content: str) -> None:
    directory = os.path.dirname(path) or "."
    os.makedirs(directory, exist_ok=True)
    mode = 0o644
    if os.path.exists(path):
        mode = os.stat(path).st_mode & 0o777
    handle, tmp = tempfile.mkstemp(dir=directory, prefix=".settings-merge-")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as fh:
            fh.write(content)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def deref_symlink(path: str, log) -> None:
    """Turn a Home-Manager store symlink into a real, app-writable file."""
    if not os.path.islink(path):
        return
    target = os.path.realpath(path)
    content = ""
    if os.path.exists(target):
        with open(target, "r", encoding="utf-8-sig") as handle:
            content = handle.read()
    os.unlink(path)
    write_atomic(path, content if content.endswith("\n") or not content else content + "\n")
    log(f"converted store symlink -> real file (kept {len(content)} bytes of store content)")


def merge_file(settings_path: str, seed_path: str, log, quiet: bool = False) -> int:
    parent = os.path.dirname(settings_path)
    if not os.path.isdir(parent):
        # Code / VSCodium / code-server share this activation; only the ones
        # actually installed get their settings touched.
        if not quiet:
            log("skipped (app not installed)")
        return 0

    deref_symlink(settings_path, log)

    seed = load(seed_path)

    if not os.path.exists(settings_path):
        write_atomic(settings_path, render(seed))
        log(f"created from seed ({len(seed)} keys)")
        return 0

    try:
        current = load(settings_path)
    except (json.JSONDecodeError, ValueError) as exc:
        # Never "repair" a file we cannot parse: that is exactly how settings die.
        print(f"warning: {settings_path}: not parsed ({exc}); leaving untouched", file=sys.stderr)
        return 0

    merged = dict(current)
    added = [key for key in seed if key not in current]
    for key in added:
        merged[key] = seed[key]

    lost = [key for key in current if key not in merged]
    if lost:
        print(
            f"error: refusing to write {settings_path}: merge would drop {sorted(lost)}",
            file=sys.stderr,
        )
        return 1

    if not added:
        if not quiet:
            log("nothing to add")
        return 0

    backup = settings_path + BACKUP_SUFFIX
    if not os.path.exists(backup):
        write_atomic(backup, render(current))

    write_atomic(settings_path, render(merged))
    log(f"added {len(added)} seed key(s): {', '.join(sorted(added))}")
    return 0


def selftest() -> int:
    """Prove the contract: merge keeps keys, symlinks keep content, reruns are no-ops."""
    failures: list[str] = []
    with tempfile.TemporaryDirectory() as tmp:
        seed = os.path.join(tmp, "seed.json")
        target = os.path.join(tmp, "settings.json")

        def check(name: str, ok: bool, detail: str = "") -> None:
            if ok:
                print(f"  ok   {name}")
            else:
                failures.append(name)
                print(f"  FAIL {name} {detail}")

        with open(seed, "w", encoding="utf-8") as fh:
            json.dump({"editor.fontLigatures": True, "nix.serverPath": "nixd", "workbench.colorTheme": "Stylix"}, fh)

        # 1. user keys + app keys survive a merge
        with open(target, "w", encoding="utf-8") as fh:
            fh.write(
                "{\n  // comment survives parsing\n  \"editor.fontLigatures\": false,\n"
                "  \"kilo-code.new.agentWorkStyle\": \"skipped\",\n"
                "  \"terminal.integrated.commandsToSkipShell\": [\"a\"],\n}\n"
            )
        merge_file(target, seed, lambda _msg: None, quiet=True)
        got = load(target)
        check("existing key value not overwritten", got["editor.fontLigatures"] is False, str(got))
        check("app key survives", got.get("kilo-code.new.agentWorkStyle") == "skipped", str(got))
        check("list key survives", got.get("terminal.integrated.commandsToSkipShell") == ["a"])
        check("missing seed key added", got.get("nix.serverPath") == "nixd")
        check("seed only adds missing theme", got.get("workbench.colorTheme") == "Stylix")
        check("backup written", os.path.exists(target + BACKUP_SUFFIX))

        # 2. second run is a byte-identical no-op
        before = open(target, "rb").read()
        mtime = os.stat(target).st_mtime_ns
        merge_file(target, seed, lambda _msg: None, quiet=True)
        check("second run is a no-op", open(target, "rb").read() == before and os.stat(target).st_mtime_ns == mtime)

        # 3. a Home-Manager symlink is converted without losing the store content
        link_target = os.path.join(tmp, "store-settings.json")
        with open(link_target, "w", encoding="utf-8") as fh:
            json.dump({"workbench.colorTheme": "Stylix", "editor.fontFamily": "JetBrainsMono Nerd Font"}, fh)
        os.unlink(target)
        os.symlink(link_target, target)
        merge_file(target, seed, lambda _msg: None, quiet=True)
        check("symlink replaced by real file", not os.path.islink(target))
        got = load(target)
        check("store theme kept", got.get("workbench.colorTheme") == "Stylix")
        check("store font kept", got.get("editor.fontFamily") == "JetBrainsMono Nerd Font")
        check("seed key added through symlink", got.get("nix.serverPath") == "nixd")

        # 4. unparseable file is left alone, not rewritten
        broken = os.path.join(tmp, "broken.json")
        with open(broken, "w", encoding="utf-8") as fh:
            fh.write('{"a": 1,,}')
        merge_file(broken, seed, lambda _msg: None, quiet=True)
        check("unparseable file untouched", open(broken, encoding="utf-8").read() == '{"a": 1,,}')

        # 5. an app that is not installed gets no directory conjured up
        absent = os.path.join(tmp, "VSCodium", "User", "settings.json")
        rc = merge_file(absent, seed, lambda _msg: None, quiet=True)
        check("missing app dir skipped", rc == 0 and not os.path.exists(os.path.dirname(absent)))

    print("selftest: " + ("FAILED" if failures else "passed"))
    return 1 if failures else 0


def main(argv: list[str]) -> int:
    quiet = "--quiet" in argv
    args = [arg for arg in argv if not arg.startswith("--")]
    if "--selftest" in argv:
        return selftest()
    if len(args) != 2:
        print(USAGE, file=sys.stderr)
        return 2
    log = (lambda _msg: None) if quiet else (lambda msg: print(f"vscode settings: {msg}"))
    return merge_file(args[0], args[1], log, quiet=quiet)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
