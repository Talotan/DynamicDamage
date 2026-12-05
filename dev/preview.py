# SPDX-License-Identifier: GPL-3.0-or-later
"""Offline preview renderer for the Dynamic Damage addon (and anything with the same shape).

Runs the addon in real Lua 5.1 (lupa) over dev/preview_stub.lua, a geometry-aware WoW API stub, steps the
clock at 60 Hz, then composites every visible texture onto a still of the real player frame so effects
can be judged without the game.

    uv run --with lupa --with pillow --with numpy python -I dev/preview.py \\
        --school fire --times 0.05,0.15,0.4,0.8,1.5,2.5 --bg wood,sand --out <dir>

Run with -I (isolated mode): this file does not import its siblings, it reads preview_stub.lua by path.
"""

import argparse
import glob
import json
import math
import os
import re
import shutil
import subprocess
import sys
import time

import numpy as np
from lupa.lua51 import LuaRuntime
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON_DIR_DEFAULT = os.path.dirname(HERE)
# Scene metadata (our measurements) is tracked in dev/scenes. The scene art (screenshots and cutouts of the client's
# and other addons' frames) is not ours to publish, so it lives outside the repo: DD_SCENE_ART, else dev/scene-art
# (untracked; a link to a private copy). Without it, every scene renders on a plain canvas of the same size.
SCENE_DIR = os.environ.get("DD_SCENE_ART") or os.path.join(HERE, "scene-art")
STUB = os.path.join(HERE, "preview_stub.lua")
SCENE_LUA = os.path.join(HERE, "preview_scenes.lua")
HIRES_DIR = os.path.join(SCENE_DIR, "hires")
META_DIR = os.path.join(HERE, "scenes")
STILL_SIZE = (560, 280)  # the old stills (blizzard, easyframes), w x h
_warned = []


def _no_art(path, w, h):
    """The scene art isn't here: a plain dark canvas, no frame art (mask 0)."""
    if not _warned:
        _warned.append(path)
        print(f"  note: no scene art ({path}); rendering on a plain canvas", file=sys.stderr)
    return np.full((h, w, 3), 0.2, np.float32), np.zeros((h, w), np.float32)

SCHOOLS = ["physical", "holy", "fire", "nature", "frost", "shadow", "arcane"]
STRATA = {n: i for i, n in enumerate("BACKGROUND LOW MEDIUM HIGH DIALOG FULLSCREEN FULLSCREEN_DIALOG TOOLTIP".split())}
LAYERS = {n: i for i, n in enumerate("BACKGROUND BORDER ARTWORK OVERLAY HIGHLIGHT".split())}
CROP = [110, 60, 450, 250]  # x0, y0, x1, y1 of the cell region, image coordinates (a hires scene sets its own)
FPS_STEP = 60


# --------------------------------------------------------------------------------------------------
# Scene: wood still, art mask, synthetic backgrounds
# --------------------------------------------------------------------------------------------------


def _grid(h, w):
    ys, xs = np.mgrid[0:h, 0:w]
    return xs.astype(np.float32) + 0.5, ys.astype(np.float32) + 0.5


def _shapes(h, w):
    xs, ys = _grid(h, w)

    def disc(cx, cy, r):
        return np.clip(r - np.hypot(xs - cx, ys - cy) + 0.5, 0, 1)

    def rrect(x0, y0, x1, y1, rad):
        cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
        qx, qy = np.abs(xs - cx) - ((x1 - x0) / 2 - rad), np.abs(ys - cy) - ((y1 - y0) / 2 - rad)
        sd = np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - rad
        return np.clip(0.5 - sd, 0, 1)

    return disc, rrect


def build_art_mask_blizzard(still):
    """Float mask of Blizzard's Forever player frame in blizzard.png (a 1.60.1 screenshot placed so the portrait box
    is (170,124)-(244,198), P = 74): the ring (it reaches past the portrait), the name box and bars with their bronze border,
    the level badge and the faction icon."""
    disc, rrect = _shapes(*still.shape[:2])
    m = disc(207, 161, 40.5)
    m = np.maximum(m, rrect(244, 132, 408, 193, 3))
    m = np.maximum(m, disc(182, 192, 18.5))
    m = np.maximum(m, rrect(155, 167, 174, 191, 3))
    return m.astype(np.float32)


