"""Trial, round 1: a four-way wheel of its own, six shapes (docs/looks.md).

    python tools/make_ring4_trial.py   writes addon/WowCompanion/Art/Ring4-<look>-{Rest,Lit}-1.tga
                                       and target/tmp/ring4/sheet.png

Rest is all four pieces; Lit is the top piece, turned by SetRotation for the rest.
Every piece is one signed-distance function on the top quarter (positive inside).
"""
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_scrollbar_art as M  # noqa: E402

OUT = os.path.join(M.ROOT, "addon", "WowCompanion", "Art")
TMP = os.path.join(M.ROOT, "target", "tmp", "ring4")
SIZE, SS = 512, 3
RIM = 0.022
BRONZE, BRONZE_LIT = np.array([.78, .66, .45]), np.array([.95, .80, .53])
ROOT2 = np.sqrt(2)


def rmin(a, b, r):
    """Intersection of two distance fields, its corner rounded to radius r."""
    return r - np.hypot((r - a).clip(0), (r - b).clip(0))


def quarter(x, y, gap):
    return (y - np.abs(x)) / ROOT2 - gap


def quarters(x, y):
    return rmin(.97 - np.hypot(x, y), quarter(x, y, .012), .03)


def arms(x, y):
    a = rmin(.21 - np.abs(x), .96 - y, .07)
    return rmin(a, y - .17, .07)


def shields(x, y):
    r = np.hypot(x, y)
    return rmin(rmin(.96 - r, r - .30, .05), quarter(x, y, .035), .05)


def diamond(x, y):
    return rmin((.98 - np.abs(x) - y) / ROOT2, quarter(x, y, .018), .03)


def band(x, y):
    r = np.hypot(x, y)
    return rmin(rmin(.97 - r, r - .62, .04), quarter(x, y, .05), .04)


def kite(x, y):
    low = (y - .12 - np.abs(x) * 1.25) / np.hypot(1, 1.25)
    high = (.98 - y - np.abs(x) * .9) / np.hypot(1, .9)
    return rmin(low, high, .05)


LOOKS = {"Quarters": quarters, "Cross": arms, "Shields": shields, "Diamond": diamond, "Band": band, "Kite": kite}


def fold(x, y):
    swap = np.abs(x) > np.abs(y)
    return np.where(swap, y, x), np.abs(np.where(swap, x, y))


def tile(name, n):
    stone = np.asarray(Image.open(os.path.join(OUT, name)).convert("RGB"), float) / 255
    h, w = stone.shape[:2]
    return stone[np.arange(n) % h][:, np.arange(n) % w]


def paint(f, stone, tone, rim):
    d = f
    aa = 2 / (SIZE * SS) * 2
    inside = (d / aa + .5).clip(0, 1)
    edge = ((RIM - d) / aa + .5).clip(0, 1)[..., None]
    rgb = stone * tone * (1 - edge) + rim * edge
    rgba = np.dstack([rgb, inside * .95])
    img = Image.fromarray((rgba * 255).round().astype("uint8"), "RGBA")
    return img.resize((SIZE, SIZE), Image.LANCZOS)


def main():
    os.makedirs(TMP, exist_ok=True)
    n = SIZE * SS
    axis = (np.arange(n) + .5) / n * 2 - 1
    x, y = np.meshgrid(axis, -axis)
    dark, light = tile("Slate-6.tga", n), tile("SlateLight-6.tga", n)
    fx, fy = fold(x, y)
    sheet = Image.new("RGBA", (3 * 320, 2 * 320), (24, 26, 34, 255))
    for i, (name, f) in enumerate(LOOKS.items()):
        rest = paint(f(fx, fy), dark, .85, BRONZE * .8)
        lit = paint(f(x, y), light, 1.05, BRONZE_LIT)
        M.write_tga(os.path.join(OUT, f"Ring4-{name}-Rest-1.tga"), np.asarray(rest))
        M.write_tga(os.path.join(OUT, f"Ring4-{name}-Lit-1.tga"), np.asarray(lit))
        both = Image.alpha_composite(rest, lit).resize((300, 300), Image.LANCZOS)
        sheet.alpha_composite(both, (i % 3 * 320 + 10, i // 3 * 320 + 10))
    sheet.save(os.path.join(TMP, "sheet.png"))


main()
