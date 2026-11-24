"""The wheels' art, in Blizzard's radial language (docs/looks.md): dark pieces
shaded from the hub, a double bronze rim, a soft shadow, a copper lit piece.

    python tools/make_ring_art.py   writes addon/SimpleController_Wheels/Art/

Each wheel is one piece drawn twice, at rest and lit, both the top piece: the ring
turns a copy into place for each direction (SetRotation), so each piece can be
greyed on its own (a direction with nothing to choose). Four-way: Ring4-{Rest,Lit}
(the picked Shield). Eight-way, round 1 (the player, 2026-11-24: to match the
four-way): Ring8-<look>-{Rest,Lit}-1, the looks in LOOKS.
The piece is one signed-distance function on the top wedge (positive inside).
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
RIM = .030
BRONZE_DARK, BRONZE = np.array([.15, .12, .085]), np.array([.60, .50, .35])
GOLD = np.array([.90, .73, .48])
STONE = np.array([1, .96, .88])
COPPER_HUB, COPPER_OUT = np.array([.74, .53, .33]), np.array([.30, .24, .17])

# the Shield four-way, as picked (round 2, 4f22947)
FOUR = dict(n=4, gap=.035, corner=.05, inner=.30, outer=.96)
# eight-way round 1: the same Shield cut in eighths, and three turns of it
LOOKS = {
    "Shield": dict(n=8, gap=.035, corner=.05, inner=.30, outer=.96),
    "Slim": dict(n=8, gap=.022, corner=.035, inner=.30, outer=.96),
    "Wide": dict(n=8, gap=.035, corner=.05, inner=.40, outer=.98),
    "Round": dict(n=8, gap=.035, corner=.09, inner=.30, outer=.96),
}


def rmin(a, b, r):
    """Intersection of two distance fields, its corner rounded to radius r."""
    return np.maximum(r, np.minimum(a, b)) - np.hypot((r - a).clip(0), (r - b).clip(0))


def piece(x, y, look):
    """The top wedge: between the hub and the rim, inside its two edges."""
    r = np.hypot(x, y)
    half = np.pi / look["n"]
    wedge = y * np.sin(half) - np.abs(x) * np.cos(half) - look["gap"]
    return rmin(rmin(look["outer"] - r, r - look["inner"], look["corner"]), wedge, look["corner"])


def over(under, top):
    a = top[..., 3:] + under[..., 3:] * (1 - top[..., 3:])
    rgb = (top[..., :3] * top[..., 3:] + under[..., :3] * under[..., 3:] * (1 - top[..., 3:])) / a.clip(1e-5)
    return np.dstack([rgb, a])


def band(d, dark, bright):
    """The rim's cross-section: dark at both edges, lit along its middle."""
    u = (d / RIM).clip(0, 1)
    return dark + (bright - dark) * (np.sin(np.pi * u)[..., None] ** 1.5)


def paint(d, r, aa, lit, look):
    t = ((r - look["inner"]) / (look["outer"] - look["inner"])).clip(0, 1)[..., None] ** .8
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


def draw(look, rest_name, lit_name):
    n = SIZE * SS
    axis = (np.arange(n) + .5) / n * 2 - 1
    x, y = np.meshgrid(axis, -axis)
    r = np.hypot(x, y)
    aa = 2 / n * 1.5
    d = piece(x, y, look)
    shadow = np.dstack([np.zeros(x.shape + (3,)), .6 * np.exp(d.clip(max=0) / .03) * (d < 0)])
    # the shadow only near its own piece: a turned copy must not shade its neighbours
    shadow[..., 3] *= (d > -.06)
    save(over(shadow, paint(d, r, aa, False, look)), rest_name)
    save(paint(d, r, aa, True, look), lit_name)


def main():
    artout.clear(OUT, "Ring4-*.tga", "Ring8-*.tga")
    draw(FOUR, "Ring4-Rest.tga", "Ring4-Lit.tga")
    for name, look in LOOKS.items():
        draw(look, f"Ring8-{name}-Rest-1.tga", f"Ring8-{name}-Lit-1.tga")


main()