def build_art_mask(wood):
    """Float mask (H, W) of the unit-frame art in the wood still. Coordinates are image pixels (y down)."""
    h, w = wood.shape[:2]
    disc, rrect = _shapes(h, w)

    m = disc(207, 161, 36)
    m = np.maximum(m, rrect(243, 139, 402, 187, 4))
    m = np.maximum(m, disc(174, 183, 13))
    m = np.maximum(m, rrect(156, 170, 172, 190, 1))

    # the name text: pixels that differ from a 5x5 median of the image, inside the name box
    img = Image.fromarray((wood * 255).astype(np.uint8), "RGB")
    med = np.asarray(img.filter(ImageFilter.MedianFilter(5)), dtype=np.float32) / 255
    diff = np.abs(wood - med).sum(axis=2) * 255
    text = np.zeros((h, w), bool)
    text[119:136, 254:384] = diff[119:136, 254:384] > 40
    pad = np.pad(text, 1)
    dil = np.zeros_like(text)
    for dy in range(3):
        for dx in range(3):
            dil |= pad[dy : dy + h, dx : dx + w]
    return np.maximum(m, dil.astype(np.float32)).astype(np.float32)


# The empty part of the health bar (right of the fill) is a translucent background in EasyFrames, so effects in the
# BACKGROUND strata show through it. Image rect of the stub's health bar (preview_stub.lua) and its background.
# Each scene: its still, its cached art mask and its visible health bar rect. The frame's geometry for the addon is in
# preview_stub.lua (PV.scene, same names).
SCENES = {
    "easyframes": {"still": "wood.png", "mask": "art_mask.png", "bar": (245, 141, 400, 169)},
    "blizzard": {"still": "blizzard.png", "mask": "art_mask_blizzard.png", "bar": (252, 157, 403, 176)},
}
# High-resolution scenes (dev/make_scenes.py from in-game cutouts): name -> the builder in preview_scenes.lua.
# Their art is the image's alpha; "wood" is a synthetic one; the canvas, crop and frame parts are in <name>.json.
HIRES = {
    "blizzard-hd": "blizzard",
    "easyframes-hd": "easyframes",
    "ellesmere": "ellesmere",
    "ellesmere-blizzard": "ellesmere",
    "ellesmere-classic": "ellesmere",
    "flareui": "flareui",
    "flareui-modern": "flareui",
    "daylight": "daylight",
    "enhanceqol": "enhanceqol",
}
for _name in HIRES:
    SCENES[_name] = {"hires": _name}


def hires_meta(frame):
    with open(os.path.join(META_DIR, f"{frame}.json"), encoding="utf-8") as fh:
        return json.load(fh)


def part_px(meta, name):
    """A frame part's rect on the canvas, image pixels (x0, y0, x1, y1)."""
    x, y, w, h = meta["parts"][name]
    ox, oy, px = meta["origin"][0], meta["origin"][1], meta["px"]
    return (round(ox + x * px), round(oy + y * px), round(ox + (x + w) * px), round(oy + (y + h) * px))


EMPTY_BAR_ALPHA, EMPTY_BAR_RGB = 0.7, (0.03, 0.03, 0.03)


def empty_bar(wood, mask, health, frame="easyframes"):
    """Scene variant for health < 1: right of the fill the bar is a dark, partly see-through background."""
    if health >= 1:
        return wood, mask
    if "hires" in SCENES[frame]:
        meta = hires_meta(frame)
        x0, y0, x1, y1 = part_px(meta, "box" if "box" in meta["parts"] else "health")
    else:
        x0, y0, x1, y1 = SCENES[frame]["bar"]
    xe = round(x0 + (x1 - x0) * max(0.0, health))
    wood, mask = wood.copy(), mask.copy()
    wood[y0:y1, xe:x1] = EMPTY_BAR_RGB
    mask[y0:y1, xe:x1] = EMPTY_BAR_ALPHA
    return wood, mask


def load_scene(frame="easyframes"):
    sc = SCENES[frame]
    if "hires" in sc:
        path = os.path.join(HIRES_DIR, f"{frame}.png")
        if not os.path.exists(path):
            meta = hires_meta(frame)
            return _no_art(path, meta["W"], meta["H"])
        rgba = np.asarray(Image.open(path).convert("RGBA"), dtype=np.float32) / 255
        return np.ascontiguousarray(rgba[..., :3]), np.ascontiguousarray(rgba[..., 3])
    wood_path = os.path.join(SCENE_DIR, sc["still"])
    if not os.path.exists(wood_path):
        return _no_art(wood_path, *STILL_SIZE)
    wood = np.asarray(Image.open(wood_path).convert("RGB"), dtype=np.float32) / 255
    mask = build_art_mask_blizzard(wood) if frame == "blizzard" else build_art_mask(wood)
    mpath = os.path.join(SCENE_DIR, sc["mask"])
    m8 = (mask * 255 + 0.5).astype(np.uint8)
    try:
        same = np.array_equal(np.asarray(Image.open(mpath).convert("L")), m8)
    except OSError:
        same = False
    if not same:
        Image.fromarray(m8, "L").save(mpath)
    return wood, mask


