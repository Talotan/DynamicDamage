# SPDX-License-Identifier: GPL-3.0-or-later
"""Runs smoke.py (the whole addon over a stubbed WoW API) per player frame and client, each in its own process."""

import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent


@pytest.mark.parametrize(
    "flags",
    [[], ["--easyframes"], ["--easyframes", "--no-template"], ["--bare"]],
    ids=["blizzard", "easyframes", "no-template", "bare"],
)
def test_smoke(flags):
    cmd = [sys.executable, "-I", str(ROOT / "tests" / "smoke.py"), str(ROOT), *flags]
    run = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    assert run.returncode == 0, run.stdout + run.stderr
