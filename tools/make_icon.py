# SPDX-License-Identifier: GPL-3.0-or-later
"""Dynamic Damage's icon: a crystalline swirl of the seven damage-school colours, with or without "DD".

The art fills its square to the edges, as Blizzard's spell icons do; anything that shows it round trims it:
  * plain swirl: the minimap button (LibDBIcon puts an 18 px square under its round gold ring, which hides the corners);
  * swirl + "DD": the AddOns list and the addon compartment (~16-20 px, drawn square with no frame).

    uv run --with pillow --with numpy python tools/make_icon.py samples <out dir>
        every variant at 512 px, as 64x64 TGAs, and a contact sheet at in-game sizes (nothing in media/ changes)
    uv run --with pillow --with numpy python tools/make_icon.py build <variant>
        the picked variant: docs/images/icon.png (512), media/icon.tga and media/icon-list.tga (64x64)

Deterministic: the facets come from a fixed-seed generator, everything else from maths. The colours are the schools'
own (Schools.lua), blended by hue so neighbours stay clean instead of turning muddy. The lettering uses Marcellus
(Astigmatic, SIL Open Font License 1.1; free on Google Fonts): pass --font <file>, or it is looked up in the system and
per-user font folders. Rendering a font into an image is allowed by the OFL; the font itself is not shipped.
"""

from __future__ import annotations

import argparse
import colorsys
import math
import os
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
BIG = 512  # master size; every output is downscaled from it
TGA = 64

# Schools.lua colours, in the order the swirl runs: each neighbour differs in hue or brightness (shadow and arcane
# are both violet and holy is pale, so they are kept apart).
SCHOOLS = [
    ("physical", (0.90, 0.15, 0.10)),
    ("holy", (1.00, 0.86, 0.42)),  # Schools.lua 1, 0.9, 0.55: a touch richer so it stays gold, not khaki, at icon size
    ("shadow", (0.60, 0.35, 1.00)),
    ("fire", (1.00, 0.40, 0.08)),
    ("frost", (0.45, 0.75, 1.00)),
    ("nature", (0.55, 0.85, 0.25)),
    ("arcane", (0.80, 0.55, 1.00)),
]

# variant -> settings
#   turns   twist from the centre to the rim
#   facets  0 = smooth glass; else the number of crystal facets
#   warp    facets cut along the spiral (shards) rather than as plain cells
#   flat    how much each facet takes its own single colour (0 = the smooth field shows through)
#   segments  seven segments, one per school, split by thin black lines; turns is a gentle curl
#   finish    for segments: "flat" (bare), "soft" (one soft light from the top left), "enamel" (each segment gently
#             domed, like a cloisonne badge), "grain" (flat, with a faint painted grain), "brushed" (faint strokes
#             running along each arm)
#   tone      (value, saturation) for segments: darken each colour to `value` of its brightness and close `saturation`
#             of the gap to full saturation, so the pale ones (holy, frost, arcane) deepen instead of greying
#   border    a gold frame round the square list icon (the minimap keeps the borderless swirl inside its own ring):
#             "wide" (Green Screen Tool's proportions), "slim" (more swirl at 20 px), "bevel" (slim, lit and shaded)
VARIANTS = {
    "flat": {"turns": 0.36, "segments": True, "finish": "flat"},
    "soft": {"turns": 0.36, "segments": True, "finish": "soft"},
    "enamel": {"turns": 0.36, "segments": True, "finish": "enamel"},
    "enamel-deep": {"turns": 0.36, "segments": True, "finish": "enamel", "tone": (0.84, 0.22)},
    "enamel-dark": {"turns": 0.36, "segments": True, "finish": "enamel", "tone": (0.72, 0.32)},
    "enamel-darker": {"turns": 0.36, "segments": True, "finish": "enamel", "tone": (0.60, 0.38)},
    "framed": {"turns": 0.36, "segments": True, "finish": "enamel", "tone": (0.72, 0.32), "border": "wide"},
    "framed-slim": {
        "turns": 0.36,
        "segments": True,
        "finish": "enamel",
        "tone": (0.72, 0.32),
        "border": "slim",
        "override": {"holy": (220, 196, 132)},  # ivory: darkened, holy turns olive and merges with the gold frame
    },
    "framed-bevel": {"turns": 0.36, "segments": True, "finish": "enamel", "tone": (0.72, 0.32), "border": "bevel"},
    "grain": {"turns": 0.36, "segments": True, "finish": "grain"},
    "brushed": {"turns": 0.36, "segments": True, "finish": "brushed"},
    "glass": {"turns": 1.0, "facets": 0, "warp": False, "flat": 0.0},
    "crystal": {"turns": 0.9, "facets": 70, "warp": False, "flat": 0.75},
    "shards": {"turns": 1.0, "facets": 56, "warp": True, "flat": 0.85},
}