def _blur(a, sigma):
    r = int(sigma * 3) + 1
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2)
    k = (k / k.sum()).astype(np.float32)
    for axis in (0, 1):
        pad = [(0, 0), (0, 0)]
        pad[axis] = (r, r)
        p = np.pad(a, pad, mode="reflect")
        n = a.shape[axis]
        a = sum(k[i] * (p[i : i + n] if axis == 0 else p[:, i : i + n]) for i in range(2 * r + 1))
    return a


def synth_bg(name, shape):
    h, w = shape
    rng = np.random.RandomState({"sand": 11, "snow": 22, "dark": 33, "wood": 44}[name])

    def noise(sigma):
        n = _blur(rng.standard_normal((h, w)).astype(np.float32), sigma)
        return n / (n.std() + 1e-6)

    if name == "wood":  # a dark, warm, grainy stand-in for the old scene's wood (hires scenes)
        base, fine, coarse, streak = (74, 52, 34), 3, 6, 8
    elif name == "sand":
        base, fine, coarse, streak = (215, 190, 140), 5, 7, 10
    elif name == "snow":
        base, fine, coarse, streak = (225, 232, 240), 2.5, 4, 3
    else:
        base, fine, coarse, streak = (25, 28, 30), 1.5, 2.5, 3
    val = fine * noise(1.5) + coarse * noise(14)
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    for _ in range(9):
        y0, slope, sw = rng.uniform(-40, h + 40), rng.uniform(-0.45, -0.1), rng.uniform(1.2, 3.5)
        d = ys - (y0 + slope * xs)
        mod = np.clip(0.5 + 0.5 * noise(25)[:, :], 0, 1)
        val = val + streak * np.exp(-d * d / (2 * sw * sw)) * mod
    rgb = np.array(base, np.float32)[None, None, :] + val[..., None]
    return np.clip(rgb / 255, 0, 1).astype(np.float32)


def make_backgrounds(names, wood, mask, hires=False):
    out = {}
    for n in names:
        if n == "wood" and not hires:
            out[n] = wood
        elif n in ("wood", "sand", "snow", "dark"):
            b = synth_bg(n, wood.shape[:2])
            out[n] = b * (1 - mask[..., None]) + wood * mask[..., None]
        else:
            sys.exit(f"unknown background '{n}' (wood, sand, snow, dark)")
    return out


# --------------------------------------------------------------------------------------------------
# Textures
# --------------------------------------------------------------------------------------------------


class TexCache:
    def __init__(self, addon_dir):
        self.dir = addon_dir
        self.mips = {}
        self.failed = {}  # name -> reason

    def path_for(self, f):
        if not isinstance(f, str):
            return None
        m = re.match(r"(?i)^interface[\\/]+addons[\\/]+[^\\/]+[\\/]+(.*)$", f)
        if not m:
            return None
        rel = m.group(1).replace("\\", "/")
        base = os.path.join(self.dir, rel)
        for cand in [base] if os.path.splitext(base)[1] else [base + ".tga", base + ".png"]:
            if os.path.isfile(cand):
                return cand
        return None

    def get(self, f):
        """Premultiplied RGBA float32 mip chain for a WoW texture path, or None (recorded as failed)."""
        key = f if isinstance(f, str) else repr(f)
        if key in self.mips:
            return self.mips[key]
        mips = None
        p = self.path_for(f)
        if p is None:
            self.failed[key] = "not an addon file" if isinstance(f, str) else "file ID"
            if isinstance(f, str) and re.match(r"(?i)^interface[\\/]+addons", f):
                self.failed[key] = "file missing"
        else:
            try:
                a = np.asarray(Image.open(p).convert("RGBA"), dtype=np.float32) / 255
                a[..., :3] *= a[..., 3:4]
                mips = [a]
            except Exception as e:  # noqa: BLE001
                self.failed[key] = f"unreadable ({e})"
        self.mips[key] = mips
        return mips

    @staticmethod
    def level(mips, k):
        while len(mips) <= k:
            a = mips[-1]
            h, w = a.shape[0] // 2 * 2, a.shape[1] // 2 * 2
            if h < 2 or w < 2:
                break
            a = a[:h, :w]
            mips.append((a[0::2, 0::2] + a[1::2, 0::2] + a[0::2, 1::2] + a[1::2, 1::2]) / 4)
        return mips[min(k, len(mips) - 1)]


