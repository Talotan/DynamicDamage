# SPDX-License-Identifier: GPL-3.0-or-later
"""Build the high-resolution preview scenes from in-game cutouts (dev/scenes/scenes.json says which).

    uv run python -I dev/make_scenes.py <folder with the cutouts> [--check <dir>]

For each scene: crops the player frame (with room round it for effects) out of its cutout into
<art>/hires/<name>.png (RGBA: the alpha is the art mask; <art> = DD_SCENE_ART or dev/scene-art, never in the repo)
and writes dev/scenes/<name>.json (canvas size, the frame's origin
on the canvas, the crop shown in sheets). --check also writes <name>_check.png: the probe's part rects drawn over
the art, to check the origin by eye."""

import argparse
import json
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
META = os.path.join(HERE, "scenes")
HIRES = os.path.join(os.environ.get("DD_SCENE_ART") or os.path.join(HERE, "scene-art"), "hires")
PAD = 120  # canvas room round the frame's art, px
SHOW = 75  # sheet crop: room round the art, px
COLOURS = {
    "portrait": (255, 0, 255),
    "health": (0, 255, 255),
    "box": (255, 255, 0),
    "power": (255, 128, 0),
    "badge": (255, 255, 255),
    "ring": (255, 0, 0),
    "icon": (0, 255, 0),
}


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("cutouts")
    ap.add_argument("--check", help="also write overlay checks here")
    args = ap.parse_args()
    spec = json.load(open(os.path.join(META, "scenes.json"), encoding="utf-8"))
    px = spec["px"]
    for name, sc in spec["scenes"].items():
        im = Image.open(os.path.join(args.cutouts, sc["cutout"])).convert("RGBA")
        ox, oy = sc["origin"]
        fw, fh = sc["frame"]
        # the art round the frame: alpha in the frame's neighbourhood (the player side; the target is far right)
        lo = min([0] + [p[0] for p in sc["parts"].values()])  # a portrait or ring hanging left of the frame
        x0, y0 = int(ox + (lo - 15) * px), int(oy - 60 * px)
        x1, y1 = int(ox + (fw + 40) * px), int(oy + (fh + 60) * px)
        near = im.crop((x0, y0, x1, y1))
        bx0, by0, bx1, by1 = near.getchannel("A").point(lambda a: 255 if a > 24 else 0).getbbox()
        art = (x0 + bx0, y0 + by0, x0 + bx1, y0 + by1)
        cx0, cy0 = art[0] - PAD, art[1] - PAD
        canvas = Image.new("RGBA", (art[2] - art[0] + 2 * PAD, art[3] - art[1] + 2 * PAD), (0, 0, 0, 0))
        canvas.alpha_composite(
            im.crop((max(0, cx0), max(0, cy0), art[2] + PAD, art[3] + PAD)), (max(0, -cx0), max(0, -cy0))
        )
        canvas.save(os.path.join(HIRES, f"{name}.png"))
        meta = {
            "W": canvas.width,
            "H": canvas.height,
            "px": px,
            "origin": [ox - cx0, oy - cy0],
            "frame": sc["frame"],
            "parts": sc["parts"],
            "crop": [PAD - SHOW, PAD - SHOW, canvas.width - PAD + SHOW, canvas.height - PAD + SHOW],
        }
        if "look" in sc:  # the suite's own style name, what its style API answers (K.look in the builders)
            meta["look"] = sc["look"]
        json.dump(meta, open(os.path.join(META, f"{name}.json"), "w", encoding="utf-8"), indent=1)
        print(f"{name}: canvas {canvas.width}x{canvas.height}, origin {meta['origin']}")
        if args.check:
            os.makedirs(args.check, exist_ok=True)
            k = 3
            bg = Image.new("RGBA", canvas.size, (30, 70, 30, 255))
            bg.alpha_composite(canvas)
            bg = bg.resize((canvas.width * k, canvas.height * k), Image.NEAREST)
            d = ImageDraw.Draw(bg)
            fx, fy = meta["origin"]

            def rect(x, y, w, h, col):
                d.rectangle(
                    [(fx + x * px) * k, (fy + y * px) * k, (fx + (x + w) * px) * k - 1, (fy + (y + h) * px) * k - 1],
                    outline=col,
                    width=1,
                )

            rect(0, 0, fw, fh, (255, 255, 255))
            for part, (x, y, w, h) in sc["parts"].items():
                rect(x, y, w, h, COLOURS.get(part, (200, 200, 200)))
            bg.convert("RGB").save(os.path.join(args.check, f"{name}_check.png"))


if __name__ == "__main__":
    main()
