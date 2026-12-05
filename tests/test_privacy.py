# SPDX-License-Identifier: GPL-3.0-or-later
"""Nothing private in a tracked file: no local drive paths, and none of the words listed in the untracked
.git/info/private-words (one per line). The list lives outside the repo on purpose: a test that spelled the words
out, even in pieces, would publish them."""

import re
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
WORDS = ROOT / ".git" / "info" / "private-words"
PUBLISHER = "Talotan"
# a drive letter, then a slash; the lookbehind keeps "https://" out
DRIVE_PATH = re.compile(r"(?<![A-Za-z])[A-Za-z]:[\\/]")


def git(*args):
    return subprocess.run(
        ["git", "-C", str(ROOT), *args], capture_output=True, text=True, encoding="utf-8", check=False
    ).stdout


def tracked():
    files = [name for name in git("ls-files", "-z").split("\0") if name]
    assert files, "git lists no tracked files"
    return [(name, (ROOT / name).read_bytes()) for name in files if (ROOT / name).is_file()]


def test_no_drive_paths():
    hits = []
    for name, data in tracked():
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError:
            continue  # binary media: random bytes would match
        hits += [f"{name}:{n}" for n, line in enumerate(text.splitlines(), 1) if DRIVE_PATH.search(line)]
    assert not hits, f"local drive paths in: {hits}"


def test_no_private_words():
    if not WORDS.is_file():
        # only the publishing checkout has the list; there it must not silently go missing
        if git("config", "user.name").strip() == PUBLISHER:
            pytest.fail(f"missing {WORDS.relative_to(ROOT).as_posix()}: the private-word check can't run")
        pytest.skip("no private word list in this checkout")
    words = [w.strip().lower().encode() for w in WORDS.read_text(encoding="utf-8").splitlines() if w.strip()]
    assert words, "the private word list is empty"
    # names, contents (media too: metadata) and commit messages and authors
    blobs = [(name, name.encode() + b"\n" + data) for name, data in tracked()]
    blobs.append(("git log", git("log", "--all", "--format=%an %ae %cn %ce %B").encode()))
    hits = [name for name, data in blobs for w in words if w in data.lower()]
    assert not hits, f"private words in: {sorted(set(hits))}"