GOLD_TOP, GOLD_BOTTOM = (255, 232, 130), (238, 172, 24)  # the UI's #FFD100 family, lit to shaded
SATURATION = 1.25  # school colours pushed a little past Schools.lua's, for a jewel look at icon size


def school_hsv() -> np.ndarray:
    out = []
    for _, rgb in SCHOOLS:
        h, s, v = colorsys.rgb_to_hsv(*rgb)
        out.append((h, min(1.0, s * SATURATION), max(v, 0.9)))
    return np.array(out)


def ramp(phase: np.ndarray, sharp: float = 0.6) -> np.ndarray:
    """RGB (0..1) along the swirl: hue-interpolated between neighbouring schools, eased toward each school's band."""
    hsv = school_hsv()
    m = len(hsv)
    pos = (phase % 1.0) * m
    i0 = np.floor(pos).astype(int) % m
    i1 = (i0 + 1) % m
    f = pos - np.floor(pos)
    edge = 0.5 * sharp
    t = np.clip((f - edge) / (1 - 2 * edge), 0, 1)
    t = t * t * (3 - 2 * t)
    h0, h1 = hsv[i0, 0], hsv[i1, 0]
    dh = (h1 - h0 + 0.5) % 1.0 - 0.5  # the short way round the hue circle
    h = (h0 + dh * t) % 1.0
    s = hsv[i0, 1] * (1 - t) + hsv[i1, 1] * t
    v = hsv[i0, 2] * (1 - t) + hsv[i1, 2] * t
    # vectorised HSV -> RGB
    i = np.floor(h * 6).astype(int) % 6
    fr = h * 6 - np.floor(h * 6)
    p, q, tt = v * (1 - s), v * (1 - fr * s), v * (1 - (1 - fr) * s)
    r = np.choose(i, [v, q, p, p, tt, v])
    g = np.choose(i, [tt, v, v, q, p, p])
    b = np.choose(i, [p, p, tt, v, v, q])
    return np.stack([r, g, b], -1)


# -- the swirl ---------------------------------------------------------------------------------------------------------