def bilinear(arr, fx, fy, wrap_x, wrap_y):
    hh, ww = arr.shape[:2]
    x0 = np.floor(fx).astype(np.int32)
    y0 = np.floor(fy).astype(np.int32)
    tx = (fx - x0)[..., None]
    ty = (fy - y0)[..., None]
    x1, y1 = x0 + 1, y0 + 1
    if wrap_x:
        x0 %= ww
        x1 %= ww
    else:
        x0, x1 = np.clip(x0, 0, ww - 1), np.clip(x1, 0, ww - 1)
    if wrap_y:
        y0 %= hh
        y1 %= hh
    else:
        y0, y1 = np.clip(y0, 0, hh - 1), np.clip(y1, 0, hh - 1)
    top = arr[y0, x0] * (1 - tx) + arr[y0, x1] * tx
    bot = arr[y1, x0] * (1 - tx) + arr[y1, x1] * tx
    return top * (1 - ty) + bot * ty


def to_img_rect(rc, H):
    """WoW rect (l, r, t, b; y up) -> image rect (x0, y0, x1, y1; y down)."""
    l, r, t, b = rc
    return l, H - t, r, H - b


def render_layer(rec, tex, W, H):
    """Rasterise one texture record. Returns (x0, y0, premultiplied RGB (h,w,3), alpha (h,w)) or None."""
    x0, y0, x1, y1 = to_img_rect(rec["rect"], H)
    w, h = x1 - x0, y1 - y0
    if w < 0.05 or h < 0.05:
        return None
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    rot = rec["rot"] or 0.0
    c, s = math.cos(rot), math.sin(rot)
    ex = (abs(w * c) + abs(h * s)) / 2 + 1
    ey = (abs(w * s) + abs(h * c)) / 2 + 1
    bx0, bx1 = max(0, int(math.floor(cx - ex))), min(W, int(math.ceil(cx + ex)))
    by0, by1 = max(0, int(math.floor(cy - ey))), min(H, int(math.ceil(cy + ey)))
    clips = [to_img_rect(cr, H) for cr in rec["clips"]]
    for a, b, cc, d in clips:
        bx0, bx1 = max(bx0, int(math.floor(a))), min(bx1, int(math.ceil(cc)))
        by0, by1 = max(by0, int(math.floor(b))), min(by1, int(math.ceil(d)))
    if bx1 <= bx0 or by1 <= by0:
        return None
    xs = (np.arange(bx0, bx1, dtype=np.float32) + 0.5)[None, :]
    ys = (np.arange(by0, by1, dtype=np.float32) + 0.5)[:, None]

    # canvas pixel -> quad-local coordinates (rotation CCW on screen about the centre)
    dx, dyu = xs - cx, -(ys - cy)
    lx = dx * c + dyu * s
    ly = -dx * s + dyu * c
    cov = np.clip(np.minimum(np.minimum(lx + w / 2, w / 2 - lx), np.minimum(ly + h / 2, h / 2 - ly)) + 0.5, 0, 1)
    nxn, nyn = lx / w + 0.5, 0.5 - ly / h

    vc = rec["vc"]
    m = cov * float(rec["alpha"] * vc[3] * rec["ancAlpha"])
    if rec["color"] is not None:
        col = rec["color"]
        rgb = np.array([col[0], col[1], col[2]], np.float32) * float(col[3])
        a_tex = np.full(cov.shape, float(col[3]), np.float32)
        prem = np.broadcast_to(rgb, cov.shape + (3,))
    else:
        mips = tex.get(rec["file"])
        if mips is None:
            return None
        u0, u1, v0, v1 = rec["tc"]
        hh, ww = mips[0].shape[:2]
        sc = math.sqrt(max(abs(u1 - u0) * ww / w, 1e-6) * max(abs(v1 - v0) * hh / h, 1e-6))
        lvl = int(math.floor(math.log2(sc))) if sc >= 2 else 0
        arr = tex.level(mips, lvl)
        hh, ww = arr.shape[:2]
        u = u0 + (u1 - u0) * nxn
        v = v0 + (v1 - v0) * nyn
        samp = bilinear(
            arr, u * ww - 0.5, v * hh - 0.5, rec["wrapH"] in ("REPEAT", "MIRROR"), rec["wrapV"] in ("REPEAT", "MIRROR")
        )
        prem, a_tex = samp[..., :3], samp[..., 3]

    # masks: the portrait mask is a circle inscribed in its rect (1 px soft edge); an addon mask texture is sampled
    # (its alpha), stretched over its rect, edges clamped (CLAMP) or black outside (CLAMPTOBLACK*)
    for mk in rec["masks"]:
        mx0, my0, mx1, my1 = to_img_rect(mk["rect"], H)
        rx, ry = (mx1 - mx0) / 2, (my1 - my0) / 2
        if rx <= 0 or ry <= 0:
            continue
        mips = tex.get(mk["file"]) if tex.path_for(mk["file"]) else None
        if mips is None:
            d = np.hypot((xs - (mx0 + mx1) / 2) / rx, (ys - (my0 + my1) / 2) / ry)
            m = m * np.clip((1 - d) * min(rx, ry) + 0.5, 0, 1)
            continue
        arr = mips[0]
        hh, ww = arr.shape[:2]
        u, v = (xs - mx0) / (mx1 - mx0), (ys - my0) / (my1 - my0)
        u, v = np.broadcast_to(u, m.shape), np.broadcast_to(v, m.shape)
        ma = bilinear(arr[..., 3:4], u * ww - 0.5, v * hh - 0.5, False, False)[..., 0]
        if str(mk["wrapH"] or "").upper() != "CLAMP":
            ma = ma * ((u >= 0) & (u <= 1) & (v >= 0) & (v <= 1))
        m = m * ma
    # clip rects of clipping ancestors
    for a, b, cc, d in clips:
        m = m * np.clip(np.minimum(np.minimum(xs - a, cc - xs), np.minimum(ys - b, d - ys)) + 0.5, 0, 1)

    p = prem * np.array(vc[:3], np.float32) * m[..., None]
    return bx0, by0, p.astype(np.float32), (a_tex * m).astype(np.float32)


