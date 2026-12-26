#!/usr/bin/env python3
"""Discard generated SwiftPM state only when its binary artifact paths are stale."""

import json
from pathlib import Path
import sys


def reset_stale_state(state_path: Path) -> bool:
    if not state_path.exists():
        return False
    try:
        state = json.loads(state_path.read_text())
        artifacts = state["object"]["artifacts"]
        stale = any(not Path(artifact["path"]).exists() for artifact in artifacts)
    except (OSError, ValueError, KeyError, TypeError):
        stale = True
    if stale:
        state_path.unlink()
    return stale


if __name__ == "__main__":
    state_path = Path(sys.argv[1])
    if reset_stale_state(state_path):
        print(f"[swiftpm-state] Removed stale generated state: {state_path}")
    else:
        print(f"[swiftpm-state] Existing artifact paths are valid: {state_path}")