def noise(shape: tuple[int, int], cell: int, seed: int) -> np.ndarray:
    """Smooth deterministic noise, about -1..1: random values on a coarse grid, bicubically upsampled."""
    rng = np.random.default_rng(seed)
    h, w = shape
    small = rng.normal(0, 1, (max(2, h // cell), max(2, w // cell)))
    im = Image.fromarray(((small - small.min()) / (np.ptp(small) or 1) * 255).astype(np.uint8))
    return np.asarray(im.resize((w, h), Image.Resampling.BICUBIC), float) / 127.5 - 1


def toned(value: float, sat: float, override: dict | None = None) -> np.ndarray:
    """The school colours (0..255), darkened and deepened: richer, less candy, closer to the game's painted art.
    `override` sets a school's colour outright (0..255)."""
    out = []
    for key, rgb in SCHOOLS:
        if override and key in override:
            out.append(tuple(c / 255 for c in override[key]))
            continue
        h, s, v = colorsys.rgb_to_hsv(*rgb)
        out.append(colorsys.hsv_to_rgb(h, s + (1 - s) * sat, v * value))
    return np.array(out) * 255


def segments(
    turns: float,
    size: int = BIG,
    finish: str = "flat",
    tone: tuple[float, float] = (1.0, 0.0),
    override: dict | None = None,
) -> Image.Image:
    """Opaque square: seven segments, one per school, curling gently from the centre, split by thin black lines.
    The finish adds at most a light touch of shading or texture; the colours stay flat at a glance."""
    k = 3  # supersample
    n = size * k
    ys, xs = np.mgrid[0:n, 0:n] + 0.5
    x, y = (xs - n / 2) / (n / 2), (ys - n / 2) / (n / 2)
    r = np.hypot(x, y)
    # a curl: the angle shifts linearly with radius, so each boundary bends gently from the centre to the edge
    pos = ((np.arctan2(y, x) / (2 * math.pi) + turns * r + 0.25) % 1.0) * len(SCHOOLS)
    idx = np.floor(pos).astype(int) % len(SCHOOLS)
    cols = toned(*tone, override)
    rgb = cols[idx]
    # distance to the nearest boundary in pixels: band distance over the gradient of pos
    f = pos - np.floor(pos)
    # |grad pos| per pixel, exactly: the angle's gradient (1/r) and the radius's (1) are at right angles
    rr = np.maximum(r, 1e-6)
    grad = len(SCHOOLS) * np.hypot(1 / (2 * math.pi * rr), turns) / (n / 2)
    dist = np.minimum(f, 1 - f) / grad
    line = size * 0.014 * k / 2  # half the line width, in supersampled pixels (~0.7 px at 64)
    shade = np.ones_like(r)
    if finish == "soft":
        # one light from the top left across the whole icon, and a faint darkening toward the corners
        shade = 1.0 + 0.16 * np.clip(-(x + y) / 2, -1, 1) - 0.12 * np.clip(r / 1.414, 0, 1) ** 2
    elif finish == "enamel":
        # each segment gently domed: darker just inside its lines, a lit lip on the edges facing the top left
        inner = np.clip((dist - line) / (size * 0.06 * k), 0, 1)
        shade = 0.84 + 0.16 * np.sqrt(inner)
        lip = np.exp(-(((dist - line - size * 0.012 * k) / (size * 0.006 * k)) ** 2))
        shade = shade + 0.12 * lip * np.clip(-(x + y) / 2 + 0.3, 0, 1)
    elif finish == "grain":
        g = 0.7 * noise((n, n), 12 * k, 11) + 0.3 * noise((n, n), 3 * k, 12)
        shade = 1.0 + 0.09 * g - 0.08 * np.clip(r / 1.414, 0, 1) ** 2
    elif finish == "brushed":
        # strokes along each arm: noise across the arm (f), stretched along it (r)
        across = f * 28
        streak = np.interp(across % 28, np.arange(29), np.random.default_rng(13).normal(0, 1, 29))
        shade = 1.0 + 0.045 * streak + 0.02 * noise((n, n), 6 * k, 14) - 0.06 * np.clip(r / 1.414, 0, 1) ** 2
    rgb = np.clip(rgb * shade[..., None], 0, 255)
    ink = np.clip(line + 0.5 - dist, 0, 1)
    ink = np.maximum(ink, np.clip(1 - r / 0.03, 0, 1))  # the seven lines meet in a small dot
    rgb = rgb * (1 - ink[..., None]) + np.array(LINE_DARK) * ink[..., None]
    out = Image.fromarray(rgb.round().clip(0, 255).astype(np.uint8), "RGB")
    return out.resize((size, size), Image.Resampling.LANCZOS).convert("RGBA")


def swirl(variant: str, size: int = BIG) -> Image.Image:
    """Opaque square: the school colours twisted into a vortex, cut into crystal facets with lit edges."""
    cfg = VARIANTS[variant]
    if cfg.get("segments"):
        return segments(cfg["turns"], size, cfg.get("finish", "flat"), cfg.get("tone", (1.0, 0.0)), cfg.get("override"))
    k = 2  # supersample
    n = size * k
    ys, xs = np.mgrid[0:n, 0:n] + 0.5
    x, y = (xs - n / 2) / (n / 2), (ys - n / 2) / (n / 2)
    r = np.hypot(x, y)
    theta = np.arctan2(y, x)
    twist = cfg["turns"] * np.sqrt(r)
    phase = theta / (2 * math.pi) + twist
    rgb = ramp(phase)
    light = np.ones_like(r)
    glint = np.zeros_like(r)

    if cfg["facets"]:
        rng = np.random.default_rng(1060)  # fixed seed: the same facets every run
        nf = cfg["facets"]
        if cfg["warp"]:
            # cells laid out in (spiral phase, sqrt radius): each one a shard running along an arm
            u = (phase % 1.0) * 7.0
            v = np.sqrt(r) * 3.2
            pu = rng.uniform(0, 7.0, nf)
            pv = rng.uniform(0, 3.2 * math.sqrt(1.42), nf)
            du = (u[..., None] - pu) % 7.0
            du = np.minimum(du, 7.0 - du) * 1.0
            dist = np.hypot(du, (v[..., None] - pv) * 1.6)
        else:
            # plain cells, denser toward the centre
            rad = np.sqrt(rng.uniform(0, 1, nf)) ** 1.3 * 1.45
            ang = rng.uniform(0, 2 * math.pi, nf)
            px, py = rad * np.cos(ang), rad * np.sin(ang)
            dist = np.hypot(x[..., None] - px, y[..., None] - py)
        order = np.argsort(dist, axis=-1)
        near, second = order[..., 0], order[..., 1]
        d1 = np.take_along_axis(dist, near[..., None], -1)[..., 0]
        d2 = np.take_along_axis(dist, second[..., None], -1)[..., 0]
        # each facet: its own colour (the field at its centre) and a tilted plane of light across it
        cx = np.zeros(nf)
        cy = np.zeros(nf)
        for j in range(nf):
            sel = near == j
            if sel.any():
                cx[j], cy[j] = x[sel].mean(), y[sel].mean()
        cphase = np.arctan2(cy, cx) / (2 * math.pi) + cfg["turns"] * np.sqrt(np.hypot(cx, cy))
        flat = ramp(cphase)[near]
        rgb = rgb * (1 - cfg["flat"]) + flat * cfg["flat"]
        tilt = rng.uniform(0, 2 * math.pi, nf)
        lx, ly = np.cos(tilt)[near], np.sin(tilt)[near]
        plane = (x - cx[near]) * lx + (y - cy[near]) * ly
        light = 0.80 + 2.2 * plane
        edge = d2 - d1
        glint = np.exp(-((edge / 0.012) ** 2)) * 0.55 + np.exp(-((edge / 0.035) ** 2)) * 0.12
        # light catches the edges facing the top left more
        glint *= 0.6 + 0.4 * np.clip(-(x + y) * 0.5 + 0.5, 0, 1)
    else:
        # smooth glass: a specular band along each arm
        f = (phase % 1.0) * len(SCHOOLS) % 1.0
        glint = np.exp(-(((f - 0.85) / 0.07) ** 2)) * 0.35 * np.clip(1.2 - r, 0, 1)
        light = 0.9 + 0.15 * np.cos(2 * math.pi * f)

    # dark seams between the school bands, so the arms read apart (and the swirl reads at 20 px)
    band = (phase % 1.0) * len(SCHOOLS) % 1.0
    seam = 0.30 + 0.70 * np.abs(np.cos(math.pi * band)) ** 0.7  # darkest mid-blend, brightest on each school
    # depth: bright heart, darker toward the corners like a spell icon's vignette (still full-bleed)
    depth = 1.05 - 0.6 * np.clip(r / 1.414, 0, 1) ** 1.1
    rgb = rgb * (np.clip(light, 0.45, 1.5) * depth * seam)[..., None]
    glint = glint * depth
    core = np.exp(-((r / 0.11) ** 2)) * 1.2
    rgb = rgb + (glint + core * 0.9)[..., None] * np.array([1.0, 0.97, 0.92])
    # a 4-point sparkle at the heart
    star = np.exp(-np.abs(x) / 0.012) * np.exp(-np.abs(y) / 0.3) + np.exp(-np.abs(y) / 0.012) * np.exp(-np.abs(x) / 0.3)
    rgb = rgb + (star * 0.5 * np.exp(-((r / 0.4) ** 2)))[..., None]
    rgb = 1 - np.exp(-1.4 * np.clip(rgb, 0, None))  # soft tone curve: rich colour, highlights roll off, never clip
    out = (np.clip(rgb, 0, 1) * 255).round().astype(np.uint8)
    return Image.fromarray(out, "RGB").convert("RGBA").resize((size, size), Image.Resampling.LANCZOS)


# -- the lettering -----------------------------------------------------------------------------------------------------


def find_font(given: str | None) -> Path:
    if given:
        return Path(given)
    dirs = [Path(os.environ["WINDIR"]) / "Fonts"] if os.environ.get("WINDIR") else []
    if os.environ.get("LOCALAPPDATA"):
        dirs.append(Path(os.environ["LOCALAPPDATA"]) / "Microsoft" / "Windows" / "Fonts")
    dirs += [Path.home() / ".fonts", Path("/usr/share/fonts")]
    for d in dirs:
        for p in d.rglob("Marcellus*.ttf") if d.exists() else []:
            return p
    raise SystemExit("Marcellus not found: install it (SIL OFL, Google Fonts) or pass --font <file>")


def lettering(font_path: Path, size: int = BIG) -> Image.Image:
    """Gold "DD" with a dark outline and a soft drop shadow, centred, as RGBA. Large, so it survives 20 px."""
    font = ImageFont.truetype(str(font_path), int(size * 0.66))
    text = "DD"
    probe = ImageDraw.Draw(Image.new("L", (1, 1)))
    stroke = max(3, size // 21)
    l, t, r, b = probe.textbbox((0, 0), text, font=font, stroke_width=stroke)
    w, h = r - l, b - t
    ox, oy = (size - w) / 2 - l, (size - h) / 2 - t

    def mask(dx=0.0, dy=0.0, width=0):
        im = Image.new("L", (size, size), 0)
        ImageDraw.Draw(im).text((ox + dx, oy + dy), text, font=font, fill=255, stroke_width=width, stroke_fill=255)
        return im

    fill = mask()
    outline = mask(width=stroke)
    shadow = mask(size * 0.012, size * 0.022, stroke + size // 80).filter(ImageFilter.GaussianBlur(size * 0.008))
    g = np.clip((np.arange(size) - (oy + t + stroke)) / max(1, h - 2 * stroke), 0, 1)[:, None, None]
    gold = np.broadcast_to(np.array(GOLD_TOP) * (1 - g) + np.array(GOLD_BOTTOM) * g, (size, size, 3))
    out = np.zeros((size, size, 4))
    out[..., 3:] = np.asarray(shadow, float)[..., None] / 255 * 0.5
    oa = np.asarray(outline, float)[..., None] / 255
    out[..., :3] = out[..., :3] * (1 - oa) + np.array([20, 10, 4]) * oa
    out[..., 3:] = np.maximum(out[..., 3:], oa)
    fa = np.asarray(fill, float)[..., None] / 255
    out[..., :3] = out[..., :3] * (1 - fa) + gold * fa
    out[..., 3:] = np.maximum(out[..., 3:], fa)
    out[..., 3] *= 255
    return Image.fromarray(out.round().clip(0, 255).astype(np.uint8), "RGBA")


def rounded_sdf(n: int, inset: float, radius: float) -> np.ndarray:
    """Signed distance (px, negative inside) to a rounded square inset from an n x n canvas."""
    ys, xs = np.mgrid[0:n, 0:n] + 0.5
    half = n / 2
    q = half - inset - radius
    qx, qy = np.abs(xs - half) - q, np.abs(ys - half) - q
    return np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - radius


# border -> (outer dark line, gold band, inner dark line, art) as (inset, radius) at 512 px
BORDERS = {
    "wide": ((16, 80), (34, 64), (66, 40), (84, 28)),  # Green Screen Tool's icon, doubled
    "slim": ((8, 64), (20, 52), (44, 28), (56, 16)),  # concentric corners: each radius drops by its inset step
    "bevel": ((8, 60), (20, 50), (44, 32), (56, 24)),
}
GOLD_STOPS = [(0, (246, 226, 160)), (0.2, (226, 190, 104)), (0.5, (196, 146, 46)), (1, (150, 100, 22))]  # bronze-leaning gold
LINE_DARK = (40, 26, 10)  # the frame's dark lines and the segments' lines: one dark, so they meet cleanly


def bordered(art: Image.Image, style: str, size: int = BIG) -> Image.Image:
    """The art inside a gold rounded-square frame with dark lines either side, like Green Screen Tool's icon."""
    k = 2
    n = size * k
    (o_in, o_r), (g_in, g_r), (d_in, d_r), (a_in, a_r) = [(i * k * size / 512, r * k * size / 512) for i, r in BORDERS[style]]
    ys, xs = np.mgrid[0:n, 0:n] + 0.5
    t = np.clip((0.35 * xs + 0.65 * ys) / n, 0, 1)
    gold = np.stack([np.interp(t, [p for p, _ in GOLD_STOPS], [c[i] for _, c in GOLD_STOPS]) for i in range(3)], -1)
    if style == "bevel":
        # the band as a rounded ridge: lit where its slope faces the top left, shaded where it faces away
        sg, sd = rounded_sdf(n, g_in, g_r), rounded_sdf(n, d_in, d_r)
        across = np.clip(-sg / np.maximum(sd - sg, 1e-6), 0, 1)  # 0 at the band's outer edge, 1 at its inner edge
        ny, nx = np.gradient(sg)  # the outward normal of the band, smooth round the corners
        norm = np.maximum(np.hypot(nx, ny), 1e-6)
        slope = 1 - 2 * across  # outer half faces outward, inner half inward
        lit = np.clip(-(nx + ny) / norm / math.sqrt(2) * slope, -1, 1)
        gold = gold * (1 + 0.22 * lit)[..., None]
    dark = np.array(LINE_DARK, float)
    canvas = np.zeros((n, n, 3))
    canvas[:] = dark
    cov = lambda sdf: np.clip(0.5 - sdf, 0, 1)[..., None]  # antialiased coverage of a shape
    canvas = canvas * (1 - cov(rounded_sdf(n, g_in, g_r))) + np.clip(gold, 0, 255) * cov(rounded_sdf(n, g_in, g_r))
    canvas = canvas * (1 - cov(rounded_sdf(n, d_in, d_r))) + dark * cov(rounded_sdf(n, d_in, d_r))
    inner = round(n - 2 * a_in)
    a = np.asarray(art.convert("RGB").resize((inner, inner), Image.Resampling.LANCZOS), float)
    art_full = np.zeros((n, n, 3))
    off = (n - inner) // 2
    art_full[off : off + inner, off : off + inner] = a
    canvas = canvas * (1 - cov(rounded_sdf(n, a_in, a_r))) + art_full * cov(rounded_sdf(n, a_in, a_r))
    alpha = cov(rounded_sdf(n, o_in, o_r))[..., 0] * 255
    out = Image.fromarray(np.dstack([canvas, alpha]).round().clip(0, 255).astype(np.uint8), "RGBA")
    return out.resize((size, size), Image.Resampling.LANCZOS)


def icons(variant: str, font: Path) -> dict[str, Image.Image]:
    """The variant's masters (BIG px): plain swirl (minimap), the list icon (framed if the variant has a border) and
    the list icon with DD."""
    sw = swirl(variant)
    dd = sw.copy()
    dd.alpha_composite(lettering(font))
    style = VARIANTS[variant].get("border")
    if style:
        return {"plain": sw, "list": bordered(sw, style), "dd": bordered(dd, style)}
    return {"plain": sw, "list": sw, "dd": dd}


# -- previews ----------------------------------------------------------------------------------------------------------


def at_size(master: Image.Image, px: int) -> Image.Image:
    """What the client shows: the 64x64 texture, mip-filtered down to px."""
    tex = master.resize((TGA, TGA), Image.Resampling.LANCZOS)
    return tex.resize((px, px), Image.Resampling.BOX) if px < TGA else tex.resize((px, px), Image.Resampling.NEAREST)


def minimap_mock(icon: Image.Image, scale: int) -> Image.Image:
    """A LibDBIcon-like 31 px button: round dark background, the square icon at 18 px (its 5% edge trimmed, as the
    library does), a gold ring over it that hides the corners; drawn at `scale`x."""
    s = 31 * scale
    im = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.ellipse((3 * scale, 3 * scale, s - 3 * scale, s - 3 * scale), fill=(14, 12, 10, 255))
    tex = icon.resize((TGA, TGA), Image.Resampling.LANCZOS)
    cut = round(TGA * 0.05)
    tex = tex.crop((cut, cut, TGA - cut, TGA - cut)).resize((18, 18), Image.Resampling.BOX)
    ic = tex.resize((18 * scale, 18 * scale), Image.Resampling.NEAREST)
    im.alpha_composite(ic, ((s - ic.width) // 2, (s - ic.height) // 2))
    ring = Image.new("L", (s, s), 0)
    rd = ImageDraw.Draw(ring)
    rd.rectangle((0, 0, s, s), fill=255)
    rd.ellipse((6 * scale, 6 * scale, s - 6 * scale, s - 6 * scale), fill=0)  # ~19 px opening
    outer = Image.new("L", (s, s), 0)
    ImageDraw.Draw(outer).ellipse((0, 0, s - 1, s - 1), fill=255)
    ring = Image.fromarray(np.minimum(np.asarray(ring), np.asarray(outer)))
    gold = Image.new("RGBA", (s, s), (190, 156, 70, 255))
    gold.putalpha(ring)
    im.alpha_composite(gold)
    d.ellipse((6 * scale, 6 * scale, s - 6 * scale, s - 6 * scale), outline=(90, 70, 30, 255), width=scale)
    return im


def list_row_mock(icon: Image.Image, label_font: ImageFont.FreeTypeFont | ImageFont.ImageFont, scale: int):
    """An AddOns-list row: the icon at 20 px beside the addon's name in gold, on the list's dark panel."""
    w, h = 220, 26
    im = Image.new("RGBA", (w, h), (16, 14, 12, 255))
    im.alpha_composite(at_size(icon, 20), (4, 3))
    ImageDraw.Draw(im).text((30, 5), "Dynamic Damage", font=label_font, fill=(255, 209, 0, 255))
    return im.resize((w * scale, h * scale), Image.Resampling.NEAREST)


def ui_font() -> str | None:
    """A plain system font for the sheet's labels only (never the game client's fonts)."""
    for p in (
        Path(os.environ.get("WINDIR", "/nonexistent")) / "Fonts" / "segoeui.ttf",
        Path("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"),
    ):
        if p.exists():
            return str(p)
    return None


def contact_sheet(sets: dict[str, dict[str, Image.Image]]) -> Image.Image:
    """One row per variant: both masters at 180 px; 32/20/16 px at 1:1 and 4x; the minimap button and list row mocks."""
    path = ui_font()
    title = ImageFont.truetype(path, 20) if path else ImageFont.load_default()
    small = ImageFont.truetype(path, 13) if path else ImageFont.load_default()
    row_h, pad, w = 260, 16, 1900
    sheet = Image.new("RGBA", (w, 40 + row_h * len(sets)), (38, 36, 40, 255))
    d = ImageDraw.Draw(sheet)
    d.text(
        (pad, 8),
        "Dynamic Damage icon samples. Small sizes at 1:1 above, 4x nearest below. "
        "Mocks at 4x: minimap button (ring trims the square) and AddOns-list row.",
        font=small,
        fill=(220, 220, 220, 255),
    )
    for row, (name, ims) in enumerate(sets.items()):
        y0 = 36 + row * row_h
        d.text((pad, y0), name, font=title, fill=(255, 209, 0, 255))
        x = pad
        for key, label in (("plain", "minimap (no letters)"), ("list", "list / compartment"), ("dd", "with DD")):
            sheet.alpha_composite(ims[key].resize((180, 180), Image.Resampling.LANCZOS), (x, y0 + 30))
            d.text((x, y0 + 214), label, font=small, fill=(200, 200, 200, 255))
            x += 196
        x += 10
        for key in ("plain", "list"):
            for px in (32, 20, 16):
                im = at_size(ims[key], px)
                sheet.alpha_composite(im, (x, y0 + 34))
                sheet.alpha_composite(im.resize((px * 4, px * 4), Image.Resampling.NEAREST), (x, y0 + 72))
                d.text((x, y0 + 76 + px * 4), f"{px} px", font=small, fill=(160, 160, 160, 255))
                x += px * 4 + 12
            x += 10
        sheet.alpha_composite(minimap_mock(ims["plain"], 4), (x, y0 + 34))
        x += 31 * 4 + 20
        sheet.alpha_composite(list_row_mock(ims["list"], small, 2), (x, y0 + 40))
        sheet.alpha_composite(list_row_mock(ims["dd"], small, 2), (x, y0 + 110))
        d.text((x, y0 + 168), "list row: list icon (top), with DD (bottom)", font=small, fill=(160, 160, 160, 255))
    return sheet


def save_tga(im: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    im.resize((TGA, TGA), Image.Resampling.LANCZOS).save(path, format="TGA", compression=None)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--font", help="Marcellus .ttf (default: looked up in the font folders)")
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("samples")
    s.add_argument("out", type=Path)
    s.add_argument("--only", nargs="+", choices=sorted(VARIANTS), help="just these variants")
    b = sub.add_parser("build")
    b.add_argument("variant", choices=sorted(VARIANTS))
    args = ap.parse_args()
    font = find_font(args.font)
    if args.cmd == "samples":
        out = args.out
        out.mkdir(parents=True, exist_ok=True)
        sets = {v: icons(v, font) for v in (args.only or VARIANTS)}
        for v, ims in sets.items():
            for key, im in ims.items():
                im.save(out / f"{v}-{key}.png")
            save_tga(ims["plain"], out / f"{v}-icon.tga")
            save_tga(ims["list"], out / f"{v}-icon-list.tga")
        contact_sheet(sets).save(out / "contact-sheet.png")
        print(f"wrote {len(sets)} variants and contact-sheet.png to {out}")
    else:
        ims = icons(args.variant, font)
        (ROOT / "docs" / "images").mkdir(parents=True, exist_ok=True)
        ims["list"].save(ROOT / "docs" / "images" / "icon.png")  # the framed swirl: the swirl is the mark, not "DD"
        save_tga(ims["plain"], ROOT / "media" / "icon.tga")
        save_tga(ims["list"], ROOT / "media" / "icon-list.tga")
        print("wrote docs/images/icon.png, media/icon.tga, media/icon-list.tga")


if __name__ == "__main__":
    main()
