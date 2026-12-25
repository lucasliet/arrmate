#!/usr/bin/env python3
"""Verify absence (or presence, for positive controls) of the agent sentinel.

Checks release artifacts for the UTF-8 sentinel string `arrmate-agent-v1`:
- Android APKs: scans every `lib/*/libapp.so` entry inside each APK archive.
- Native binaries / JS bundles: scans the target file bytes directly.
"""

from __future__ import annotations

import argparse
import glob
import sys
import zipfile
from pathlib import Path

SENTINEL = b"arrmate-agent-v1"


def scan_file(path: Path) -> bool:
    """Return True if SENTINEL appears in [path]."""
    data = path.read_bytes()
    return SENTINEL in data


def scan_apk(apk_path: Path) -> tuple[bool, list[str]]:
    """Scan all `lib/*/libapp.so` entries inside [apk_path]."""
    matches: list[str] = []
    scanned = 0
    with zipfile.ZipFile(apk_path, "r") as archive:
        for member in archive.namelist():
            if member.startswith("lib/") and member.endswith("/libapp.so"):
                scanned += 1
                if SENTINEL in archive.read(member):
                    matches.append(f"{apk_path}:{member}")
    if scanned == 0:
        raise RuntimeError(f"No lib/*/libapp.so found inside {apk_path}")
    return bool(matches), matches


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mode",
        choices=("reject", "require"),
        default="reject",
        help="'reject' fails if sentinel is present; 'require' fails if absent.",
    )
    parser.add_argument(
        "--apk",
        action="store_true",
        help="Treat paths as Android APK archives and inspect lib/*/libapp.so.",
    )
    parser.add_argument(
        "paths",
        nargs="+",
        help="File paths or glob patterns to inspect.",
    )
    args = parser.parse_args()

    resolved: list[Path] = []
    for raw in args.paths:
        expanded = sorted(glob.glob(raw))
        if expanded:
            resolved.extend(Path(item) for item in expanded)
        else:
            resolved.append(Path(raw))

    if not resolved:
        print("::error::No target files provided for agent sentinel check.", file=sys.stderr)
        return 1

    hits: list[str] = []
    for target in resolved:
        if not target.is_file():
            print(f"::error::Missing artifact for agent sentinel check: {target}", file=sys.stderr)
            return 1
        if args.apk:
            found, matched_entries = scan_apk(target)
            if found:
                hits.extend(matched_entries)
        else:
            if scan_file(target):
                hits.append(str(target))

    if args.mode == "reject":
        if hits:
            print(
                f"::error::Agent API sentinel ({SENTINEL.decode()}) leaked into "
                f"release artifact(s): {', '.join(hits)}",
                file=sys.stderr,
            )
            return 1
        print(
            f"OK: Agent API sentinel absent from {len(resolved)} release "
            f"artifact(s)."
        )
        return 0

    if not hits:
        print(
            f"::error::Positive control failed: expected agent sentinel "
            f"({SENTINEL.decode()}) in {', '.join(str(p) for p in resolved)}, "
            f"but it was not found.",
            file=sys.stderr,
        )
        return 1
    print(
        f"OK: Positive control verified agent sentinel in {', '.join(hits)}."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
