#!/usr/bin/env python3
"""Fetch one scanner at the exact version and checksum recorded in tools.lock.json.

    python3 .github/tb/fetch_tool.py gitleaks            download, verify, unpack into ./.tb-tools/
    python3 .github/tb/fetch_tool.py --version-of osv-scanner

Standard library only. The download is refused unless it comes from the project's GitHub releases and its
SHA-256 matches the lock, so a replaced or tampered release cannot run in the pipeline.
"""

from __future__ import annotations

import argparse
import hashlib
import hmac
import io
import json
import os
import sys
import tarfile
import urllib.request
from pathlib import Path
from typing import Callable, Optional

MAX_BYTES = 300 * 1024 * 1024
ALLOWED_PREFIX = "https://github.com/"


class Refused(Exception):
    """The scanner cannot be trusted or the lock is incomplete."""


def load_lock(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))["tools"]


def version_of(tools: dict, name: str) -> str:
    entry = tools.get(name)
    if not entry or not entry.get("version"):
        raise Refused(f"{name}: no version recorded in the scanner lock. Record it in tools.lock.json and commit.")
    return str(entry["version"])


def _download(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=120) as response:  # noqa: S310 - the prefix is checked by the caller
        data = response.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES:
        raise Refused("The download is larger than any scanner should be.")
    return data


def fetch(tools: dict, name: str, dest: Path, download: Callable[[str], bytes] = _download) -> Path:
    """Download, verify and place one scanner. Returns the path of the program."""
    version_of(tools, name)
    entry = tools[name]
    url, expected = str(entry.get("url") or ""), str(entry.get("sha256") or "").lower()
    if not url.startswith(ALLOWED_PREFIX):
        raise Refused(f"{name}: the download address must be on {ALLOWED_PREFIX}")
    if len(expected) != 64:
        raise Refused(f"{name}: no checksum recorded in the scanner lock.")

    data = download(url)
    actual = hashlib.sha256(data).hexdigest()
    if not hmac.compare_digest(actual, expected):
        raise Refused(f"{name}: checksum mismatch. Expected {expected}, got {actual}. The download was not used.")

    binary = entry.get("binary") or name
    if entry.get("archive") == "tar.gz":
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
            member = next((m for m in archive.getmembers() if m.isfile() and Path(m.name).name == binary), None)
            if member is None:
                raise Refused(f"{name}: the archive does not contain `{binary}`.")
            # Only this one file is read out, and it is written under our own name, so nothing in the archive
            # can choose where it lands.
            program = archive.extractfile(member).read()
    else:
        program = data

    dest.mkdir(parents=True, exist_ok=True)
    target = dest / binary
    target.write_bytes(program)
    os.chmod(target, 0o755)
    return target


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(prog="fetch_tool.py")
    parser.add_argument("name", nargs="?")
    parser.add_argument("--version-of")
    parser.add_argument("--lock", default=str(Path(__file__).resolve().with_name("tools.lock.json")))
    parser.add_argument("--dest", default=".tb-tools")
    args = parser.parse_args(argv)
    try:
        tools = load_lock(Path(args.lock))
        if args.version_of:
            print(version_of(tools, args.version_of))
            return 0
        if not args.name:
            parser.error("name a scanner, or use --version-of")
        target = fetch(tools, args.name, Path(args.dest))
        print(f"{args.name} {tools[args.name]['version']}: checksum matches, placed at {target}")
        return 0
    except (Refused, OSError, ValueError, KeyError) as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
