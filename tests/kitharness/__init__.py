# SPDX-License-Identifier: GPL-3.0-or-later
"""forever-kit test harness: load a WoW Forever addon in real Lua 5.1 (lupa) over a strict WoW stub.

Vendored into each addon as ``tests/kitharness/`` by ``kit.py sync``; don't edit the copy, edit the kit.

    from kitharness import Addon, standard

    def test_loads_clean():
        standard.assert_loads_clean(Addon.from_root(ROOT))
"""

from __future__ import annotations

import os
import re
import subprocess
from collections.abc import Iterable
from pathlib import Path
from typing import Any

import lupa.lua51 as lupa_rt
from lupa.lua51 import LuaError

HERE = Path(__file__).resolve().parent
WOWSTUB = HERE / "wowstub.lua"
SECRET = HERE / "secret.lua"
LIBRARY_GLOBALS = re.compile(r"^LibDBIcon10_")
XML_TEMPLATE = re.compile(r'<Frame\s+name="([^"]+)"[^>]*virtual="true"')

__all__ = ["Addon", "LuaError", "find_toc", "parse_toc", "standard"]


def find_toc(root: Path) -> Path:
    """The addon's .toc: <FolderName>.toc, else the only .toc in the folder."""
    named = root / f"{root.name}.toc"
    if named.exists():
        return named
    tocs = sorted(root.glob("*.toc"))
    if len(tocs) != 1:
        raise FileNotFoundError(f"expected one .toc in {root}, found {len(tocs)}")
    return tocs[0]


def parse_toc(toc: Path, include_dev: bool = False) -> tuple[dict[str, str], list[str]]:
    """(headers, files): `## Key: value` headers and the file list in load order.

    Files inside a `#@do-not-package@` block are dev-only and skipped unless include_dev. A trailing
    `[AllowLoadGameType ...]` condition is stripped. Paths use forward slashes.
    """
    headers: dict[str, str] = {}
    files: list[str] = []
    dev = False
    for raw in toc.read_text(encoding="utf-8-sig").splitlines():
        line = raw.strip()
        if line.startswith("## "):
            key, _, value = line[3:].partition(":")
            headers[key.strip()] = value.strip()
        elif line == "#@do-not-package@":
            dev = True
        elif line == "#@end-do-not-package@":
            dev = False
        elif line and not line.startswith("#") and (include_dev or not dev):
            line = re.sub(r"\s*\[[^\]]*\]\s*$", "", line)
            files.append(line.replace("\\", "/"))
    return headers, files


def _private_words() -> list[str]:
    """Words that must never appear in a public repo. They live outside every repo (env var or a user file)."""
    words = [w.strip() for w in os.environ.get("FOREVER_KIT_PRIVATE_WORDS", "").split(",") if w.strip()]
    path = Path.home() / ".config" / "forever-kit" / "private-words.txt"
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line and not line.startswith("#"):
                words.append(line)
    return words


