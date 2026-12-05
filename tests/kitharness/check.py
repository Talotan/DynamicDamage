# SPDX-License-Identifier: GPL-3.0-or-later
"""The kit's structural rules for an addon, runnable without the kit repo (CI uses the vendored copy).

    from kitharness.check import check
    errors = [f for f in check(ROOT) if f.level == "error"]

`tools/kit.py check` runs the same rules with the kit repo at hand, which adds a staleness report.
"""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass
from pathlib import Path

MANIFEST = "kit.json"
INTERFACE = "16001"
MODULES = ["Kit", "Safe", "Log", "Secret", "Events", "Driver", "DB", "Slash", "Window", "Status", "UI", "Minimap"]

# What each tier vendors. T0 micro: no kit Lua at all. T1 personal with options. T2 published.
TIERS = {
    0: {"modules": [], "xml": False, "libs": False, "ci": False},
    1: {"modules": MODULES, "xml": True, "libs": False, "ci": False},
    2: {"modules": MODULES, "xml": True, "libs": True, "ci": True},
}
LIB_FILES = [
    "Libs/LibStub/LibStub.lua",
    "Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua",
    "Libs/LibDataBroker-1.1/LibDataBroker-1.1.lua",
    "Libs/LibDBIcon-1.0/LibDBIcon-1.0.lua",
]
HARNESS_FILES = ["__init__.py", "check.py", "secret.lua", "wowstub.lua"]
BASE_HEADERS = ["Interface", "Title", "Notes", "Author", "Version", "Category", "X-License"]


@dataclass(frozen=True)
class Finding:
    level: str  # "error" | "warning"
    message: str

    def __str__(self) -> str:
        return f"{self.level}: {self.message}"


def digest(data: bytes) -> str:
    """sha256 of the content with line endings normalised to LF (git may check files out as CRLF)."""
    return hashlib.sha256(data.replace(b"\r\n", b"\n")).hexdigest()


def file_digest(path: Path) -> str:
    return digest(path.read_bytes())


def vendored_paths(tier: int, modules: list[str] | None = None) -> list[str]:
    """Addon-relative paths the kit owns for this tier (hash-checked)."""
    spec = TIERS[tier]
    mods = spec["modules"] if modules is None else modules
    out = [f"Kit/{m}.lua" for m in mods]
    if spec["xml"] and mods:
        out.append("Kit/Templates.xml")
    if spec["libs"]:
        out += LIB_FILES + ["Libs/README.md"]
    out += [f"tests/kitharness/{f}" for f in HARNESS_FILES]
    out += [".luacheck/forever.lua", "stylua.toml", ".styluaignore"]
    if spec["ci"]:
        out.append(".github/workflows/ci.yml")
    return out


def toc_lines(toc: Path) -> tuple[dict[str, str], list[str]]:
    headers: dict[str, str] = {}
    files: list[str] = []
    for raw in toc.read_text(encoding="utf-8-sig").splitlines():
        line = raw.strip()
        if line.startswith("## "):
            key, _, value = line[3:].partition(":")
            headers[key.strip()] = value.strip()
        elif line and not line.startswith("#"):
            files.append(re.sub(r"\s*\[[^\]]*\]\s*$", "", line).replace("\\", "/"))
    return headers, files


def luacheck_globals(root: Path) -> set[str]:
    path = root / ".luacheckrc"
    if not path.exists():
        return set()
    m = re.search(r"^globals\s*=\s*\{(.*?)^\}", path.read_text(encoding="utf-8"), re.DOTALL | re.MULTILINE)
    return set(re.findall(r'"([A-Za-z_][\w.]*)"', m.group(1))) if m else set()


def read_manifest(root: Path) -> dict | None:
    path = root / MANIFEST
    if not path.exists():
        return None
    return json.loads(path.read_text(encoding="utf-8"))


