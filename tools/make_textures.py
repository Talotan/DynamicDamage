# SPDX-License-Identifier: GPL-3.0-or-later
"""Generate Dynamic Damage's own effect textures (licence-clean, reproducible).

uv run --with pillow --with numpy python -I tools/make_textures.py [out_dir] [--only=bar_hole,halo]

Every texture is white/neutral or baked in colour as noted; the addon tints with SetVertexColor.
Sizes are powers of two (the client wants them). Seeded, so reruns give identical files.
"""

import math
import os
import random
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
ONLY = {n for a in sys.argv[1:] if a.startswith("--only=") for n in a[7:].split(",") if n}  # none = all
OUT = ARGS[0] if ARGS else os.path.join(os.path.dirname(__file__), "..", "media")
SS = 4  # supersampling for drawn shapes

# The halo/shade silhouette, in portrait units (P), origin = the art box's top-left, y down.
# Must match HALO in Fx.lua: the texture covers [-MX, A+MX] x [-MY, 1+MY].
MX, MY = 0.55, 0.55
# One set per frame look (the `sil` suffix in Fx.lua's PROFILES): (bar end A, band top, band bottom, disc radius,
# band overhang past A). EasyFrames: the band is the bars, the ring ends at the portrait's edge. Blizzard's Forever
# frame (1.60.1 screenshot, P = 74 px; bar end 3.12P from /dd geo in game): the name box sits on top of the bars, so
# the band starts at its top (0.11P) and ends at the border under the mana bar (0.92P); the ring reaches 0.545P from
# the centre and the bronze border 0.08P past the bar's end, so the glow's bright edge clears both.
# "-bar": no portrait (EnhanceQoL, FlareUI's modern look) or a square one flush with the bars (EllesmereUI): just the
# band, the art box's full height from its left end (a sixth value: where the band starts; no disc).
SILHOUETTES = {
    "": (3.4, 0.2, 0.86, 0.5, 0.0),
    "-b": (3.12, 0.11, 0.92, 0.545, 0.08),
    "-bar": (4.5, 0.0, 1.0, None, 0.0, 0.0),
}
# The level badge mask: white, a soft hole of radius 1/BADGE_Q of the width. Must match BADGE_Q in Fx.lua.
BADGE_Q = 48


def save(img, name):
    path = os.path.join(OUT, name)
    img.save(path)
    print(f"{name:18s} {img.size[0]}x{img.size[1]}")


def rgba(alpha, rgb=(1.0, 1.0, 1.0)):
    a = np.clip(alpha, 0, 1)
    h, w = a.shape
    out = np.zeros((h, w, 4), np.float32)
    rgb = np.asarray(rgb, np.float32)
    if rgb.ndim == 1:
        out[..., :3] = rgb
    else:
        out[..., :3] = rgb
    out[..., 3] = a
    return Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA")


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


# Silhouette: portrait disc + bar band, as a signed distance (negative inside) ------------------------------


def silhouette_sdf(w, h, sil):
    A_ASSUMED, BAR_TOP, BAR_BOT, RING, OVER = sil[:5]
    START = sil[5] if len(sil) > 5 else 0.5
    xs = np.linspace(-MX, A_ASSUMED + MX, w, dtype=np.float32)
    ys = np.linspace(-MY, 1 + MY, h, dtype=np.float32)
    x, y = np.meshgrid(xs, ys)
    # rounded box from the portrait centre (or the band's start) to the bar end (plus the frame's border past it)
    end = A_ASSUMED + OVER
    cx, cy = (START + end) / 2, (BAR_TOP + BAR_BOT) / 2
    hx, hy, r = (end - START) / 2, (BAR_BOT - BAR_TOP) / 2, 0.12
    qx, qy = np.abs(x - cx) - hx + r, np.abs(y - cy) - hy + r
    box = np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - r
    edge = np.minimum.reduce([x + MX, A_ASSUMED + MX - x, y + MY, 1 + MY - y])
    if RING is None:  # no portrait disc: the band alone
        return box, smooth(0.0, 0.18, edge)
    disc = np.hypot(x - 0.5, y - 0.5) - RING
    # smooth union, so the disc flows into the bar instead of meeting it at a corner
    k = 0.18
    hmix = np.clip(0.5 + 0.5 * (box - disc) / k, 0, 1)
    d = box * (1 - hmix) + disc * hmix - k * hmix * (1 - hmix)
    # fade to zero at the texture border so stretching never shows an edge
    return d, smooth(0.0, 0.18, edge)


def halo():
    for suffix, sil in SILHOUETTES.items():
        d, win = silhouette_sdf(512, 256, sil)
        out = np.where(d > 0, np.exp(-((np.maximum(d, 0) / 0.17) ** 1.25)), 1 - 0.55 * smooth(0, 0.18, -d))
        save(rgba(out * win), f"dd-halo{suffix}.tga")
        # a thin bright rim right on the outline: the "edge" of the aura
        rim = np.exp(-((np.abs(d - 0.03) / 0.05) ** 2))
        save(rgba(rim * win), f"dd-rim{suffix}.tga")


def shade():
    for suffix, sil in SILHOUETTES.items():
        d, win = silhouette_sdf(256, 128, sil)
        # Starts falling just inside the outline and drops quickly, then trails off in a long faint tail (0.13; it
        # was a flat core with a gaussian skirt). How far it spreads on screen is SHADE in Fx.lua.
        out = np.exp(-((np.maximum(d + 0.06, 0) / 0.24) ** 1.4))
        save(rgba(out * win, (0, 0, 0)), f"dd-shade{suffix}.tga")


# Drawn shapes -----------------------------------------------------------------------------------------------


def canvas(w, h):
    img = Image.new("RGBA", (w * SS, h * SS), (0, 0, 0, 0))
    return img, ImageDraw.Draw(img)


def down(img, w, h, blur: float = 0):
    img = img.resize((w, h), Image.Resampling.LANCZOS)
    if blur:
        img = img.filter(ImageFilter.GaussianBlur(blur))
    return img


def glow_under(img, radius, strength=0.6):
    """Add a soft bloom of the image under itself (for ADD textures)."""
    a = np.asarray(img, np.float32) / 255
    b = np.asarray(img.filter(ImageFilter.GaussianBlur(radius)), np.float32) / 255
    out = a.copy()
    out[..., 3] = np.clip(a[..., 3] + b[..., 3] * strength, 0, 1)
    rgbw = np.where(a[..., 3:] > 0.01, a[..., :3], b[..., :3])
    out[..., :3] = rgbw
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8), "RGBA")


def strand(draw, pts, width, body, light, dark, sc):
    """A shaded rope: dark outline, body, a highlight offset up-left."""
    p = [(x * sc, y * sc) for x, y in pts]
    draw.line(p, fill=dark, width=int(width * sc * 1.35), joint="curve")
    draw.line(p, fill=body, width=int(width * sc), joint="curve")
    hp = [(x - width * sc * 0.18, y - width * sc * 0.18) for x, y in p]
    draw.line(hp, fill=light, width=max(1, int(width * sc * 0.28)), joint="curve")


def thorn(draw, x, y, ang, length, base, fill, sc):
    ca, sa = math.cos(ang), math.sin(ang)
    px, py = -sa, ca
    tip = (x + ca * length, y + sa * length)
    a = (x + px * base, y + py * base)
    b = (x - px * base, y - py * base)
    draw.polygon([(v[0] * sc, v[1] * sc) for v in (a, tip, b)], fill=fill)


def leaf(draw, x, y, ang, length, fill, vein, sc):
    ca, sa = math.cos(ang), math.sin(ang)
    pts = []
    for i in range(13):
        t = i / 12
        w = math.sin(t * math.pi) * length * 0.32
        pts.append((x + ca * t * length - sa * w, y + sa * t * length + ca * w))
    for i in range(12, -1, -1):
        t = i / 12
        w = math.sin(t * math.pi) * length * 0.32
        pts.append((x + ca * t * length + sa * w, y + sa * t * length - ca * w))
    draw.polygon([(u * sc, v * sc) for u, v in pts], fill=fill)
    draw.line([(x * sc, y * sc), ((x + ca * length * 0.9) * sc, (y + sa * length * 0.9) * sc)], fill=vein, width=sc)


VINE = dict(body=(74, 92, 34, 255), light=(150, 176, 74, 255), dark=(22, 28, 8, 255))
THORN = (196, 186, 140, 255)
LEAF = (64, 96, 28, 255)
LEAF_VEIN = (120, 150, 60, 255)


