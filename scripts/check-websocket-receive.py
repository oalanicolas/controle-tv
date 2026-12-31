#!/usr/bin/env python3
"""Fail when a WebSocket wait races URLSessionWebSocketTask.receive() against a timer.

receive() ignores Swift task cancellation. Wrapping it in withTimeout /
withThrowingTaskGroup never returns when the TV stays silent. That pattern
was copied into WidgetCommandRunner and StreamingAppLauncher, then leftover
in LG discovery.

Short-lived sockets must go through OneShotTVSocket, which pumps messages
and lets callers wait on a deadline. The long-lived controllers may keep
their own receive loops.

Re-run: python3 scripts/check-websocket-receive.py
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ALLOWED_RECEIVE = {
    Path("ControleTVShared/OneShotTVSocket.swift"),
    Path("ControleTV/Networking/SamsungTVController.swift"),
    Path("ControleTV/Networking/LGTVController.swift"),
}

RECEIVE = re.compile(r"\.receive\s*\(")
RACE = re.compile(r"\bwithTimeout\b|\bwithThrowingTaskGroup\b|\bwithTaskGroup\b")


def swift_files(root: Path) -> list[Path]:
    files: list[Path] = []
    for folder in ("ControleTV", "ControleTVShared", "ControleTVWidget"):
        base = root / folder
        if base.is_dir():
            files.extend(sorted(base.rglob("*.swift")))
    return files


def check(root: Path) -> list[str]:
    errors: list[str] = []
    for path in swift_files(root):
        relative = path.relative_to(root)
        text = path.read_text()
        if RECEIVE.search(text) and relative not in ALLOWED_RECEIVE:
            errors.append(
                f"{relative} calls URLSessionWebSocketTask.receive() directly. "
                "Use OneShotTVSocket so a silent TV cannot ignore the timeout."
            )
        if RECEIVE.search(text) and re.search(r"\bwithTimeout\b|\bwithThrowingTaskGroup\b", text):
            errors.append(
                f"{relative} races receive() against withTimeout or withThrowingTaskGroup. "
                "receive() ignores cancellation; wait through OneShotTVSocket instead."
            )
        if re.search(r"\bfunc withTimeout\b", text):
            errors.append(
                f"{relative} defines withTimeout. "
                "Do not race receive() against a timer; use OneShotTVSocket.wait."
            )
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    errors = check(args.root.resolve())
    if errors:
        print("WebSocket receive() timeout race:", file=sys.stderr)
        for error in errors:
            print(f"- {error}", file=sys.stderr)
        return 1
    print("WebSocket receive() calls use a cancellable wait")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