def blend_into(canvas, layer, mode):
    x0, y0, p, a = layer
    h, w = a.shape
    sl = canvas[y0 : y0 + h, x0 : x0 + w]
    if mode == "ADD":
        sl += p
    else:  # BLEND (and anything unknown)
        sl *= (1 - a)[..., None]
        sl += p
    np.clip(sl, 0, 1, out=sl)  # the GPU clamps every blend step


def composite(base, mask, layers):
    """layers: sorted list of (is_background_strata, mode, layer). Effects in the BACKGROUND strata sit
    behind the frame art: it is pasted back from the clean still before everything else is drawn."""
    canvas = base.copy()
    for bgs, mode, layer in layers:
        if bgs:
            blend_into(canvas, layer, mode)
    canvas = canvas * (1 - mask[..., None]) + base * mask[..., None]
    for bgs, mode, layer in layers:
        if not bgs:
            blend_into(canvas, layer, mode)
    return np.clip(canvas, 0, 1)


# The client's fonts aren't loose files: drawn with Windows stand-ins of a similar cut (Friz Quadrata -> Georgia
# Bold, Arial Narrow -> Arial Narrow Bold). Close enough to judge size, outline and placement, not the letterforms.
FONT_STANDINS = {"frizqt__.ttf": "georgiab.ttf", "arialn.ttf": "ARIALNB.TTF"}
WIN_FONTS = os.path.join(os.environ.get("WINDIR", ""), "Fonts")


def draw_texts(canvas, texts, H):
    """Draw the dump's font strings over the composite (float RGB array), outlined as their flags say."""
    if not texts:
        return canvas
    from PIL import ImageFont

    h, w = canvas.shape[:2]
    over = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    for t in texts:
        name = os.path.basename(str(t["font"] or "").replace("\\", "/")).lower()
        path = os.path.join(WIN_FONTS, FONT_STANDINS.get(name, "georgiab.ttf"))
        try:
            font = ImageFont.truetype(path, max(4, int(round(t["size"]))))
        except OSError:
            font = ImageFont.load_default()
        flags = str(t["flags"]).upper()
        stroke = 2 if "THICK" in flags else (1 if "OUTLINE" in flags else 0)
        c = t["color"]
        a = max(0.0, min(1.0, float(t["alpha"]) * float(c[3] if len(c) > 3 and c[3] is not None else 1)))
        fill = tuple(int(255 * float(v)) for v in c[:3]) + (int(255 * a),)
        d.text(
            (t["x"], H - t["y"]),
            str(t["text"]),
            font=font,
            fill=fill,
            anchor="mm",
            stroke_width=stroke,
            stroke_fill=(0, 0, 0, int(255 * a)),
        )
    o = np.asarray(over, np.float32) / 255
    al = o[..., 3:4]
    return canvas * (1 - al) + o[..., :3] * al


# --------------------------------------------------------------------------------------------------
# Lua side
# --------------------------------------------------------------------------------------------------


def parse_toc(addon_dir):
    tocs = glob.glob(os.path.join(addon_dir, "*.toc"))
    if not tocs:
        sys.exit(f"no .toc in {addon_dir}")
    want = os.path.join(addon_dir, os.path.basename(os.path.normpath(addon_dir)) + ".toc")
    toc = want if want in tocs else sorted(tocs)[0]
    files, saved, meta = [], [], {}
    with open(toc, encoding="utf-8-sig") as fh:
        for line in fh:
            line = line.strip()
            f = re.match(r"##\s*([\w-]+)\s*:\s*(.*)$", line)
            if f:
                meta[f.group(1)] = f.group(2).strip()
            m = re.match(r"##\s*SavedVariables(?:PerCharacter)?\s*:\s*(.*)$", line, re.I)
            if m:
                saved += [v.strip() for v in m.group(1).split(",") if v.strip()]
            elif line and not line.startswith("#") and line.lower().endswith(".lua"):
                files.append(line.replace("\\", "/"))
    return os.path.splitext(os.path.basename(toc))[0], files, saved, meta