def check(root: Path | str, kit_root: Path | str | None = None) -> list[Finding]:
    root = Path(root).resolve()
    name = root.name
    ident = re.sub(r"[^A-Za-z0-9_]", "", name)  # kit.id: the identifier-safe name used for globals
    out: list[Finding] = []

    def err(msg: str):
        out.append(Finding("error", msg))

    def warn(msg: str):
        out.append(Finding("warning", msg))

    try:
        manifest = read_manifest(root)
    except (ValueError, OSError) as e:
        return [Finding("error", f"{MANIFEST} unreadable: {e}")]
    if manifest is None:
        return [Finding("error", f"no {MANIFEST}: run kit.py sync --tier N")]
    tier = manifest.get("tier")
    if tier not in TIERS:
        return [Finding("error", f"{MANIFEST}: tier must be 0, 1 or 2 (got {tier!r})")]
    modules = manifest.get("modules", TIERS[tier]["modules"])
    files: dict[str, str] = manifest.get("files", {})

    # vendored files: present, unmodified, complete
    for rel, want in sorted(files.items()):
        path = root / rel
        if not path.exists():
            err(f"{rel}: vendored file missing (run kit.py sync)")
        elif file_digest(path) != want:
            err(f"{rel}: vendored file was edited here (edit it in the kit, then kit.py sync)")
    for rel in vendored_paths(tier, modules):
        if rel not in files:
            err(f"{rel}: not vendored for tier {tier} (run kit.py sync)")
    if tier == 0 and (root / "Kit").exists():
        err("Kit/: tier 0 addons carry no kit Lua")
    for m in modules:
        if m not in MODULES:
            err(f"{MANIFEST}: unknown module {m}")
    if modules and modules[0] != "Kit":
        err(f"{MANIFEST}: modules must start with Kit")

    # the toc
    tocs = sorted(root.glob("*.toc"))
    if [t.name for t in tocs] != [f"{name}.toc"]:
        err(f"expected exactly one plain {name}.toc (no _Forever/_Camelot variants), found {[t.name for t in tocs]}")
    toc = root / f"{name}.toc"
    if toc.exists():
        headers, toc_files = toc_lines(toc)
        for h in BASE_HEADERS:
            if not headers.get(h):
                err(f"{toc.name}: missing ## {h}")
        if headers.get("Interface") and headers["Interface"] != INTERFACE:
            err(f"{toc.name}: ## Interface should be {INTERFACE}")
        if tier >= 1:
            if not headers.get("SavedVariables") and not headers.get("SavedVariablesPerCharacter"):
                err(f"{toc.name}: tier {tier} needs ## SavedVariables")
            if not headers.get("IconTexture"):
                err(f"{toc.name}: missing ## IconTexture")
            for suffix, header in (
                ("Click", "AddonCompartmentFunc"),
                ("Enter", "AddonCompartmentFuncOnEnter"),
                ("Leave", "AddonCompartmentFuncOnLeave"),
            ):
                want = f"{ident}_OnAddonCompartment{suffix}"
                if "Minimap" in modules and headers.get(header) != want:
                    err(f"{toc.name}: ## {header} should be {want}")
        if tier == 2:
            if not headers.get("X-Curse-Project-ID"):
                warn(f"{toc.name}: missing ## X-Curse-Project-ID (a release skips the CurseForge upload without it)")
            wago = manifest.get("wago", True)
            if not isinstance(wago, bool):
                err(f'{MANIFEST}: "wago" should be true or false')
            elif not wago and headers.get("X-Wago-ID"):
                err(f'{toc.name}: ## X-Wago-ID is set but {MANIFEST} says "wago": false (drop one)')
            elif wago and not headers.get("X-Wago-ID"):
                warn(
                    f"{toc.name}: missing ## X-Wago-ID (a release skips the Wago upload without it; "
                    f'set "wago": false in {MANIFEST} if this addon stays off Wago)'
                )
        # load order: Libs, then the kit (Templates.xml, then modules in order), then the addon
        kit_files = [f for f in vendored_paths(tier, modules) if f.startswith("Kit/")]
        listed = [f for f in toc_files if f.startswith("Kit/")]
        want_order = ["Kit/Templates.xml"] + [f"Kit/{m}.lua" for m in modules] if kit_files else []
        want_order = [f for f in want_order if f in kit_files]
        if listed != want_order:
            err(f"{toc.name}: kit files must be listed as {want_order}, found {listed}")
        last_kit = max((i for i, f in enumerate(toc_files) if f.startswith(("Kit/", "Libs/"))), default=-1)
        for f in toc_files[: last_kit + 1]:
            if not f.startswith(("Kit/", "Libs/")):
                err(f"{toc.name}: {f} is listed before the kit/Libs files; they load first")
                break
        if tier == 2:
            libs_listed = [f for f in toc_files if f.startswith("Libs/") and f.endswith(".lua")]
            if libs_listed != LIB_FILES:
                err(f"{toc.name}: Libs must be listed as {LIB_FILES}")

        # globals the addon writes must be declared for luacheck (and the no-stray-globals test)
        declared = luacheck_globals(root)
        need = [
            n.strip() for k in ("SavedVariables", "SavedVariablesPerCharacter") for n in headers.get(k, "").split(",")
        ]
        need = [n for n in need if n]
        key = ident.upper()
        if "Slash" in modules:
            need += [f"SLASH_{key}1", f"SlashCmdList.{key}"]
        if "Status" in modules:
            need.append(f"{ident}StatusFrame")
        if "Minimap" in modules:
            need += [f"{ident}_OnAddonCompartment{s}" for s in ("Click", "Enter", "Leave")]
        for n in need:
            if n not in declared:
                err(f".luacheckrc: globals should list {n}")

    # configs the addon owns but the kit expects
    for rel in (".luacheckrc", "pyproject.toml", "LICENSE", "tests/conftest.py", "tests/test_kit_standard.py"):
        if not (root / rel).exists():
            err(f"{rel}: missing (kit.py new creates it)")
    pyproject = root / "pyproject.toml"
    if pyproject.exists():
        m = re.search(r'^version\s*=\s*"([^"]*)"', pyproject.read_text(encoding="utf-8"), re.MULTILINE)
        if m and m.group(1) != "0.0.0":
            warn('pyproject.toml: version should be "0.0.0" (the version lives in the .toc only)')
    if kit_root is not None:
        configs = Path(kit_root) / "configs"
        for rel in (".gitignore", ".gitattributes"):
            have = set((root / rel).read_text(encoding="utf-8").splitlines()) if (root / rel).exists() else set()
            for line in (configs / rel).read_text(encoding="utf-8").splitlines():
                if line.strip() and line not in have:
                    warn(f"{rel}: missing the kit line {line!r} (kit.py sync adds it)")
    if tier == 2:
        for rel in ("README.md", "CHANGELOG.md", ".pkgmeta", ".gitleaks.toml"):
            if not (root / rel).exists():
                err(f"{rel}: missing (tier 2 publishes)")
        pkgmeta = root / ".pkgmeta"
        if pkgmeta.exists() and not re.search(
            rf"^package-as:\s*{re.escape(name)}\s*$", pkgmeta.read_text(encoding="utf-8"), re.MULTILINE
        ):
            err(f".pkgmeta: package-as should be {name}")

    # staleness against the kit repo (only when it is at hand)
    if kit_root is not None:
        from_kit = source_map(Path(kit_root), tier, modules, name)
        for rel, src in from_kit.items():
            if rel in files and src is not None and digest(src) != files[rel]:
                warn(f"{rel}: the kit has a newer version (run kit.py sync)")
        if manifest.get("kit") != kit_version(Path(kit_root)):
            warn(f"{MANIFEST}: vendored from kit {manifest.get('kit')}, the kit is at {kit_version(Path(kit_root))}")
    return out


