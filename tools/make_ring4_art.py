"""The four-way wheel's art, Shields (docs/looks.md).

    python tools/make_ring4_art.py   writes addon/WowCompanion/Art/Ring4-Shields-{Rest,Lit}-1.tga

Rest is all four pieces; Lit is the top piece, turned by SetRotation for the rest.
The piece is one signed-distance function on the top quarter (positive inside).
"""
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_scrollbar_art as M  # noqa: E402

OUT = os.path.join(M.ROOT, "addon", "WowCompanion", "Art")
SIZE, SS = 512, 3
RIM = 0.022
BRONZE, BRONZE_LIT = np.array([.78, .66, .45]), np.array([.95, .80, .53])
ROOT2 = np.sqrt(2)


def rmin(a, b, r):
    """Intersection of two distance fields, its corner rounded to radius r."""
    return r - np.hypot((r - a).clip(0), (r - b).clip(0))


def shield(x, y):
    r = np.hypot(x, y)
    quarter = (y - np.abs(x)) / ROOT2 - .035
    return rmin(rmin(.96 - r, r - .30, .05), quarter, .05)


def fold(x, y):
    swap = np.abs(x) > np.abs(y)
    return np.where(swap, y, x), np.abs(np.where(swap, x, y))


def tile(name, n):
    stone = np.asarray(Image.open(os.path.join(OUT, name)).convert("RGB"), float) / 255
    h, w = stone.shape[:2]
    return stone[np.arange(n) % h][:, np.arange(n) % w]


def paint(d, stone, tone, rim):
    aa = 2 / (SIZE * SS) * 2
    inside = (d / aa + .5).clip(0, 1)
    edge = ((RIM - d) / aa + .5).clip(0, 1)[..., None]
    rgb = stone * tone * (1 - edge) + rim * edge
    rgba = np.dstack([rgb, inside * .95])
    img = Image.fromarray((rgba * 255).round().astype("uint8"), "RGBA")
    return img.resize((SIZE, SIZE), Image.LANCZOS)


def main():
    n = SIZE * SS
    axis = (np.arange(n) + .5) / n * 2 - 1
    x, y = np.meshgrid(axis, -axis)
    fx, fy = fold(x, y)
    rest = paint(shield(fx, fy), tile("Slate-6.tga", n), .85, BRONZE * .8)
    lit = paint(shield(x, y), tile("SlateLight-6.tga", n), 1.05, BRONZE_LIT)
    M.write_tga(os.path.join(OUT, "Ring4-Shields-Rest-1.tga"), np.asarray(rest))
    M.write_tga(os.path.join(OUT, "Ring4-Shields-Lit-1.tga"), np.asarray(lit))


main()