def to_lua(lua, v):
    if isinstance(v, dict):
        t = lua.table()
        for k, x in v.items():
            t[k] = to_lua(lua, x)
        return t
    if isinstance(v, (list, tuple)):
        return lua.table(*[to_lua(lua, x) for x in v])
    return v


def parse_value(s):
    if s.lower() in ("true", "false"):
        return s.lower() == "true"
    try:
        return int(s)
    except ValueError:
        pass
    try:
        return float(s)
    except ValueError:
        return s


def build_db(args):
    db = json.loads(args.db) if args.db else {}
    for kv in args.set or []:
        if "=" not in kv:
            sys.exit(f"--set expects key=value, got '{kv}'")
        k, v = kv.split("=", 1)
        d = db
        parts = k.split(".")  # off.fire=true -> {"off": {"fire": true}}
        for p in parts[:-1]:
            d = d.setdefault(p, {})
        d[parts[-1]] = parse_value(v)
    return db


def lua_list(t, n=None):
    n = len(t) if n is None else n
    return [t[i] for i in range(1, n + 1)]


def convert(rec):
    return {
        "file": rec["file"],
        "color": lua_list(rec["color"], 4) if rec["color"] is not None else None,
        "wrapH": rec["wrapH"],
        "wrapV": rec["wrapV"],
        "blend": rec["blend"] or "BLEND",
        "vc": lua_list(rec["vc"], 4),
        "alpha": rec["alpha"],
        "ancAlpha": rec["ancAlpha"],
        "rot": rec["rot"],
        "tc": lua_list(rec["tc"], 4),
        "rect": lua_list(rec["rect"], 4),
        "masks": [
            {"rect": lua_list(m, 4), "file": m["file"], "wrapH": m["wrapH"], "wrapV": m["wrapV"]}
            for m in lua_list(rec["masks"])
        ],
        "clips": [lua_list(c, 4) for c in lua_list(rec["clips"])],
        "strata": rec["strata"],
        "level": rec["level"],
        "layer": rec["layer"],
        "sub": rec["sub"],
        "order": rec["order"],
    }


def sort_key(r):
    return (STRATA.get(r["strata"], 2), r["level"], LAYERS.get(r["layer"], 2), r["sub"], r["order"])


def strip_codes(s):
    return re.sub(r"\|c[0-9a-fA-F]{8}|\|r", "", s)


def run_school(args, school, wanted, on_capture):
    """Fresh Lua state, load the addon, run the scenario, call on_capture(n, dump) at each wanted step."""
    lua = LuaRuntime(unpack_returned_tuples=True)
    loader = lua.eval("function(src, name) return assert(loadstring(src, name)) end")
    with open(STUB, encoding="utf-8") as fh:
        loader(fh.read(), "@preview_stub.lua")()
    with open(SCENE_LUA, encoding="utf-8") as fh:
        loader(fh.read(), "@preview_scenes.lua")()
    PV = lua.globals().PV
    opts = {
        "W": 560,
        "H": 280,
        "health": args.health,
        "frame": args.frame,
        "scale": args.frame_scale,
        "late": args.late,
    }
    if "hires" in SCENES[args.frame]:
        meta = hires_meta(args.frame)
        opts.update({"W": meta["W"], "H": meta["H"], "hires": meta, "build": HIRES[args.frame]})
    PV.scene(to_lua(lua, opts))

    name, files, saved, meta = parse_toc(args.addon)
    for k, v in meta.items():
        PV.meta[k] = v
    ns = lua.table()
    for f in files:
        p = os.path.join(args.addon, f)
        if not os.path.isfile(p):
            print(f"  warning: {f} is listed in the .toc but missing", file=sys.stderr)
            continue
        with open(p, encoding="utf-8-sig") as fh:
            PV.loadFile(f, fh.read(), name, ns)

    db = build_db(args)
    for var in (saved or [name + "DB"])[:1]:
        PV.setSaved(var, to_lua(lua, db))
    PV.fire("ADDON_LOADED", name)
    PV.fire("PLAYER_LOGIN")
    PV.fire("PLAYER_ENTERING_WORLD", False, False)

    acts = args.do or [f"0:test {school}" + (" burst" if args.burst else " big" if args.big else "")]
    last_t = 0.0
    for a in acts:
        m = re.match(r"^\s*(\d+(?:\.\d+)?)\s*:(.*)$", a)
        t, text = (float(m.group(1)), m.group(2).strip()) if m else (0.0, a.strip())
        PV.addAction(t, text.replace("{school}", school))
        last_t = max(last_t, t)

    for n in range(0, max(wanted) + 1):
        PV.step(n, name)
        if n in wanted:
            on_capture(n, PV.dump())
    errors = [str(e) for e in lua_list(PV.errors)]
    printed = [strip_codes(str(p)) for p in lua_list(PV.printed)]
    return errors, printed