VINE_LEN = 16  # dd-vine.png's length in vine heights (Schools.lua's VINE_LEN)
VINE_PERIOD = 256  # px (4 vine heights): the body repeats exactly this often (Schools.lua's VINE_PERIOD)


def vine():
    """One whole vine (1024x64, VINE_LEN heights long). Both ends thin to a point and curl down toward the texture's
    bottom edge, which Schools.lua lays on the frame, so each end dives behind the frame instead of stopping in a
    cut. Between the tapers the body (two twisting strands, thorns, leaves) repeats every VINE_PERIOD px, so the vine
    can be drawn as two pieces of any whole number of periods that meet without a seam. BLEND, colour baked."""
    rnd = random.Random(11)
    w, h = 1024, 64
    img, draw = canvas(w, h)
    head, head_len = 12, 96  # left end
    tip_end, tip_len = w - 12, 170  # right end: the leading tip, a longer taper

    def taper(x):  # 1 along the body, 0 at either end
        return smooth(0.0, 1.0, (x - head) / head_len) * smooth(0.0, 1.0, (tip_end - x) / tip_len)

    def dive(x):  # the ends curl down onto the frame side
        return 22 * (1 - taper(x)) ** 1.6

    xs = np.arange(head, tip_end, 1.0)
    for amp, per, ph, wid in [(8, 128, 0.0, 13), (7, 256, 2.0, 10)]:
        tp = taper(xs)
        ys = h / 2 + dive(xs) + amp * tp * np.sin(2 * math.pi * xs / per + ph)
        rad = (wid / 2) * (0.12 + 0.88 * tp ** 0.8)
        for k, off, col in [(1.35, 0.0, VINE["dark"]), (1.0, 0.0, VINE["body"]), (0.28, -0.18, VINE["light"])]:
            for x, y, r in zip(xs, ys, rad):
                rr = r * k
                o = off * r * 2
                d_ = (x + o - rr) * SS, (y + o - rr) * SS, (x + o + rr) * SS, (y + o + rr) * SS
                draw.ellipse(d_, fill=col)
    # thorns and leaves: one period's worth, repeated, left out where the vine thins
    thorns = [(rnd.uniform(0, VINE_PERIOD), i % 3 != 2, rnd.uniform(-0.6, 0.6), rnd.uniform(14, 20))
              for i in range(9)]  # two in three point away from the frame, where they show
    leaves = [(rnd.uniform(0, VINE_PERIOD), rnd.choice([-1, 1]) * rnd.uniform(0.6, 1.2)) for _ in range(3)]
    for rep in range(w // VINE_PERIOD + 1):
        off = rep * VINE_PERIOD
        for bx, up, jit, ln in thorns:
            x = bx + off
            if not head <= x <= tip_end or taper(x) < 0.7:
                continue
            tp = float(taper(x))
            y = h / 2 + float(dive(x)) + 9 * tp * math.sin(2 * math.pi * x / 128)
            thorn(draw, x, y + (-7 if up else 7) * tp, (-math.pi / 2 if up else math.pi / 2) + jit, ln * tp, 4.2 * tp,
                  THORN, SS)
        for bx, ang in leaves:
            x = bx + off
            if not head <= x <= tip_end or taper(x) < 0.9:
                continue
            leaf(draw, x, h / 2 + 9 * math.sin(2 * math.pi * x / 128), ang, 24, LEAF, LEAF_VEIN, SS)
    save(down(img, w, h), "dd-vine.png")


def periodic_noise(w, h, rnd, octaves=4, base=4):
    """Tileable (horizontally and vertically) value noise via random Fourier phases."""
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    out = np.zeros((h, w), np.float32)
    amp = 1.0
    for o in range(octaves):
        f = base * (2 ** o)
        for _ in range(6):
            kx = rnd.randint(-f, f)
            ky = rnd.randint(-max(1, f * h // w), max(1, f * h // w))
            ph = rnd.random() * 2 * math.pi
            out += amp * np.cos(2 * math.pi * (kx * xs / w + ky * ys / h) + ph)
        amp *= 0.5
    out -= out.min()
    return out / out.max()


def drip():
    w, h = 32, 64
    img, d = canvas(w, h)
    cx = w / 2
    pts = []
    for i in range(41):  # teardrop: point at top, round at bottom
        t = i / 40
        y = 6 + t * 50
        r = 11 * math.sin(min(1, t * 1.15) * math.pi * 0.62) if t < 0.86 else 11 * math.sqrt(max(0, 1 - ((t - 0.86) / 0.14) ** 2) )
        pts.append((cx + r, y))
    pts += [(2 * cx - x, y) for x, y in reversed(pts)]
    # a dark rim: the drop against snow or sand was hue alone
    d.polygon([(x * SS, y * SS) for x, y in pts], fill=(150, 190, 40, 245), outline=(40, 58, 4, 255), width=3 * SS)
    d.ellipse([(cx - 6) * SS, 40 * SS, (cx - 1) * SS, 48 * SS], fill=(235, 255, 170, 255))
    save(down(img, w, h, 0.4), "dd-drip.tga")


def band_fade(h):
    """1 at the top/bottom edges, ~0.15 through the middle: keeps the bar's numbers clear."""
    ys = np.arange(h, dtype=np.float32)[:, None]
    return 1 - 0.85 * np.exp(-(((ys - h / 2) / (0.22 * h)) ** 2))


def rot():
    rnd = random.Random(5)
    w, h = 256, 64
    n = periodic_noise(w, h, rnd, 4, 3)
    a = smooth(0.45, 0.75, n)
    speck = smooth(0.82, 0.9, periodic_noise(w, h, random.Random(9), 2, 12))
    col = np.zeros((h, w, 3), np.float32)
    col[...] = (0.16, 0.10, 0.04)  # necrotic brown-black
    col = col * (1 - speck[..., None]) + np.array((0.62, 0.58, 0.12)) * speck[..., None]  # sickly specks
    save(rgba(np.maximum(a * 0.95, speck * 0.8) * band_fade(h), col), "dd-rot.png")


def smoke():
    rnd = random.Random(3)
    w, h = 256, 64
    n = periodic_noise(w, h, rnd, 5, 2)
    a = smooth(0.35, 0.85, n)
    save(rgba(a * band_fade(h)), "dd-smoke.png")


ICE_LIGHT, ICE_SHADE, ICE_LINE = (225, 245, 255, 235), (110, 160, 215, 235), (16, 36, 76, 255)


def shard():
    """A 4-row atlas (64x64 each): sliver, chunk, triangle, small chunk. Opaque, outlined: reads on snow."""
    w, h = 64, 256
    img, d = canvas(w, h)
    shapes = [
        [(32, 3), (40, 30), (34, 61), (26, 34)],
        [(30, 6), (52, 22), (46, 54), (16, 58), (12, 26)],
        [(32, 4), (58, 56), (8, 52)],
        [(28, 16), (46, 22), (44, 46), (20, 48)],
    ]
    for row, pts in enumerate(shapes):
        oy = row * 64
        p = [(x, y + oy) for x, y in pts]
        cx = sum(x for x, _ in p) / len(p)
        cy = sum(y for _, y in p) / len(p)
        d.polygon([(x * SS, y * SS) for x, y in p], fill=ICE_LINE)
        inner = [(cx + (x - cx) * 0.76, cy + (y - cy) * 0.76) for x, y in p]
        half = len(inner) // 2 + 1
        d.polygon([(x * SS, y * SS) for x, y in inner], fill=ICE_SHADE)
        d.polygon([(x * SS, y * SS) for x, y in inner[:half] + [(cx, cy)]], fill=ICE_LIGHT)
        gx, gy = inner[0]
        d.line([(gx * SS, gy * SS), (cx * SS, cy * SS)], fill=(255, 255, 255, 255), width=int(1.4 * SS))
    save(down(img, w, h), "dd-shard.tga")


def tentacle():
    """A fat, ridged void tentacle with ivory hooked claws. 128x256, drawn at 1:2.
    Base at the bottom; the game shows the tip end first, so the upper half stays thick."""
    w, h = 128, 256
    img, d = canvas(w, h)
    n = 140
    pts, rad = [], []
    for i in range(n):
        t = i / (n - 1)
        x = w / 2 + 14 * math.sin(t * math.pi * 1.2) - 10 * t
        y = h - 6 - t * (h - 30)
        pts.append((x, y))
        rad.append(5 + 20 * (1 - t) ** 0.6)
    tx, ty = pts[-1]
    for i in range(1, 22):  # the curl at the tip
        a = i / 21 * math.pi * 1.3
        pts.append((tx - 9 + 9 * math.cos(a), ty - 9 * math.sin(a) * 0.9))
        rad.append(max(1.5, 5 * (1 - i / 24)))
    outline, rim, body, seg = (14, 3, 24, 255), (150, 90, 225, 255), (44, 12, 72, 255), (25, 5, 45, 255)
    claws = [(i, 1 if (i // 22) % 2 else -1) for i in range(10, n - 20, 22)]

    def claw(i, side, fill, grow):
        # a curved hook leaning toward the tip: a fan of points bending from sideways to upward
        x, y = pts[i]
        r = rad[i]
        L = r * 1.5 + 9 + grow
        bx = x + side * r * 0.85
        base_w = r * 0.5 + 2.5 + grow * 0.5
        outer, inner = [], []
        for k in range(9):
            u = k / 8
            ang = 0.1 + 0.9 * u * u  # leaves sideways, hooks up toward the tip
            px = bx + side * L * u * math.cos(ang)
            py = y - L * u * math.sin(ang)
            half = base_w * (1 - u) ** 1.2
            outer.append((px, py - half))
            inner.append((px, py + half))
        poly = outer + inner[::-1]
        d.polygon([(px * SS, py * SS) for px, py in poly], fill=fill)

    for i, side in claws:
        claw(i, side, outline, 1.5)
    for (x, y), r in zip(pts, rad):
        d.ellipse([(x - r - 1.5) * SS, (y - r - 1.5) * SS, (x + r + 1.5) * SS, (y + r + 1.5) * SS], fill=outline)
    for (x, y), r in zip(pts, rad):
        d.ellipse([(x - r + 1.8) * SS, (y - r) * SS, (x + r) * SS, (y + r) * SS], fill=rim)
    for (x, y), r in zip(pts, rad):
        d.ellipse([(x - r) * SS, (y - r) * SS, (x + r - 2.4) * SS, (y + r) * SS], fill=body)
    for i in range(6, n, 9):  # ridges across the body
        x, y = pts[i]
        r = rad[i]
        d.arc([(x - r * 0.9) * SS, (y - r * 0.5) * SS, (x + r * 0.7) * SS, (y + r * 0.5) * SS], 200, 340,
              fill=seg, width=int(2 * SS))
    for i, side in claws:
        claw(i, side, (220, 205, 170, 255), 0)
    save(down(img, w, h), "dd-tentacle.tga")


def rays():
    rnd = random.Random(31)
    n = 256
    img, d = canvas(n, n)
    c = n / 2
    k = 14
    for i in range(k):
        t = (i + rnd.uniform(-0.2, 0.2)) / k * 2 * math.pi
        ln = n * (0.30 + 0.18 * rnd.random()) * (1.0 if i % 2 == 0 else 0.7)
        tip = (c + ln * math.cos(t), c + ln * math.sin(t))
        a = (c + 16 * math.cos(t + math.pi / 2), c + 16 * math.sin(t + math.pi / 2))
        b = (c + 16 * math.cos(t - math.pi / 2), c + 16 * math.sin(t - math.pi / 2))
        d.polygon([(a[0] * SS, a[1] * SS), (tip[0] * SS, tip[1] * SS), (b[0] * SS, b[1] * SS)],
                  fill=(255, 255, 255, 235))
    d.ellipse([(c - 18) * SS, (c - 18) * SS, (c + 18) * SS, (c + 18) * SS], fill=(255, 255, 255, 255))
    save(glow_under(down(img, n, n), 4, 0.8), "dd-rays.tga")


def lance():
    """A spear of light pointing down: a shaft with a hard diamond head (3x the shaft) and a hot core."""
    w, h = 32, 256
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    t = ys / (h - 1)  # 0 top (tail) .. 1 bottom (tip)
    shaft = 2.0 + 0.6 * t
    head0 = 0.72  # where the head starts
    u = np.clip((t - head0) / (1 - head0), 0, 1)
    headw = np.where(u < 0.35, u / 0.35, (1 - u) / 0.65) * 7.5
    halfw = np.where(t < head0, shaft, np.maximum(headw, 0.4))
    dx = np.abs(xs - (w - 1) / 2)
    core = smooth(halfw + 1.0, halfw - 0.6, dx)
    glow = np.exp(-((dx / (halfw * 2.0 + 1)) ** 2)) * 0.5
    tail = smooth(0.0, 0.5, t)
    a = np.maximum(core, glow) * tail
    save(rgba(a), "dd-lance.tga")


# Frost Ice: the portrait freezes over, cracks, shatters --------------------------------------------------------


def ice_disc():
    """Frosted ice over the whole portrait (masked round in game): matte and rough, not glassy. Grainy frost patches,
    thicker toward the rim, no glare. The level badge's corner stays clear. BLEND, colour baked."""
    rnd = random.Random(41)
    n = 128
    ys, xs = np.mgrid[0:n, 0:n].astype(np.float32)
    r = np.hypot(xs - (n - 1) / 2, ys - (n - 1) / 2) / (n / 2)
    patches = periodic_noise(n, n, rnd, 4, 3)
    fine = periodic_noise(n, n, rnd, 3, 16)
    grain = np.asarray(Image.fromarray((np.array([[rnd.random() for _ in range(n)] for _ in range(n)]) * 255)
                                       .astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.7)), np.float32) / 255
    a = 0.2 + 0.42 * smooth(0.5, 1.0, r) + 0.28 * smooth(0.45, 0.8, patches) + 0.18 * fine + 0.14 * (grain - 0.5)
    white = np.clip(0.2 + 0.45 * smooth(0.55, 1.0, r) + 0.35 * smooth(0.5, 0.85, patches) * fine, 0, 1)[..., None]
    col = np.array((0.58, 0.76, 0.94)) * (1 - white) + np.array((0.88, 0.95, 1.0)) * white
    save(rgba(np.clip(a, 0, 0.88) * (r < 1.02) * badge_clear(n, INNER), col), "dd-icedisc.tga")


def ice_crack():
    """Cracks across the frozen portrait: a spider web from an impact point up and right of centre. White lines
    with a dark navy edge so they read on the pale ice and on the face. BLEND."""
    rnd = random.Random(43)
    n = 128
    img, d = canvas(n, n)
    cx, cy = 74.0, 46.0
    lines = []
    for k in range(8):
        ang = k / 8 * 2 * math.pi + rnd.uniform(-0.25, 0.25)
        x, y, pts = cx, cy, [(cx, cy)]
        for _ in range(9):
            ang += rnd.uniform(-0.35, 0.35)
            step = rnd.uniform(8, 13)
            x, y = x + math.cos(ang) * step, y + math.sin(ang) * step
            pts.append((x, y))
        lines.append((pts, 2.0))
        j = rnd.randint(2, 4)  # a branch
        bx, by = pts[j]
        bang = ang + rnd.choice([-1, 1]) * rnd.uniform(0.6, 1.0)
        bpts = [(bx, by)]
        for _ in range(4):
            bang += rnd.uniform(-0.3, 0.3)
            bx, by = bx + math.cos(bang) * 9, by + math.sin(bang) * 9
            bpts.append((bx, by))
        lines.append((bpts, 1.4))
    for ring in (16, 33):  # web rings, broken
        pts = []
        for i in range(25):
            t = i / 24 * 2 * math.pi
            rr = ring * rnd.uniform(0.85, 1.15)
            pts.append((cx + rr * math.cos(t), cy + rr * math.sin(t)))
        for i in range(0, 24, 3):
            lines.append((pts[i:i + 2], 1.2))
    for pts, wdt in lines:
        d.line([(x * SS, y * SS) for x, y in pts], fill=(18, 40, 80, 255), width=int((wdt + 1.6) * SS), joint="curve")
    for pts, wdt in lines:
        d.line([(x * SS, y * SS) for x, y in pts], fill=(255, 255, 255, 255), width=int(wdt * SS), joint="curve")
    d.ellipse([(cx - 4) * SS, (cy - 4) * SS, (cx + 4) * SS, (cy + 4) * SS], fill=(255, 255, 255, 255))
    save(down(img, n, n), "dd-icecrack.tga")


RIME_FRAMES = 8


def rime_frames():
    """Rime creeping in from the bar's four edges: RIME_FRAMES rows (256x64 each), the frost thicker in each. Same
    noise and crystals in every row, so stepping through them reads as growth. Thick at the edges; the middle stays
    clear for the numbers."""
    rnd = random.Random(17)
    w, h = 256, 64
    aspect = 5.5  # the bar's width in bar heights: keeps the side frost as thick as the top and bottom
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    u, v = (xs + 0.5) / w * aspect, (ys + 0.5) / h
    dist = np.minimum.reduce([v, 1 - v, u, aspect - u])
    noise = periodic_noise(w, h, rnd, 3, 8)
    ticks = []
    for _ in range(12):  # crystals pointing inward from the edges
        side = rnd.random()
        if side < 0.42:
            x0, y0, ang = rnd.uniform(4, w - 4), 0.0, math.pi / 2
        elif side < 0.84:
            x0, y0, ang = rnd.uniform(4, w - 4), float(h), -math.pi / 2
        elif side < 0.92:
            x0, y0, ang = 0.0, rnd.uniform(6, h - 6), 0.0
        else:
            x0, y0, ang = float(w), rnd.uniform(6, h - 6), math.pi
        ticks.append((x0, y0, ang + rnd.uniform(-0.45, 0.45), rnd.uniform(0.4, 0.7)))
    rows = []
    for k in range(1, RIME_FRAMES + 1):
        t = k / RIME_FRAMES
        reach = 0.05 + 0.35 * t  # in bar heights
        base = np.clip(1 - dist / reach, 0, 1) ** 1.1 * (0.7 + 0.3 * noise)
        img, d = canvas(w, h)
        for x0, y0, ang, ln in ticks:
            L = ln * reach * h * 1.25
            x1, y1 = x0 + math.cos(ang) * L / (w / h / aspect), y0 + math.sin(ang) * L
            d.line([(x0 * SS, y0 * SS), (x1 * SS, y1 * SS)], fill=(255, 255, 255, 255), width=int(1.4 * SS))
        tk = np.asarray(down(img, w, h), np.float32)[..., 3] / 255
        rows.append(np.maximum(base, tk * 0.95))
    save(rgba(np.concatenate(rows, 0), (0.9, 0.96, 1.0)), "dd-rime.tga")


# Shadow: tendrils wrapping the portrait ------------------------------------------------------------------------


def grip():
    """Three void tendrils gripping the portrait (drawn at GRIP = 1.6P in Schools.lua; R puts the band on the
    border). Each reaches in from outside, winds clockwise for ~75 deg with a gap before the next, then hooks in
    across the border onto the face and ends in a small ivory claw. Screen angles 100-200 deg stay empty: the level
    badge and the PvP icon live there. BLEND, colour baked."""
    n = 256
    img, d = canvas(n, n)
    c, R = n / 2, 0.33 * n
    inner = 0.45 / 1.6 * n  # the tips dig in to 0.45P from the centre
    outline, rim, body, band = (6, 0, 12, 255), (175, 115, 250, 255), (44, 11, 76, 255), (24, 4, 42, 255)
    claw_col = (235, 225, 200, 255)
    shadow = Image.new("L", (n * SS, n * SS), 0)
    sd = ImageDraw.Draw(shadow)
    chains = []
    for a0, span in [(205, 75), (297, 75), (25, 75)]:  # start angle (deg, clockwise on screen), span
        pts, rad = [], []
        steps = 64
        for i in range(steps):
            t = i / (steps - 1)
            ang = math.radians(a0 + span * t)
            reach = max(0.0, 1 - t / 0.2)  # the first stretch comes in from outside
            dig = smooth(0.7, 1.0, t)  # the last stretch hooks in across the border
            r = R + 3 + 16 * reach ** 1.5 + 1.5 * math.sin(t * 8) - (R + 3 - inner) * dig
            pts.append((c + r * math.cos(ang), c + r * math.sin(ang)))
            rad.append(1.5 + 10 * (1 - t) ** 0.8)
        chains.append((pts, rad))
        for (x, y), r in zip(pts, rad):
            sd.ellipse([(x - r - 4) * SS, (y - r - 4) * SS, (x + r + 4) * SS, (y + r + 4) * SS], fill=140)
    shadow = shadow.filter(ImageFilter.GaussianBlur(3 * SS))
    img.paste((14, 0, 26, 255), mask=shadow)
    for pts, rad in chains:
        for (x, y), r in zip(pts, rad):
            d.ellipse([(x - r - 1.6) * SS, (y - r - 1.6) * SS, (x + r + 1.6) * SS, (y + r + 1.6) * SS], fill=outline)
        for (x, y), r in zip(pts, rad):  # rim light on the outer side, offset enough to survive downscaling
            ox, oy = (x - c) / R, (y - c) / R
            d.ellipse([(x - r + ox * 3) * SS, (y - r + oy * 3) * SS, (x + r + ox * 3) * SS, (y + r + oy * 3) * SS],
                      fill=rim)
        for (x, y), r in zip(pts, rad):
            ox, oy = (x - c) / R, (y - c) / R
            d.ellipse([(x - r * 0.9 - ox * 0.5) * SS, (y - r * 0.9 - oy * 0.5) * SS, (x + r * 0.9 - ox * 2) * SS,
                       (y + r * 0.9 - oy * 2) * SS], fill=body)
        for i in (10, 22, 34, 44):  # darker bands: segmented, alive
            x, y = pts[i]
            x2, y2 = pts[i + 1]
            ang = math.atan2(y2 - y, x2 - x) + math.pi / 2
            r = rad[i] * 0.85
            d.line([((x - math.cos(ang) * r) * SS, (y - math.sin(ang) * r) * SS),
                    ((x + math.cos(ang) * r) * SS, (y + math.sin(ang) * r) * SS)], fill=band, width=int(2.2 * SS))
        # the claw: a small ivory hook continuing the tip's direction
        (x1, y1), (x2, y2) = pts[-2], pts[-1]
        ang = math.atan2(y2 - y1, x2 - x1)
        L = 0.06 * 160  # ~0.06P at 1.6P per 256 px
        tip = (x2 + math.cos(ang + 0.5) * L, y2 + math.sin(ang + 0.5) * L)
        base_a = (x2 + math.cos(ang + math.pi / 2) * 2.4, y2 + math.sin(ang + math.pi / 2) * 2.4)
        base_b = (x2 - math.cos(ang + math.pi / 2) * 2.4, y2 - math.sin(ang + math.pi / 2) * 2.4)
        d.polygon([(u * SS, v * SS) for u, v in (base_a, tip, base_b)], fill=outline)
        shrink = [(x2 + (u - x2) * 0.7, y2 + (v - y2) * 0.7) for u, v in (base_a, tip, base_b)]
        d.polygon([(u * SS, v * SS) for u, v in shrink], fill=claw_col)
    out = np.asarray(down(img, n, n), np.float32) / 255
    ys, xs = np.mgrid[0:n, 0:n].astype(np.float32)
    out[..., 3] *= smooth(0.5, 0.43, np.hypot(xs - c, ys - c) / n)  # the bases fade in from behind the frame
    save(Image.fromarray((out * 255 + 0.5).astype(np.uint8), "RGBA"), "dd-grip.tga")


# Arcane: a missile that strikes the portrait -------------------------------------------------------------------


def bolt():
    """An arcane missile pointing down: a hot round head near the bottom and a soft tapering tail. ADD, white."""
    w, h = 64, 256
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    hx, hy = (w - 1) / 2, h * 0.84
    dh = np.hypot(xs - hx, ys - hy)
    head = np.exp(-((dh / 11) ** 2)) + 0.55 * np.exp(-((dh / 22) ** 2))
    t = np.clip((hy - ys) / (hy - 6), 0, 1)  # 0 at the head .. 1 at the top
    halfw = 10 * (1 - t) ** 0.9 + 0.5
    dx = np.abs(xs - hx - 2.5 * np.sin(t * 7) * t)
    tail = np.exp(-((dx / halfw) ** 2)) * (1 - t) ** 1.6 * (ys < hy)
    save(rgba(np.clip(np.maximum(head, tail), 0, 1)), "dd-bolt.tga")


# Blades: the frost strike (Snow, Ice) and the physical cut -------------------------------------------------------


def blade(name, rgb_glow, rgb_core, flecks, width, rnd_seed):
    """A curved blade slash from upper left to lower right (256x256), thickest in the middle: a pale core in a
    coloured glow. Frost (`flecks`) throws crystal flecks off its outer side. ADD, colour baked (Schools.lua adds a
    dark underlay). Schools.lua flips it four ways, one per hit."""
    rnd = random.Random(rnd_seed)
    n = 256
    ys, xs = np.mgrid[0:n, 0:n].astype(np.float32)
    ts = np.linspace(0, 1, 480, dtype=np.float32)
    pts = ((1 - ts) ** 2)[:, None] * SLASH_P0 + (2 * (1 - ts) * ts)[:, None] * SLASH_C + (ts ** 2)[:, None] * SLASH_P1
    dist = np.full((n, n), 1e9, np.float32)
    tat = np.zeros((n, n), np.float32)
    for (px, py), t in zip(pts, ts):
        dd = np.hypot(xs - px, ys - py)
        closer = dd < dist
        dist = np.where(closer, dd, dist)
        tat = np.where(closer, t, tat)
    wid = 1.0 + width * np.maximum(0, np.sin(np.clip(tat, 0, 1) * math.pi)) ** 0.8
    core = smooth(wid * 0.5, wid * 0.15, dist)
    glow = np.exp(-((dist / (wid * 1.6)) ** 2))
    img, dr = canvas(n, n)
    for _ in range(flecks):  # crystal flecks off the outer (upper right) side
        t = rnd.uniform(0.15, 0.85)
        px, py = (1 - t) ** 2 * SLASH_P0 + 2 * (1 - t) * t * SLASH_C + t ** 2 * SLASH_P1
        ang = rnd.uniform(-1.6, -0.2)
        r = rnd.uniform(10, 26)
        x, y, sz = px + math.cos(ang) * r, py + math.sin(ang) * r, rnd.uniform(2, 4)
        dr.polygon([((x + dx * sz) * SS, (y + dy * sz) * SS) for dx, dy in ((0, -1.6), (0.7, 0), (0, 1.6), (-0.7, 0))],
                   fill=(255, 255, 255, 255))
    fleck = np.asarray(down(img, n, n), np.float32)[..., 3] / 255
    a = np.clip(np.maximum.reduce([core, glow * 0.75, fleck * 0.9]), 0, 1)
    white = np.clip(np.maximum(core, fleck), 0, 1)[..., None]
    col = np.array(rgb_glow) * (1 - white) + np.array(rgb_core) * white
    save(rgba(a, col), name)


# The slash's curve in texture pixels (y down). Schools.lua's SLASH table must match (the wind streaks follow it).
SLASH_P0, SLASH_C, SLASH_P1 = np.array((22.0, 48.0)), np.array((176.0, 34.0)), np.array((232.0, 214.0))


def slash():
    """Frost (Snow and Ice): an ice-blue blade with crystal flecks."""
    blade("dd-slash.tga", (0.45, 0.78, 1.0), (0.95, 0.99, 1.0), 14, 11.0, 29)


def cut():
    """Physical: a weapon's cut, thinner and cleaner than the frost one: a pale-rose core in a blood-red glow, no
    flecks (its wind streaks are their own texture)."""
    blade("dd-cut.tga", (0.85, 0.06, 0.04), (1.0, 0.95, 0.92), 0, 9.0, 61)


def swish():
    """A wind streak (16x64) pointing down: a thin bright head near the bottom, a tail thinning and fading upward.
    Symmetric across its length, so a rotation alone places it. ADD, white."""
    w, h = 16, 64
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    head = h * 0.86
    t = np.clip((head - ys) / (head - 2), 0, 1)  # 0 at the head .. 1 at the tail's end
    halfw = 0.9 + 2.2 * (1 - t) ** 0.7
    dx = np.abs(xs - (w - 1) / 2)
    body = smooth(halfw + 0.8, halfw - 0.4, dx) * (1 - t) ** 1.3 * (ys <= head + 2.5)
    tip = np.exp(-((np.hypot(xs - (w - 1) / 2, (ys - head) * 0.8) / 2.2) ** 2))
    save(rgba(np.clip(np.maximum(body, tip), 0, 1)), "dd-swish.tga")


# Rim strikes: something shoots in from the portrait's rim toward the face on each hit ----------------------------
# Shadow's corruption veins, fire's magma cracks, frost's ice spikes. Each is an atlas of STRIKE_FRAMES rows (128x128
# each, masked round in game), reaching further in on every row: the same shapes in every row, so stepping through
# them reads as growth. The level badge's corner (lower left) is kept clear. BLEND, colour baked.

STRIKE_FRAMES = 8
# The portrait's window inside its metal ring, as a share of the portrait texture's width (EasyFrames' player frame,
# measured from a 2560x1440 clip: the ring's inner edge sits at 0.83). Must match INNER in Fx.lua. Rim strikes
# and the frost are drawn at STRIKE_SPAN, a hair over the window, so they start right at its edge.
INNER = 0.8
STRIKE_SPAN = INNER * 1.04


def badge_clear(n, span):
    """1 everywhere but a soft hole over the level badge (centre -0.34P, +0.35P from the portrait's centre, y down;
    radius ~0.18P), for a texture `span` P wide."""
    ys, xs = np.mgrid[0:n, 0:n].astype(np.float32)
    d = np.hypot(xs - (n / 2 - 0.34 / span * n), ys - (n / 2 + 0.35 / span * n)) / n * span
    return smooth(0.15, 0.22, d)


def rim_paths(rnd, n, count, depth, segs, wobble, branches, w0):
    """Jagged lines from just outside the rim toward the centre. Returns [(points, start width, t0, t span)]."""
    c = n / 2

    def jag(x, y, ang, length, k, wob):
        pts, step = [(x, y)], length / k
        for _ in range(k):
            ang += rnd.uniform(-wob, wob)
            x, y = x + math.cos(ang) * step, y + math.sin(ang) * step
            pts.append((x, y))
        return pts

    paths = []
    for k in range(count):
        ang = k / count * 2 * math.pi + rnd.uniform(-0.18, 0.18)
        length = c * rnd.uniform(*depth)
        pts = jag(c + (c + 2) * math.cos(ang), c + (c + 2) * math.sin(ang), ang + math.pi, length, segs, wobble)
        paths.append((pts, w0, 0.0, 1.0))
        for _ in range(branches):
            j = rnd.randint(segs // 4, segs * 2 // 3)
            bx, by = pts[j]
            px, py = pts[j - 1]
            bang = math.atan2(by - py, bx - px) + rnd.choice([-1, 1]) * rnd.uniform(0.5, 0.9)
            bpts = jag(bx, by, bang, length * rnd.uniform(0.2, 0.35), 5, wobble * 1.1)
            paths.append((bpts, w0 * (1 - 0.7 * j / segs), j / segs, 0.4))
    return paths


def dense(pts):
    """Resample a polyline to ~0.4 px steps, so a line of dots has no gaps."""
    out = []
    for (x1, y1), (x2, y2) in zip(pts, pts[1:]):  # noqa: RUF007
        m = max(1, int(math.hypot(x2 - x1, y2 - y1) / 0.4))
        out += [(x1 + (x2 - x1) * i / m, y1 + (y2 - y1) * i / m) for i in range(m)]
    return out + [pts[-1]]


def strike_lines(paths):
    lines = []
    for pts, w0, t0, span in paths:
        dp = dense(pts)
        lines.append([(x, y, t0 + span * i / (len(dp) - 1), w0 * (1 - 0.8 * i / (len(dp) - 1)) / 2)
                      for i, (x, y) in enumerate(dp)])
    return lines


def render_lines(lines, n, reach, glow_rgb, glow_pad, glow_blur, glow_a, layers):
    """One atlas row: a blurred glow under the lines, then each (scale, pad, rgb) layer drawn over it."""
    glow = Image.new("L", (n * SS, n * SS), 0)
    gd = ImageDraw.Draw(glow)
    img, d = canvas(n, n)
    for line in lines:
        for x, y, t, r in line:
            if t > reach:
                break
            rr = r + glow_pad
            gd.ellipse([(x - rr) * SS, (y - rr) * SS, (x + rr) * SS, (y + rr) * SS], fill=255)
    for k, pad, rgb in layers:
        for line in lines:
            for x, y, t, r in line:
                if t > reach:
                    break
                rr = r * k + pad
                d.ellipse([(x - rr) * SS, (y - rr) * SS, (x + rr) * SS, (y + rr) * SS], fill=rgb + (255,))
    glow = glow.filter(ImageFilter.GaussianBlur(glow_blur * SS))
    base = Image.new("RGBA", (n * SS, n * SS), glow_rgb + (0,))
    base.putalpha(glow.point(lambda v: int(v * glow_a)))
    base.alpha_composite(img)
    return np.asarray(down(base, n, n), np.float32) / 255


def save_atlas(rows, n, name):
    clear = badge_clear(n, STRIKE_SPAN)
    out = []
    for r in rows:
        r = r.copy()
        r[..., 3] *= clear
        out.append(r)
    img = np.concatenate(out, 0)
    save(Image.fromarray((np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA"), name)


def veins():
    """Shadow: corruption veins, thin and wandering. Dark core, violet edge glow."""
    n = 128
    lines = strike_lines(rim_paths(random.Random(31), n, 12, (0.5, 0.78), 12, 0.45, 2, 2.6))
    rows = [render_lines(lines, n, f / STRIKE_FRAMES, (150, 70, 235), 1.8, 1.6, 0.85, [(1.0, 0.0, (14, 0, 26))])
            for f in range(1, STRIKE_FRAMES + 1)]
    save_atlas(rows, n, "dd-veins.tga")


def magma():
    """Fire: molten fissures, built like the veins: tapered, jagged (30-60 degree turns, never square), reaching
    0.35-0.5P in. A thin white-gold core in molten orange, a dark ember edge, a wide orange heat glow carrying them.
    Schools.lua tints them darker as they cool."""
    n = 128
    lines = strike_lines(rim_paths(random.Random(47), n, 11, (0.7, 1.0), 14, 0.45, 1, 2.8))
    rows = [render_lines(lines, n, f / STRIKE_FRAMES, (255, 95, 10), 3.2, 2.6, 0.95,
                         [(1.0, 0.45, (90, 22, 2)), (0.7, 0.0, (255, 150, 30)), (0.3, 0.0, (255, 236, 160))])
            for f in range(1, STRIKE_FRAMES + 1)]
    save_atlas(rows, n, "dd-magma.tga")


def frost():
    """Frost Ice: the portrait's window frosting over like a pane of glass (an atlas of STRIKE_FRAMES rows, 128x128
    each). Fern-like crystals (branches at 60 degrees, the way ice grows) creep in from seeds round the rim over a
    matte, patchy haze whose front is ragged, not a circle. Thicker at the rim, thinner over the face, no gloss and
    no bright rim (0.8's read as a bubble). Each row reaches further in. BLEND, colour baked."""
    rnd = random.Random(67)
    n = 128
    c = n / 2
    ys, xs = np.mgrid[0:n, 0:n].astype(np.float32)
    r = np.hypot(xs - c + 0.5, ys - c + 0.5) / c
    patches = periodic_noise(n, n, rnd, 4, 3)
    fine = periodic_noise(n, n, rnd, 3, 14)
    # arrival 0..1: when the front reaches a pixel (rim first, ragged, and further on some sides than others, so it
    # never closes as a circle)
    th = np.arctan2(ys - c + 0.5, xs - c + 0.5)
    lobe = 0.5 * (np.cos(2 * th + 0.7) + np.cos(3 * th + 2.1))
    arrive = np.clip((1 - r) * 0.9 * (1 + 0.38 * lobe) + 0.3 * (patches - 0.5) + 0.06 * (fine - 0.5), 0, 1)
    haze = (0.1 + 0.48 * smooth(0.3, 1.0, r) ** 1.4 + 0.2 * smooth(0.5, 0.85, patches)) * (0.75 + 0.5 * fine)
    segs = []  # crystal segments: (x0, y0, x1, y1, width, arrival)

    def grow(x, y, ang, length, width, t0, depth):
        step = 2.5
        k = max(2, int(length / step))
        bend, bendAt = rnd.choice([-1, 1]) * rnd.uniform(0.18, 0.35), rnd.randint(k // 3, k // 2)
        for i in range(k):
            ang += rnd.uniform(-0.08, 0.08) + (bend if i == bendAt and depth == 0 else 0)  # stems bend once
            x1, y1 = x + math.cos(ang) * step, y + math.sin(ang) * step
            f = i / (k - 1)
            segs.append((x, y, x1, y1, max(1.6, width * (1 - 0.45 * f)), t0 + i * step / c))
            if depth < 2 and i % 3 == 2 and f < 0.85:
                side = 1 if (i // 3) % 2 else -1
                grow(x1, y1, ang + side * math.pi / 3, length * (1 - f) * rnd.uniform(0.35, 0.55),
                     width * 0.65, t0 + (i + 1) * step / c, depth + 1)
            x, y = x1, y1

    badge = math.atan2(0.35, -0.34)
    ang = rnd.uniform(0, 2 * math.pi)
    for _ in range(8):
        ang += 2 * math.pi / 8 + rnd.uniform(-0.3, 0.3)
        if abs((ang - badge + math.pi) % (2 * math.pi) - math.pi) < 0.45:
            continue  # the level badge's corner
        x0, y0 = c + (c + 1) * math.cos(ang), c + (c + 1) * math.sin(ang)
        grow(x0, y0, ang + math.pi + rnd.uniform(-0.35, 0.35), c * rnd.uniform(0.45, 0.85), 3.6, 0.0, 0)
    rows = []
    navy, white = (26, 56, 96), (240, 248, 255)
    for f in range(1, STRIKE_FRAMES + 1):
        reach = f / STRIKE_FRAMES
        img, d = canvas(n, n)
        for pad, col, al in ((1.2, navy, 120), (0.0, white, 235)):
            for x0, y0, x1, y1, wd, t in segs:
                if t > reach * 0.95:
                    continue
                d.line([(x0 * SS, y0 * SS), (x1 * SS, y1 * SS)], fill=col + (al,), width=max(1, int((wd + pad) * SS)))
        cr = np.asarray(down(img, n, n), np.float32) / 255
        front = smooth(reach, reach - 0.14, arrive)
        ha = np.clip(haze * front, 0, 0.8)
        a = np.clip(cr[..., 3] + ha * (1 - cr[..., 3]), 0, 1)
        hz = np.array((0.7, 0.85, 0.98), np.float32) * (0.88 + 0.12 * fine[..., None])
        rgb = (cr[..., :3] * cr[..., 3:] + hz * ha[..., None] * (1 - cr[..., 3:])) / np.maximum(a[..., None], 1e-4)
        rows.append(np.concatenate([np.clip(rgb, 0, 1), a[..., None]], 2) * (r < 1.05)[..., None])
    save_atlas(rows, n, "dd-frost.tga")


def swirl():
    """A slow vortex of void smoke (128x256, two rows): three spiral arms, ragged, open in the middle; below it a thin
    rim along each arm's leading edge. White; tinted in game."""
    rnd = random.Random(37)
    n = 128
    ys, xs = np.mgrid[0:n, 0:n].astype(np.float32)
    dx, dy = (xs - n / 2 + 0.5) / n, (ys - n / 2 + 0.5) / n
    r = np.hypot(dx, dy) + 1e-4
    th = np.arctan2(dy, dx)
    arms = (0.5 + 0.5 * np.cos(3 * th + 9 * np.log(r))) ** 2.2
    noise = periodic_noise(n, n, rnd, 4, 3)
    env = smooth(0.06, 0.2, r) * smooth(0.5, 0.32, r)
    body = np.clip(arms * env * (0.55 + 0.6 * noise), 0, 1)
    edge = np.exp(-(((0.5 + 0.5 * np.cos(3 * th + 9 * np.log(r) + 0.9)) - 0.92) / 0.05) ** 2) * env  # leading edge
    save(rgba(np.concatenate([body, np.clip(edge * 1.3, 0, 1)], 0)), "dd-swirl.tga")


# Bar hole: a mask for everything drawn behind the frame. White (shown) except a hole over the bars, which sits in
# the middle fifth each way; Fx.lua stretches the mask so the hole lands on the bars (health top to mana bottom) and
# the rest covers the whole halo box. Frame replacements (EasyFrames) draw the empty part of a bar as a see-through
# background, and the halo behind it showed through right of the fill. Must match HOLE in Fx.lua.
HOLE = 5


def bar_hole():
    w, h = 512, 128
    xs = np.arange(w, dtype=np.float32) + 0.5
    ys = np.arange(h, dtype=np.float32) + 0.5
    # coverage of the hole per texel (box-filtered edge, so it stays crisp when stretched)
    hx = np.clip(np.minimum(xs - w * 2 / HOLE, w * 3 / HOLE - xs) + 0.5, 0, 1)
    hy = np.clip(np.minimum(ys - h * 2 / HOLE, h * 3 / HOLE - ys) + 0.5, 0, 1)
    save(rgba(1 - hy[:, None] * hx[None, :]), "dd-barhole.tga")


def badge_hole():
    """White with a soft round hole of radius n / BADGE_Q in the middle: Fx.lua stretches it to BADGE_Q x the level
    badge's radius, centred on the badge, so whatever sits in front of the portrait stops at the badge's edge."""
    n = 512
    c = (np.arange(n, dtype=np.float32) + 0.5) - n / 2
    d = np.hypot(c[None, :], c[:, None]) / (n / BADGE_Q)
    save(rgba(smooth(0.9, 1.06, d)), "dd-badgehole.tga")


def square_mask():
    """A square portrait's mask (EllesmereUI): white to within a texel of the edge, so what lives on the face stops at
    its square edge as the round mask stops at a round one."""
    n = 128
    c = np.abs((np.arange(n, dtype=np.float32) + 0.5) - n / 2)
    d = n / 2 - np.maximum(c[None, :], c[:, None])  # texels in from the nearest edge
    save(rgba(np.clip(d - 0.5, 0, 1)), "dd-square.tga")


# Basic shapes: soft dot, vignette, ring, sparkle, flame tongue, and the bar-end pieces. Sizes and falloff are set so
# the effects tuned on the earlier stand-ins keep their look; the drawing is our own.


def radius(n):
    """Distance from the centre of an n x n texture, 1 = half the width."""
    c = (np.arange(n, dtype=np.float32) + 0.5) - n / 2
    return np.hypot(c[None, :], c[:, None]) / (n / 2)


def soft_dot():
    """A round soft light, white: a tight core over a wider skirt, reaching 0 just inside the edge."""
    r = radius(128)
    a = 0.8 * np.exp(-((r / 0.3) ** 2)) + 0.2 * np.exp(-((r / 0.55) ** 2))
    save(rgba(a * smooth(1.0, 0.8, r)), "dd-glow.tga")


def vignette():
    """Clear in the middle, white towards the edge: darkens (BLEND, tinted dark) or lights (ADD) a portrait's rim."""
    a = smooth(0.52, 0.97, radius(128))
    save(rgba(a, np.repeat(a[..., None], 3, -1)), "dd-hole.tga")


def ring():
    """A thin bright ring at 0.725 of the half-width, with a short glow that reaches further inwards than out."""
    r = radius(256)
    R = 0.725
    d = r - R
    core = np.exp(-((d / 0.014) ** 2))
    glow = np.where(d < 0, 0.45 * np.exp(d / 0.055), 0.6 * np.exp(-d / 0.03))
    save(rgba(np.clip(core + glow, 0, 1)), "dd-ring.tga")


def sparkle():
    """A star glint: a hot core, four long tapering rays and four faint short ones on the diagonals. White."""
    n = 256
    c = (np.arange(n, dtype=np.float32) + 0.5) - n / 2
    x, y = c[None, :] / (n / 2), c[:, None] / (n / 2)
    r = np.hypot(x, y)
    core = np.exp(-((r / 0.06) ** 2)) + 0.3 * np.exp(-((r / 0.16) ** 2))

    def ray(along, across, reach, width):
        taper = width * np.clip(1 - np.abs(along) / reach, 0.05, 1)
        return np.exp(-np.abs(along) / (reach * 0.3)) * np.exp(-((across / taper) ** 2)) * (np.abs(along) < reach)

    long = ray(x, y, 1.0, 0.012) + ray(y, x, 1.0, 0.012)
    u, v = (x + y) / math.sqrt(2), (x - y) / math.sqrt(2)
    short = 0.22 * (ray(u, v, 0.35, 0.01) + ray(v, u, 0.35, 0.01))
    save(rgba(np.clip(core + 0.75 * long + short, 0, 1) * smooth(1.0, 0.85, r)), "dd-flare.tga")


def flame():
    """One flame tongue, 128x256: a teardrop with a round, dimmer bottom (no straight edge anywhere: the flames rise
    clear of the frame, where a flat base shows), hottest just above it, the tip leaning right in a gentle S and
    streaked with flicker. White; tinted in game."""
    w, h = 128, 256
    rnd = random.Random(53)
    xs = (np.arange(w, dtype=np.float32) + 0.5) / w
    ys = (np.arange(h, dtype=np.float32) + 0.5) / h
    t = (0.74 - ys[:, None]) / 0.7  # 0 at the widest point, 1 at the tip, negative in the round bottom
    tb = 0.28  # depth of the round bottom (in t), about the half-width in pixels, so it's round, not a shelf
    cx = 0.5 + 0.12 * np.clip(t, 0, 1) ** 2 - 0.12 * np.sin(math.pi * np.clip(t, 0, 1)) * np.clip(t, 0, 1)
    half = 0.46 * np.where(t >= 0, np.clip(1 - t, 0, 1) ** 0.65, np.sqrt(np.clip(1 - (t / tb) ** 2, 0, 1)))
    across = (xs[None, :] - cx) / np.maximum(half, 1e-3)
    body = np.exp(-2.4 * across**2) * (half > 1e-3)
    streak = np.asarray(Image.fromarray((periodic_noise(w, h // 8, rnd, 3, 3) * 255).astype(np.uint8)).resize(
        (w, h), Image.Resampling.BICUBIC), np.float32) / 255
    heat = (0.35 + 0.45 * np.clip(1 - t, 0, 1)) * smooth(-tb, 0.12, t) ** 0.8  # dims into the rounded bottom
    core = 0.13 * np.exp(-(((xs[None, :] - cx) / 0.24) ** 2) - ((t - 0.1) / 0.22) ** 2)  # the hot belly
    sides = smooth(0.5, 0.42, np.abs(xs[None, :] - 0.5))  # zero at the texture's edges
    a = (body * heat * (0.6 + 0.4 * streak) + core) * smooth(1.0, 0.7, t) * smooth(1.0, 0.96, ys[:, None]) * sides
    save(rgba(np.clip(a, 0, 0.9)), "dd-flame.tga")


def bar_tick():
    """The hit tick at the fill's end (Fx.lua centres it on the end; the bar clip keeps the left half): a light that
    rises to a peak in the middle and falls away past it. White."""
    w, h = 256, 64
    x = (np.arange(w, dtype=np.float32) + 0.5) / w
    y = ((np.arange(h, dtype=np.float32) + 0.5) / h - 0.5) * 2
    along = np.exp(-(((x - 0.5) / 0.2) ** 2))
    save(rgba(along[None, :] * (1 - 0.35 * y[:, None] ** 2)), "dd-tick.png")


def bar_blink():
    """A light that builds along the bar to a white-hot head at the right end (anchored to the fill's end). White."""
    w, h = 256, 64
    x = (np.arange(w, dtype=np.float32) + 0.5) / w
    yy = np.arange(h, dtype=np.float32) + 0.5
    y = (yy / h - 0.5) * 2
    ramp = np.clip((x - 0.26) / 0.64, 0, 1) ** 2.1
    body = ramp[None, :] * (1 - 0.25 * y[:, None] ** 2)
    d = np.hypot(np.arange(w, dtype=np.float32)[None, :] + 0.5 - w, yy[:, None] - h / 2)
    head = smooth(44, 26, d)
    save(rgba(np.clip(np.maximum(body, head), 0, 1)), "dd-blink.png")


def crust():
    """Charred patches along the bar, tiling left to right (256x64): ragged black blotches, densest mid-height.
    Black; drawn with BLEND."""
    w, h = 256, 64
    rnd = random.Random(71)
    n = periodic_noise(w, h, rnd, 5, 4)
    y = ((np.arange(h, dtype=np.float32) + 0.5) / h - 0.5) * 2
    band = 0.25 + 0.75 * (1 - y[:, None] ** 2)
    a = 0.34 * smooth(0.47, 0.6, n * band + 0.15 * (1 - np.abs(y[:, None])))
    save(rgba(a, (0, 0, 0)), "dd-crust.png")


def embers():
    """Embers at the fill's end, a looping flipbook: 128 frames of 256x32 (4 across, 32 down, read left to right then
    down; Schools.lua plays it over 3.2 s). A flickering hot glow at the right end, and sparks that rise out of it and
    drift left, cooling from yellow-white to orange as they fade. Colour baked in; every spark's life wraps the loop,
    so the last frame runs into the first."""
    cw, ch, cols, rows = 256, 32, 4, 32
    frames = cols * rows
    rnd = random.Random(89)
    sparks = []
    for _ in range(56):
        sparks.append({
            "p": rnd.random(), "life": rnd.uniform(0.4, 0.9), "x0": rnd.uniform(0.8, 1.0), "y0": rnd.uniform(0.2, 0.8),
            "dist": rnd.uniform(0.3, 0.95), "lift": rnd.uniform(-0.25, 0.1), "wob": rnd.uniform(0.02, 0.08),
            "wf": rnd.randint(1, 3), "size": rnd.uniform(0.9, 1.7), "bright": rnd.uniform(0.6, 1.0),
        })
    xs = np.arange(cw, dtype=np.float32)[None, :] + 0.5
    ys = np.arange(ch, dtype=np.float32)[:, None] + 0.5
    young, old = np.array([1.0, 0.8, 0.5], np.float32), np.array([1.0, 0.42, 0.12], np.float32)
    warm, hot = np.array([1.0, 0.5, 0.22], np.float32), np.array([1.0, 0.86, 0.72], np.float32)
    phases = [rnd.random() * 2 * math.pi for _ in range(3)]
    sheet = np.zeros((ch * rows, cw * cols, 4), np.float32)
    for k in range(frames):
        t = k / frames
        flick = 0.82 + 0.1 * math.sin(2 * math.pi * 3 * t + phases[0]) + 0.08 * math.sin(2 * math.pi * 7 * t + phases[1])
        reach = 0.19 + 0.025 * math.sin(2 * math.pi * 2 * t + phases[2])
        gx = np.clip((xs / cw - (1 - reach)) / reach, 0, 1) ** 1.8
        gy = np.exp(-(((ys / ch) - 0.5) / 0.85) ** 2)  # the end lights the bar's full height
        cap = np.exp(-(((cw - xs) / (0.03 * cw)) ** 2))  # white-hot right at the fill's end
        glow = flick * np.clip(gx * gy + 0.45 * cap * (0.6 + 0.4 * gy), 0, 1)
        cover = glow.copy()
        prem = glow[..., None] * (warm + (hot - warm) * gx[..., None] ** 1.5)  # orange at its tail, hot at the end
        for s in sparks:
            age = (t - s["p"]) % 1.0
            if age >= s["life"]:
                continue
            u = age / s["life"]
            px = (s["x0"] - s["dist"] * u) * cw
            py = (s["y0"] - s["lift"] * u + s["wob"] * math.sin(2 * math.pi * s["wf"] * u)) * ch
            fade = smooth(0.0, 0.12, u) * smooth(1.0, 0.55, u) * s["bright"]
            sz = s["size"] * (1 - 0.35 * u)
            dot = fade * np.exp(-(((xs - px) ** 2 + (ys - py) ** 2) / (sz * sz)))
            col = young * (1 - u) + old * u
            prem = prem + dot[..., None] * col
            cover = 1 - (1 - cover) * (1 - dot)
        rgb = np.clip(prem / np.maximum(cover[..., None], 1e-4), 0, 1)
        r, c = divmod(k, cols)
        sheet[r * ch:(r + 1) * ch, c * cw:(c + 1) * cw, :3] = rgb
        sheet[r * ch:(r + 1) * ch, c * cw:(c + 1) * cw, 3] = np.clip(cover, 0, 1)
    save(Image.fromarray((sheet * 255 + 0.5).astype(np.uint8), "RGBA"), "dd-embers.png")


def ice_bolt():
    """Frost's spell hit: a faceted ice crystal pointing down (64x256, its tip at 0.96 of the height, the body ending
    at 0.58), two short side shards near its back. Opaque and outlined like the shards (BLEND, reads on snow); the
    trail is dd-bolt, drawn behind it in Schools.lua."""
    w, h = 64, 256
    img, d = canvas(w, h)
    cx = w / 2
    tip, wide, back = 246.0, 206.0, 148.0
    body = [(cx, tip), (cx + 12, wide), (cx + 7, back + 14), (cx, back), (cx - 7, back + 14), (cx - 12, wide)]
    sides = [
        [(cx - 9, 196.0), (cx - 21, 160.0), (cx - 13, 168.0), (cx - 6, 188.0)],
        [(cx + 9, 190.0), (cx + 19, 150.0), (cx + 12, 160.0), (cx + 6, 182.0)],
    ]

    def facet(pts, lit_side):
        p = [(x * SS, y * SS) for x, y in pts]
        d.polygon(p, fill=ICE_LINE)
        mx = sum(x for x, _ in pts) / len(pts)
        my = sum(y for _, y in pts) / len(pts)
        inner = [(mx + (x - mx) * 0.78, my + (y - my) * 0.86) for x, y in pts]
        d.polygon([(x * SS, y * SS) for x, y in inner], fill=ICE_SHADE)
        half = [(x, y) for x, y in inner if (x <= mx) == lit_side] + [(mx, my)]
        if len(half) >= 3:
            d.polygon([(x * SS, y * SS) for x, y in half], fill=ICE_LIGHT)

    for s in sides:
        facet(s, True)
    facet(body, True)
    # the ridge down the middle and a white-hot tip
    d.line([(cx * SS, (back + 6) * SS), (cx * SS, (tip - 6) * SS)], fill=(255, 255, 255, 255), width=int(1.6 * SS))
    d.ellipse([(cx - 3) * SS, (tip - 12) * SS, (cx + 3) * SS, (tip - 3) * SS], fill=(255, 255, 255, 255))
    save(down(img, w, h), "dd-icebolt.tga")


def nova():
    """Frost's spell hit, the impact: a spray of ice spikes punching out one side (256x256, centred on the portrait;
    the spray points right, Schools.lua turns it away from where the bolt came from). Seven spikes in two uneven
    clusters within +-0.42 pi of the right, starting at 0.45 of the half-width and reaching 0.62-1.0, longest in the
    middle; a frosty band only under them. Not a ring all round (a clock face). Opaque, outlined, colour baked
    (BLEND)."""
    n = 256
    rnd = random.Random(61)
    img, d = canvas(n, n)
    c = n / 2
    # (angle in pi, reach): two clusters either side of the axis, the long ones near it
    spikes = [(-0.36, 0.64), (-0.27, 0.8), (-0.18, 0.96), (-0.1, 0.74), (0.06, 1.0), (0.17, 0.82), (0.31, 0.67)]

    def at(r, ang):
        return c + math.cos(ang) * r * c, c + math.sin(ang) * r * c

    for k, (u, r1) in enumerate(spikes):
        a = math.pi * (u + rnd.uniform(-0.02, 0.02))
        r0 = 0.45
        half = rnd.uniform(0.06, 0.09) * (0.8 + 0.4 * r1)  # half-width of the base, in radians
        lean = rnd.uniform(-0.04, 0.04)
        pts = [at(r0, a - half), at(r0 + (r1 - r0) * 0.55, a - half * 0.55 + lean), at(r1, a + lean),
               at(r0 + (r1 - r0) * 0.55, a + half * 0.55 + lean), at(r0, a + half)]
        d.polygon([(x * SS, y * SS) for x, y in pts], fill=ICE_LINE)
        mx, my = at(r0 + (r1 - r0) * 0.4, a + lean)
        inner = [(mx + (x - mx) * 0.72, my + (y - my) * 0.8) for x, y in pts]
        d.polygon([(x * SS, y * SS) for x, y in inner], fill=ICE_SHADE)
        d.polygon([(x * SS, y * SS) for x, y in inner[:3] + [(mx, my)]], fill=ICE_LIGHT)
        tx, ty = at(r1 - 0.03, a + lean)
        d.line([(mx * SS, my * SS), (tx * SS, ty * SS)], fill=(255, 255, 255, 255), width=int(1.3 * SS))
    img = down(img, n, n)
    # a frosty band where the spikes break out, under them only
    r = radius(n)
    xs = (np.arange(n, dtype=np.float32) + 0.5) - c
    ang = np.arctan2(xs[:, None], xs[None, :])  # y down, 0 = right
    side = np.exp(-((ang / (0.45 * math.pi)) ** 4))
    frost = np.exp(-(((r - 0.47) / 0.035) ** 2)) * 0.8 * side
    base = rgba(frost, (0.86, 0.95, 1.0))
    base.alpha_composite(img)
    save(base, "dd-nova.tga")


ALL = (halo, shade, vine, rot, smoke, drip, shard, tentacle, rays, lance, ice_disc, ice_crack, rime_frames,
       grip, bolt, slash, cut, swish, veins, magma, frost, swirl, bar_hole, badge_hole, square_mask, soft_dot, vignette, ring,
       sparkle, flame, bar_tick, bar_blink, crust, embers, ice_bolt, nova)

if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for fn in ALL:
        if not ONLY or fn.__name__ in ONLY:
            fn()
