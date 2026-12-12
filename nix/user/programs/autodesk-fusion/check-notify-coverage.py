#!/usr/bin/env python3
"""Static gate: every error path in the Fusion launcher must notify the user.

A desktop entry runs with Terminal=false, so `echo "error: ..." >&2` is
invisible: the user clicks the icon, nothing happens and nothing is explained.
Each error line therefore has to be paired with a fusion_notify_error call.

Usage: check-notify-coverage.py <rendered-launcher>
Exits 1 (and fails the build) when a notify call or the helper itself is
missing, prints an "ok: N error paths" summary to stdout otherwise.
"""
import re
import sys
import pathlib

ERROR_MARK = 'echo "error:'
HELPER = "fusion_notify_error"
WINDOW = 3  # the call may sit on the same line or the next two


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print("usage: check-notify-coverage.py <rendered-launcher>", file=sys.stderr)
        return 2

    path = pathlib.Path(argv[1])
    lines = path.read_text().splitlines()

    if not any(f"{HELPER}()" in line for line in lines):
        print(f"guard: helper {HELPER}() is not defined in {path}", file=sys.stderr)
        return 1

    sites = 0
    missing = []
    for index, line in enumerate(lines):
        if ERROR_MARK not in line:
            continue
        sites += 1
        window = "\n".join(lines[index : index + WINDOW])
        if HELPER not in window:
            missing.append((index + 1, line.strip()))

    if missing:
        print("guard: these error paths never notify the desktop user:", file=sys.stderr)
        for number, text in missing:
            print(f"  {path}:{number}: {text}", file=sys.stderr)
        print(f"guard: add `{HELPER} \"...\"` next to the echo", file=sys.stderr)
        return 1

    print(f"ok: {sites} error paths, every one of them notifies")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