class Addon:
    """One addon loaded in a fresh Lua runtime over the stub.

    files: explicit Lua file list relative to root (default: the .toc's Lua files minus Libs/ and XML).
    layers: extra Lua stub files (paths), run after the stub and before the addon, as chunk(addonName, ns).
    """

    def __init__(
        self,
        root: Path | str,
        *,
        name: str | None = None,
        files: Iterable[str] | None = None,
        layers: Iterable[Path | str] = (),
        include_dev: bool = False,
    ):
        self.root = Path(root).resolve()
        toc = None
        toc_files: list[str] = []
        if files is None:
            toc = find_toc(self.root)
            self.headers, toc_files = parse_toc(toc, include_dev)
            files = [f for f in toc_files if f.endswith(".lua") and not f.startswith("Libs/")]
        else:
            try:
                toc = find_toc(self.root)
                self.headers, toc_files = parse_toc(toc)
            except FileNotFoundError:
                self.headers = {}
        self.name = name or (toc.stem if toc else self.root.name)
        self.files = list(files)
        self.lua: Any = lupa_rt.LuaRuntime(unpack_returned_tuples=True)
        self.G: Any = self.lua.globals()
        self._loader: Any = self.lua.eval(
            "function(src, name) local fn, err = loadstring(src, name) return fn, err end"
        )
        self.chunk(WOWSTUB)(str(SECRET).replace("\\", "/"))
        self.STUB: Any = self.G.STUB
        self.STUB.addons[self.name] = self.lua.table_from({"headers": self.headers, "loaded": False}, recursive=True)
        # The harness never runs XML, but it knows which virtual templates the addon's XML defines, so a frame made
        # from a kit template only works under the exact name the addon's own Kit/Templates.xml gives it.
        for rel in toc_files:
            if rel.endswith(".xml") and (self.root / rel).exists():
                for tname in XML_TEMPLATE.findall((self.root / rel).read_text(encoding="utf-8")):
                    self.STUB.xmlTemplates[tname] = True
        self.ns = self.lua.table()
        for layer in layers:
            self.chunk(Path(layer))(self.name, self.ns)
        self._baseline = set(self._global_names())
        self._slash_baseline = set(self._keys(self.G.SlashCmdList))
        self.loaded = False

    # -- loading -----------------------------------------------------------------------------------------------------

    def chunk(self, path: Path, chunkname: str | None = None):
        """Compile a Lua file (raises with the compiler message on a syntax error)."""
        path = Path(path)
        src = path.read_text(encoding="utf-8")
        fn, err = self._loader(src, "@" + (chunkname or path.name))
        if fn is None:
            raise SyntaxError(err)
        return fn

    def load(self) -> Addon:
        """Run every addon file in order as chunk(addonName, ns), as the client does."""
        for rel in self.files:
            self.chunk(self.root / rel, rel)(self.name, self.ns)
        self.loaded = True
        return self

    def login(self, saved: dict[str, Any] | None = None) -> Addon:
        """Load (if needed), set SavedVariables globals, then fire ADDON_LOADED, PLAYER_LOGIN, PLAYER_ENTERING_WORLD."""
        if not self.loaded:
            self.load()
        for key, value in (saved or {}).items():
            self.G[key] = self.to_lua(value)
        self.STUB.addons[self.name].loaded = True
        self.fire("ADDON_LOADED", self.name)
        self.fire("PLAYER_LOGIN")
        self.fire("PLAYER_ENTERING_WORLD", True, False)
        return self

    # -- driving -----------------------------------------------------------------------------------------------------

    def fire(self, event: str, *args):
        self.STUB.fire(event, *args)

    def advance(self, seconds: float):
        self.STUB.advance(seconds)

    def tick(self, dt: float = 1 / 60, frames: int = 1):
        self.STUB.tick(dt, frames)

    def run(self, code: str):
        """Execute Lua with `ns` and `ADDON` in scope; returns what the code returns."""
        fn = self.lua.eval(f"function(ADDON, ns) {code}\nend")
        return fn(self.name, self.ns)

    def secret(self, value):
        return self.STUB.secret(value)

    def slash(self, line: str, command: str | None = None):
        """Call the slash handler as the game does: with the text after the command (`slash("status")` = `/name status`).

        command = the SlashCmdList key (default: kit.id upper-cased).
        """
        key = command or re.sub(r"[^A-Za-z0-9_]", "", self.name).upper()  # kit.id upper-cased
        handler = self.G.SlashCmdList[key]
        if handler is None:
            raise KeyError(f"SlashCmdList.{key} is not registered")
        handler(line)

    # -- reading -----------------------------------------------------------------------------------------------------

    @property
    def chat(self) -> list[str]:
        return self.list(self.STUB.chat)

    @property
    def errors(self) -> list[str]:
        return self.list(self.STUB.errors)

    @property
    def taint(self) -> list[str]:
        return self.list(self.STUB.taint)

    @property
    def saved_variable_names(self) -> list[str]:
        names = []
        for key in ("SavedVariables", "SavedVariablesPerCharacter"):
            names += [n.strip() for n in self.headers.get(key, "").split(",") if n.strip()]
        return names

    def new_globals(self) -> set[str]:
        """Globals written since the stub loaded, plus `SlashCmdList.KEY` for new slash handlers."""
        out = {n for n in self._global_names() if n not in self._baseline}
        out |= {f"SlashCmdList.{k}" for k in self._keys(self.G.SlashCmdList) if k not in self._slash_baseline}
        return out

    def on_update_count(self) -> int:
        return int(self.STUB.onUpdateCount())

    def registered_events(self) -> dict[str, int]:
        return dict(self.STUB.registeredEvents().items())

    def pending_timers(self) -> int:
        return int(self.STUB.pendingTimers())

    # -- conversion --------------------------------------------------------------------------------------------------

    def to_lua(self, value):
        if isinstance(value, (dict, list, tuple)):
            return self.lua.table_from(value, recursive=True)
        return value

    def to_py(self, value) -> Any:
        """Lua table -> dict (or list when it is a 1..n array); other values unchanged."""
        if self.lua.eval("type")(value) != "table" or self.STUB.isSecret(value):
            return value
        d = {k: self.to_py(v) for k, v in value.items()}
        if d and all(isinstance(k, int) for k in d) and sorted(d) == list(range(1, len(d) + 1)):
            return [d[i] for i in range(1, len(d) + 1)]
        return d

    def list(self, t) -> list:
        return [t[i] for i in range(1, len(t) + 1)] if t is not None else []

    def _global_names(self):
        return [k for k in self._keys(self.G) if isinstance(k, str)]

    @staticmethod
    def _keys(t):
        return list(t.keys()) if t is not None else []

    @classmethod
    def from_root(cls, root: Path | str, **kw) -> Addon:
        return cls(root, **kw)


