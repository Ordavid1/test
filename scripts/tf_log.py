#!/usr/bin/env python3
"""Show what is safe to show from `terraform plan -json` or `terraform apply -json`.

    terraform plan -json ... > log.jsonl; python3 scripts/tf_log.py log.jsonl

Terraform's own output quotes attribute values, and the run log is readable by anyone while the repository is
public. So only addresses, actions and the first words of an error are printed. For the full text, run the same
command on your own machine.
"""

from __future__ import annotations

import json
import re
import sys

_CUT = re.compile(r"[:`\"'(\[{]")
_STATUS = re.compile(r"\b(?:Error |googleapi: Error |status code:? ?)([45]\d\d)\b")


def describe(line: str):
    """One safe line for one line of Terraform's output, or None."""
    try:
        event = json.loads(line)
        kind = event.get("type")
        if kind in ("apply_complete", "apply_errored"):
            hook = event["hook"]
            word = "done" if kind == "apply_complete" else "FAILED"
            return f"{word} {hook['action']} {hook['resource']['addr']}"
        if kind == "diagnostic" and event["diagnostic"].get("severity") == "error":
            diagnostic = event["diagnostic"]
            summary = str(diagnostic.get("summary", ""))
            text = "error: " + _CUT.split(summary)[0].strip()
            status = _STATUS.search(summary + " " + str(diagnostic.get("detail", "")))
            if status:
                text += f" (HTTP {status.group(1)})"
            if diagnostic.get("address"):
                text += f" at {diagnostic['address']}"
            where = diagnostic.get("range")
            if where:
                text += f" [{where['filename']}:{where['start']['line']}]"
            return text
    except (ValueError, KeyError, TypeError, AttributeError):
        return None
    return None


def main(argv=None) -> int:
    paths = sys.argv[1:] if argv is None else argv
    with open(paths[0], encoding="utf-8", errors="replace") as handle:
        for line in handle:
            text = describe(line)
            if text:
                print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
