# SPDX-License-Identifier: GPL-3.0-or-later
"""Every unit-frame provider finds its frame in the preview's high-resolution scenes and measures it.

dev/preview.py builds each scene's frames under the names the suite gives them (dev/preview_scenes.lua), runs the
addon over them, and `/dd geo` says which look it found and how big the portrait is (P). --late makes the suite's
frame appear only at PLAYER_ENTERING_WORLD, as EllesmereUI's and FlareUI's do."""

import re
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
PREVIEW = ROOT / "dev" / "preview.py"

# scene -> (look, P). flareui-modern has no portrait: P is the frame's height.
SCENES = {
    "blizzard-hd": ("blizzard", 60),
    "easyframes-hd": ("easyframes", 60),
    "ellesmere": ("ellesmere", 51.2),
    "ellesmere-blizzard": ("ellesmere-blizzard", 60),
    "ellesmere-classic": ("ellesmere-classic", 64),
    "flareui": ("flareui", 72),
    "flareui-modern": ("flareui-modern", 60),
    "daylight": ("daylight", 58.4),
    "enhanceqol": ("enhanceqol", 41.6),
}


def render(out, scene, *extra):
    cmd = [
        sys.executable,
        "-I",
        str(PREVIEW),
        "--school",
        "fire",
        "--times",
        "0.1",
        "--frame",
        scene,
        "--do",
        "0:geo",
        "--do",
        "0:layers",
        "--out",
        str(out),
        *extra,
    ]
    run = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", check=False)
    assert run.returncode == 0, run.stdout + run.stderr
    assert "LUA ERROR" not in run.stdout + run.stderr, run.stdout + run.stderr
    lines = [ln.split("addon print: ", 1)[1] for ln in run.stdout.splitlines() if "addon print" in ln]
    geo = next(ln for ln in lines if ", P " in ln)
    return geo.removeprefix("Dynamic Damage: ")


def parse(geo):
    m = re.match(r"([\w-]+), P ([\d.]+),", geo)
    assert m, geo
    return m.group(1), float(m.group(2))


@pytest.mark.parametrize("scene", SCENES)
def test_scene_is_detected_and_measured(tmp_path, scene):
    look, size = parse(render(tmp_path, scene))
    want_look, want_size = SCENES[scene]
    assert look == want_look
    assert abs(size - want_size) <= 0.2, (size, want_size)


@pytest.mark.parametrize("scene", ["ellesmere", "flareui"])
def test_late_suite_frame_is_found_after_world_entry(tmp_path, scene):
    look, size = parse(render(tmp_path, scene, "--late"))
    want_look, want_size = SCENES[scene]
    assert look == want_look
    assert abs(size - want_size) <= 0.2, (size, want_size)
