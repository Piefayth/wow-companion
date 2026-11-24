"""The four-way wheel's art, in Blizzard's radial language (docs/looks.md): dark
pieces shaded from the hub, a double bronze rim, a soft shadow, a copper lit piece.

    python tools/make_ring4_art.py   writes addon/SimpleController_Wheels/Art/Ring4-{Rest,Lit}.tga

Rest is all four pieces; Lit is the top piece, turned by SetRotation for the rest.
The piece is one signed-distance function on the top quarter (positive inside).
"""
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import artout  # noqa: E402
import make_scrollbar_art as M  # noqa: E402

OUT = os.path.join(M.ROOT, "addon", "SimpleController_Wheels", "Art")
SIZE, SS = 512, 2
GAP, CORNER, INNER, OUTER, RIM = .035, .05, .30, .96, .030
ROOT2 = np.sqrt(2)
BRONZE_DARK, BRONZE = np.array([.15, .12, .085]), np.array([.60, .50, .35])
GOLD = np.array([.90, .73, .48])
STONE = np.array([1, .96, .88])
COPPER_HUB, COPPER_OUT = np.array([.74, .53, .33]), np.array([.30, .24, .17])


def rmin(a, b, r):
    """Intersection of two distance fields, its corner rounded to radius r."""
    return np.maximum(r, np.minimum(a, b)) - np.hypot((r - a).clip(0), (r - b).clip(0))


def piece(x, y):
    r = np.hypot(x, y)
    quarter = (y - np.abs(x)) / ROOT2 - GAP
    return rmin(rmin(OUTER - r, r - INNER, CORNER), quarter, CORNER)


def fold(x, y):
    swap = np.abs(x) > np.abs(y)
    return np.where(swap, y, x), np.abs(np.where(swap, x, y))


def over(under, top):
    a = top[..., 3:] + under[..., 3:] * (1 - top[..., 3:])
    rgb = (top[..., :3] * top[..., 3:] + under[..., :3] * under[..., 3:] * (1 - top[..., 3:])) / a.clip(1e-5)
    return np.dstack([rgb, a])


def band(d, dark, bright):
    """The rim's cross-section: dark at both edges, lit along its middle."""
    u = (d / RIM).clip(0, 1)
    return dark + (bright - dark) * (np.sin(np.pi * u)[..., None] ** 1.5)


def paint(d, r, aa, lit):
    t = ((r - INNER) / (OUTER - INNER)).clip(0, 1)[..., None] ** .8
    if lit:
        fill = COPPER_HUB + (COPPER_OUT - COPPER_HUB) * t
        edge = band(d, BRONZE, GOLD)
    else:
        fill = STONE * (.205 + (.095 - .205) * t)
        edge = band(d, BRONZE_DARK, BRONZE)
    mix = ((RIM - d) / aa + .5).clip(0, 1)[..., None]
    rgb = fill * (1 - mix) + edge * mix
    # the second, fine line inside the rim
    line = np.exp(-(((d - RIM - .012) / .004) ** 2))[..., None] * (.55 if lit else .32)
    rgb = rgb + ((GOLD if lit else BRONZE) - rgb) * line
    return np.dstack([rgb, (d / aa + .5).clip(0, 1) * .95])


def save(array, name):
    img = Image.fromarray((array.clip(0, 1) * 255).round().astype("uint8"), "RGBA")
    M.write_tga(os.path.join(OUT, name), np.asarray(img.resize((SIZE, SIZE), Image.LANCZOS)))


def main():
    n = SIZE * SS
    axis = (np.arange(n) + .5) / n * 2 - 1
    x, y = np.meshgrid(axis, -axis)
    r = np.hypot(x, y)
    aa = 2 / n * 1.5
    fx, fy = fold(x, y)
    d = piece(fx, fy)
    shadow = np.dstack([np.zeros(x.shape + (3,)), .6 * np.exp(d.clip(max=0) / .03) * (d < 0)])
    artout.clear(OUT, "Ring4-*.tga")
    save(over(shadow, paint(d, r, aa, False)), "Ring4-Rest.tga")
    save(paint(piece(x, y), r, aa, True), "Ring4-Lit.tga")


main()
