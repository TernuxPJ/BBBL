#!/usr/bin/env python3
"""Automated Git commit & push script for BBBL v1.0.33 Full Audit & Media Pipeline Release."""

import subprocess
import sys

GIT_USER_NAME = "oryvexofficial"
GIT_USER_EMAIL = "oryvex_official@proton.me"
COMMIT_MESSAGE = (
    "release(v1.0.33): full audit, tray read-receipt fix, native PFP/font notifications, "
    "full-FPS optimization, and chunked voice/image/file transfer with live progress"
)


def run(cmd: list[str], check: bool = True) -> int:
    print(f"> {' '.join(cmd)}")
    res = subprocess.run(cmd)
    if check and res.returncode != 0:
        sys.exit(res.returncode)
    return res.returncode


def main() -> None:
    run(["git", "config", "user.name", GIT_USER_NAME])
    run(["git", "config", "user.email", GIT_USER_EMAIL])
    run(["git", "add", "-A"])

    status = subprocess.run(["git", "status", "--porcelain"], capture_output=True, text=True)
    if not status.stdout.strip():
        print("Working tree is clean — nothing to commit.")
    else:
        run(["git", "commit", "-m", COMMIT_MESSAGE])

    branch = subprocess.run(
        ["git", "rev-parse", "--abbrev-ref", "HEAD"],
        capture_output=True,
        text=True,
    ).stdout.strip() or "main"

    run(["git", "push", "origin", branch])
    print(f"Successfully pushed BBBL v1.0.33 to origin/{branch}.")


if __name__ == "__main__":
    main()