# -- kit-side helpers (need the kit repo; used by tools/kit.py and check(kit_root=...)) ---------------------------


def kit_version(kit_root: Path) -> str:
    m = re.search(r'kit\.VERSION = "([^"]+)"', (kit_root / "lua" / "Kit" / "Kit.lua").read_text(encoding="utf-8"))
    return m.group(1) if m else "?"


def ident(name: str) -> str:
    """kit.id: the addon folder name stripped to [A-Za-z0-9_] (names every global the kit writes, XML templates too)."""
    return re.sub(r"[^A-Za-z0-9_]", "", name)


def render(template: str, **values: str) -> str:
    for k, v in values.items():
        template = template.replace("{{" + k + "}}", v)
    return template


def source_map(kit_root: Path, tier: int, modules: list[str], name: str) -> dict[str, bytes | None]:
    """addon-relative path -> the bytes the kit would vendor there now."""
    out: dict[str, bytes | None] = {}
    for rel in vendored_paths(tier, modules):
        if rel == "Kit/Templates.xml":
            tmpl = (kit_root / "lua" / rel).read_bytes().replace(b"\r\n", b"\n").decode("utf-8")
            out[rel] = render(tmpl, id=ident(name)).encode("utf-8")
            continue
        if rel.startswith("Kit/"):
            src = kit_root / "lua" / rel
        elif rel.startswith("Libs/"):
            src = kit_root / "libs" / rel[len("Libs/") :]
        elif rel.startswith("tests/kitharness/"):
            src = kit_root / "harness" / rel[len("tests/kitharness/") :]
        elif rel == ".luacheck/forever.lua":
            src = kit_root / "configs" / "luacheck" / "forever.lua"
        elif rel == ".github/workflows/ci.yml":
            tmpl = (kit_root / "configs" / "ci.yml.tmpl").read_text(encoding="utf-8")
            out[rel] = render(tmpl, name=name).encode("utf-8")
            continue
        else:
            src = kit_root / "configs" / rel
        out[rel] = src.read_bytes().replace(b"\r\n", b"\n") if src.exists() else None
    return out