# --------------------------------------------------------------------------------------------------
# Output
# --------------------------------------------------------------------------------------------------


def crop_scale(img_f, scale):
    im = Image.fromarray((np.clip(img_f, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB").crop(tuple(CROP))
    return im.resize((im.width * scale, im.height * scale), Image.NEAREST)


def label_strip(width, text, h=14):
    strip = Image.new("RGB", (width, h), (20, 20, 24))
    ImageDraw.Draw(strip).text((4, 1), text, fill=(225, 225, 230))
    return strip


def contact_sheet(rows, scale):
    """rows: list of (row_label, [(col_label, PIL image)])."""
    cw, ch = rows[0][1][0][1].size
    ncol = max(len(r[1]) for r in rows)
    gap, lab = 4, 14
    sheet = Image.new("RGB", (ncol * (cw + gap) + gap, len(rows) * (ch + lab + gap) + gap), (45, 45, 52))
    for ri, (rl, cells) in enumerate(rows):
        for ci, (cl, im) in enumerate(cells):
            x, y = gap + ci * (cw + gap), gap + ri * (ch + lab + gap)
            sheet.paste(label_strip(cw, f"{rl}  t={cl}s"), (x, y))
            sheet.paste(im, (x, y + lab))
    return sheet


def fmt_t(t):
    return f"{t:g}"


def write_gif(path, frames, fps=30):
    pal = [f.convert("P", palette=Image.ADAPTIVE, colors=200) for f in frames]
    pal[0].save(path, save_all=True, append_images=pal[1:], duration=int(round(1000 / fps)), loop=0, disposal=1)


def write_mp4(path, frames, fps=30):
    ff = shutil.which("ffmpeg")
    if not ff:
        return False
    w, h = frames[0].size
    cmd = [
        ff,
        "-y",
        "-loglevel",
        "error",
        "-f",
        "rawvideo",
        "-pix_fmt",
        "rgb24",
        "-s",
        f"{w}x{h}",
        "-r",
        str(fps),
        "-i",
        "-",
        "-c:v",
        "libx264",
        "-pix_fmt",
        "yuv420p",
        "-crf",
        "16",
        path,
    ]
    p = subprocess.run(cmd, input=b"".join(f.tobytes() for f in frames), capture_output=True)
    return p.returncode == 0


# --------------------------------------------------------------------------------------------------


def main():
    ap = argparse.ArgumentParser(description="Offline preview renderer for the Dynamic Damage addon")
    ap.add_argument(
        "--school", default="fire", help="physical|holy|fire|nature|frost|shadow|arcane|all (comma list ok)"
    )
    ap.add_argument("--times", default="0.05,0.15,0.4,0.8,1.5,2.5", help="capture times in seconds, comma separated")
    ap.add_argument("--bg", default="wood", help="wood,sand,snow,dark (comma separated)")
    ap.add_argument("--out", default=os.path.join(HERE, "preview_out"))
    ap.add_argument("--addon", default=ADDON_DIR_DEFAULT, help="addon folder (default: the real one)")
    ap.add_argument(
        "--do", action="append", help="scenario step, [seconds:]slash text, e.g. 0.7:test fire (repeatable)"
    )
    ap.add_argument("--set", action="append", help="SavedVariables override key=value (repeatable; a.b=1 nests)")
    ap.add_argument("--db", help="SavedVariables override as a JSON object")
    ap.add_argument("--health", type=float, default=1.0, help="health bar fill fraction 0..1")
    ap.add_argument(
        "--frame",
        default="easyframes",
        choices=sorted(SCENES),
        help="player frame: easyframes (wood.png, from a clip) or blizzard (blizzard.png, the default frame)",
    )
    ap.add_argument(
        "--frame-scale",
        type=float,
        default=1.0,
        help="PlayerFrame's own scale (Edit Mode size; 2 = 200%%): the art stays put, the numbers change",
    )
    ap.add_argument(
        "--late",
        action="store_true",
        help="a suite scene's frame appears at PLAYER_ENTERING_WORLD (PlayerFrame shown until then), "
        "as EllesmereUI's and FlareUI's do",
    )
    ap.add_argument("--burst", action="store_true", help="default scenario: test <school> burst")
    ap.add_argument("--big", action="store_true", help="default scenario: test <school> big")
    ap.add_argument(
        "--gif", action="store_true", help="also write a 30 fps GIF (and MP4 if ffmpeg exists), 0..3.5 s, first bg"
    )
    ap.add_argument("--gif-seconds", type=float, default=3.5)
    ap.add_argument("--scale", type=int, default=2, help="upscale factor for crops, default 2")
    args = ap.parse_args()

    t_start = time.time()
    args.addon = os.path.abspath(args.addon)
    os.makedirs(args.out, exist_ok=True)
    schools = SCHOOLS if args.school == "all" else [s.strip() for s in args.school.split(",") if s.strip()]
    times = [float(x) for x in args.times.split(",") if x.strip()]
    bgs = [b.strip() for b in args.bg.split(",") if b.strip()]

    wood, mask = load_scene(args.frame)
    if "hires" in SCENES[args.frame]:
        CROP[:] = hires_meta(args.frame)["crop"]
    wood, mask = empty_bar(wood, mask, args.health, args.frame)
    backgrounds = make_backgrounds(bgs, wood, mask, "hires" in SCENES[args.frame])
    tex = TexCache(args.addon)
    H, W = wood.shape[:2]

    sheet_rows_all = []
    exit_code = 0
    for school in schools:
        t0 = time.time()
        wanted = {}  # step -> {"sheet": [times], "gif": bool}
        for t in times:
            wanted.setdefault(int(round(t * FPS_STEP)), {"times": [], "gif": False})["times"].append(t)
        gif_steps = []
        if args.gif:
            for k in range(int(round(args.gif_seconds * 30)) + 1):
                n = 2 * k
                wanted.setdefault(n, {"times": [], "gif": False})["gif"] = True
                gif_steps.append(n)
        images = {}  # (bg, t) -> PIL crop
        gif_frames = {}  # n -> PIL crop

        def on_capture(n, dump):
            info = wanted[n]
            recs = sorted((convert(dump["recs"][i]) for i in range(1, len(dump["recs"]) + 1)), key=sort_key)
            texts = [
                {
                    **{k: dump["texts"][i][k] for k in ("text", "font", "size", "flags", "alpha", "x", "y")},
                    "color": lua_list(dump["texts"][i]["color"], 4),
                }
                for i in range(1, len(dump["texts"]) + 1)
            ]
            layers = []
            for r in recs:
                lay = render_layer(r, tex, W, H)
                if lay is not None:
                    layers.append((STRATA.get(r["strata"], 2) == 0, r["blend"], lay))
            for bg_name in bgs:
                if not info["times"] and not (info["gif"] and bg_name == bgs[0]):
                    continue
                img = draw_texts(composite(backgrounds[bg_name], mask, layers), texts, H)
                crop = crop_scale(img, args.scale)
                for t in info["times"]:
                    images[(bg_name, t)] = crop
                if info["gif"] and bg_name == bgs[0]:
                    gif_frames[n] = crop
            for t in info["times"]:
                nbg = sum(1 for g in layers if g[0])
                bad = sorted(tex.failed)
                print(
                    f"[{school}] t={t:g}s visible={len(recs)} (background-strata {nbg}, drawn {len(layers)}) "
                    f"unanchored={dump['unresolved']} atlas-skipped={dump['atlas']}"
                    + (f" FAILED-TEXTURES={bad}" if bad else "")
                )

        errors, printed = run_school(args, school, set(wanted), on_capture)
        for e in errors:
            print(f"[{school}] LUA ERROR {e}", file=sys.stderr)
            exit_code = 1
        for p in printed:
            print(f"[{school}] addon print: {p}")

        for (bg_name, t), im in images.items():
            im.save(os.path.join(args.out, f"{school}_{bg_name}_{fmt_t(t)}.png"))
        rows = [(bg_name, [(fmt_t(t), images[(bg_name, t)]) for t in times]) for bg_name in bgs]
        contact_sheet([(f"{school}/{r[0]}" if len(schools) > 1 else r[0], r[1]) for r in rows], args.scale).save(
            os.path.join(args.out, f"{school}_sheet.png")
        )
        sheet_rows_all.append((school, rows[0][1]))
        if args.gif and gif_frames:
            frames = [gif_frames[n] for n in gif_steps]
            write_gif(os.path.join(args.out, f"{school}.gif"), frames)
            mp4 = write_mp4(os.path.join(args.out, f"{school}.mp4"), frames)
            print(f"[{school}] wrote {school}.gif" + (" and .mp4" if mp4 else ""))
        print(f"[{school}] done in {time.time() - t0:.1f}s")

    if len(schools) > 1:
        contact_sheet(sheet_rows_all, args.scale).save(
            os.path.join(args.out, f"{'all' if args.school == 'all' else 'multi'}_sheet.png")
        )
    print(f"sheets in {args.out} ({time.time() - t_start:.1f}s total)")
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