class standard:
    """The standard tests every addon runs (the generated tests/test_kit_standard.py calls them)."""

    @staticmethod
    def declared_globals(root: Path | str) -> set[str]:
        """The `globals = { ... }` names in the addon's .luacheckrc: the only globals it may write."""
        text = (Path(root) / ".luacheckrc").read_text(encoding="utf-8")
        m = re.search(r"^globals\s*=\s*\{(.*?)^\}", text, re.DOTALL | re.MULTILINE)
        if not m:
            return set()
        return set(re.findall(r'"([A-Za-z_][\w.]*)"', m.group(1)))

    @staticmethod
    def assert_loads_clean(addon: Addon, saved: dict | None = None):
        addon.login(saved)
        assert addon.errors == [], f"errors during load/login: {addon.errors}"
        assert addon.taint == [], f"taint during load/login: {addon.taint}"

    @staticmethod
    def assert_no_stray_globals(addon: Addon, allowed: Iterable[str] | None = None):
        if not addon.loaded:
            addon.login()
        allowed = set(allowed if allowed is not None else standard.declared_globals(addon.root))
        # Names the vendored libraries create themselves (LibDBIcon's minimap button frame).
        stray = {n for n in addon.new_globals() - allowed if not LIBRARY_GLOBALS.match(n)}
        assert not stray, f"globals written but not declared in .luacheckrc: {sorted(stray)}"

    @staticmethod
    def assert_nothing_at_rest(addon: Addon, allowed_events: Iterable[str] = (), allowed_timers: int = 0):
        """After login and a few idle seconds: no OnUpdate, at most `allowed_timers` pending timers or tickers (one a
        default option keeps by design), only the allowed events."""
        if not addon.loaded:
            addon.login()
        addon.advance(5)
        assert addon.on_update_count() == 0, "a frame keeps an OnUpdate script at rest"
        timers = addon.pending_timers()
        assert timers <= allowed_timers, (
            f"{timers} timer(s) or ticker(s) still pending at rest (allowed {allowed_timers})"
        )
        extra = set(addon.registered_events()) - set(allowed_events)
        assert not extra, f"events registered at rest but not allowed: {sorted(extra)}"

    @staticmethod
    def privacy_findings(root: Path | str, words: Iterable[str] | None = None) -> list[str]:
        """Tracked files that contain an email (other than a GitHub noreply), a local user path or a private word,
        and tracked personal files: Claude's local layer (`CLAUDE.local.md`, anything in `.claude/`) and session notes
        (`HANDOFF*.md`, `SPEC.md`), which live in the private notes. A CLAUDE.md may be public, as contributor docs
        (Anthropic's advice: project standards, not personal preferences); its text gets the same scan.

        Private words come from FOREVER_KIT_PRIVATE_WORDS (comma separated) or ~/.config/forever-kit/private-words.txt,
        never from a repo. Without them (CI) only the generic patterns run.
        """
        root = Path(root)
        words = list(words) if words is not None else _private_words()
        listed = subprocess.run(
            ["git", "-C", str(root), "ls-files", "-z"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            check=False,
        )
        if listed.returncode == 0:
            files = listed.stdout.split("\0")
        else:  # not a git repo yet (a fresh scaffold): every file outside dot folders and caches
            skip = {".git", ".venv", "__pycache__", ".pytest_cache", ".ruff_cache", "dist"}
            files = [
                p.relative_to(root).as_posix()
                for p in root.rglob("*")
                if p.is_file() and not skip.intersection(p.relative_to(root).parts)
            ]
        email = re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)*\.[A-Za-z]{2,}\b")  # a letter TLD: not `action@v1.2.3`
        # Built from pieces so this file never matches its own pattern.
        local_path = re.compile(r"(?i)\b[a-z]:[\\/](users|development|software)\b|/c" r"/users/|/home/\w+/")
        word_res = [re.compile(r"(?i)\b" + re.escape(w) + r"\b") for w in words]
        personal = re.compile(r"(?i)(^|/)(CLAUDE\.local\.md|HANDOFF[^/]*\.md|SPEC\.md)$|(^|/)\.claude/")
        out = []
        for rel in filter(None, files):
            if personal.search(rel):
                out.append(f"{rel}: personal file (keep it untracked or in the private notes)")
            path = root / rel
            try:
                text = path.read_text(encoding="utf-8")
            except (UnicodeDecodeError, FileNotFoundError, IsADirectoryError):
                continue
            for n, line in enumerate(text.splitlines(), 1):
                for m in email.finditer(line):
                    if not m.group(0).endswith("users.noreply.github.com") and not m.group(0).startswith("noreply@"):
                        out.append(f"{rel}:{n}: email {m.group(0)}")
                if local_path.search(line):
                    out.append(f"{rel}:{n}: local path")
                for w in word_res:
                    if w.search(line):
                        out.append(f"{rel}:{n}: private word")
        return out

    @staticmethod
    def sv_upgrade(addon: Addon, old: dict, sv: str | None = None) -> Any:
        """Log in with an older SavedVariables table and return the upgraded one (golden-upgrade tests)."""
        sv = sv or addon.saved_variable_names[0]
        addon.login({sv: old})
        return addon.to_py(addon.G[sv])
