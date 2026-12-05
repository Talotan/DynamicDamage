# SPDX-License-Identifier: GPL-3.0-or-later
"""The 200% bug: PlayerFrame at another scale (Edit Mode's frame size) must render exactly as at 100%.

The preview stub keeps the frame's art where it is on screen and only changes what its regions report (WoW answers
GetLeft/GetWidth in a region's own scale), so any mixing of unconverted numbers shows up as a different image.
Before Frames.lua the 2x render put the bar at 0.20-0.62 P instead of 0.45-0.70, as the in-game probe did."""

import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
PREVIEW = ROOT / "dev" / "preview.py"


def render(out, frame, scale, *extra):
    cmd = [
        sys.executable,
        "-I",
        str(PREVIEW),
        "--school",
        "fire,frost",
        "--times",
        "0.15,0.8",
        "--bg",
        "wood",
        "--frame",
        frame,
        "--frame-scale",
        str(scale),
        "--out",
        str(out),
        *extra,
    ]
    run = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", check=False)
    assert run.returncode == 0, run.stdout + run.stderr
    return run.stdout


@pytest.mark.parametrize("frame", ["blizzard", "easyframes"])
@pytest.mark.parametrize("scale", [2, 0.6])
def test_scaled_frame_renders_the_same(tmp_path, frame, scale):
    render(tmp_path / "one", frame, 1)
    render(tmp_path / "k", frame, scale)
    pngs = sorted(p.name for p in (tmp_path / "one").glob("*_wood_*.png"))
    assert len(pngs) == 4
    for name in pngs:
        assert (tmp_path / "one" / name).read_bytes() == (tmp_path / "k" / name).read_bytes(), name


@pytest.mark.parametrize("frame", ["blizzard", "easyframes"])
def test_scaled_frame_measures_the_same(tmp_path, frame):
    def geo(scale):
        out = render(tmp_path / str(scale), frame, scale, "--do", "0:geo")
        return [line for line in out.splitlines() if "addon print" in line]

    one = geo(1)
    assert one and "not laid out" not in one[0]
    assert geo(2) == one
