"""Trial, round 2: the four-way wheel in Blizzard's radial language (docs/looks.md):
dark pieces shaded from the hub, double bronze rims, a soft shadow, a copper lit piece.

    python tools/make_ring4_trial.py   writes addon/WowCompanion/Art/Ring4-<look>-{Rest,Lit}-2.tga

Rest is the whole wheel; Lit is the top piece, turned by SetRotation for the rest.
"""
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_scrollbar_art as M  # noqa: E402

OUT = os.path.join(M.ROOT, "addon", "WowCompanion", "Art")
SIZE, SS = 512, 2
ROOT2 = np.sqrt(2)
BRONZE_DARK, BRONZE = np.array([.15, .12, .085]), np.array([.60, .50, .35])
GOLD = np.array([.90, .73, .48])
STONE = np.array([1, .96, .88])
COPPER_HUB, COPPER_OUT = np.array([.74, .53, .33]), np.array([.30, .24, .17])

# gap between pieces, corner radius, inner and outer radius, hub ring, outer ring, rim width
LOOKS = {
    "Shield": dict(gap=.035, corner=.05, inner=.30, outer=.96, hub=False, ring=False, rim=.030),
    "ShieldHub": dict(gap=.030, corner=.05, inner=.35, outer=.96, hub=True, ring=False, rim=.030),
    "Bound": dict(gap=.028, corner=.035, inner=.35, outer=.89, hub=True, ring=True, rim=.026),
    "Spoked": dict(gap=.012, corner=.012, inner=.34, outer=.92, hub=True, ring=True, rim=.024),
    "WideHub": dict(gap=.014, corner=.016, inner=.42, outer=.92, hub=True, ring=True, rim=.024),
    "Soft": dict(gap=.050, corner=.100, inner=.33, outer=.96, hub=True, ring=False, rim=.036),
}


def rmin(a, b, r):
    """Intersection of two distance fields, its corner rounded to radius r."""
    return np.maximum(r, np.minimum(a, b)) - np.hypot((r - a).clip(0), (r - b).clip(0))


def piece(x, y, look):
    r = np.hypot(x, y)
    quarter = (y - np.abs(x)) / ROOT2 - look["gap"]
    c = look["corner"]
    return rmin(rmin(look["outer"] - r, r - look["inner"], c), quarter, c)


def fold(x, y):
    swap = np.abs(x) > np.abs(y)
    return np.where(swap, y, x), np.abs(np.where(swap, x, y))


def over(under, top):
    a = top[..., 3:] + under[..., 3:] * (1 - top[..., 3:])
    rgb = (top[..., :3] * top[..., 3:] + under[..., :3] * under[..., 3:] * (1 - top[..., 3:])) / a.clip(1e-5)
    return np.dstack([rgb, a])


def layer(rgb, alpha):
    return np.dstack([rgb, alpha])


def band(d, width, dark, bright):
    """A rim's cross-section: dark at both edges, lit along its middle."""
    u = (d / width).clip(0, 1)
    return dark + (bright - dark) * (np.sin(np.pi * u)[..., None] ** 1.5)


def ring_layer(r, radius, half, aa):
    d = half - np.abs(r - radius)
    return layer(band(d, half, BRONZE_DARK, BRONZE), (d / aa + .5).clip(0, 1))


def paint_piece(d, r, look, aa, lit):
    span = look["outer"] - look["inner"]
    t = ((r - look["inner"]) / span).clip(0, 1)[..., None] ** .8
    rim = look["rim"]
    if lit:
        fill = COPPER_HUB + (COPPER_OUT - COPPER_HUB) * t
        edge = band(d, rim, BRONZE, GOLD)
    else:
        fill = STONE * (.205 + (.095 - .205) * t)
        edge = band(d, rim, BRONZE_DARK, BRONZE)
    mix = ((rim - d) / aa + .5).clip(0, 1)[..., None]
    rgb = fill * (1 - mix) + edge * mix
    # the second, fine line inside the rim
    line = np.exp(-(((d - rim - .012) / .004) ** 2))[..., None] * (.55 if lit else .32)
    rgb = rgb + ((GOLD if lit else BRONZE) - rgb) * line
    return layer(rgb, (d / aa + .5).clip(0, 1) * .95)


def draw(look, x, y, aa):
    r = np.hypot(x, y)
    fx, fy = fold(x, y)
    d = piece(fx, fy, look)
    canvas = np.zeros(x.shape + (4,))
    if look["ring"]:
        edge = look["outer"] + .065
        disc = edge - r
        canvas = over(canvas, layer(np.zeros(x.shape + (3,)), (.6 * np.exp(disc.clip(max=0) / .025))))
        canvas = over(canvas, layer(np.broadcast_to(STONE * .055, x.shape + (3,)), (disc / aa + .5).clip(0, 1) * .95))
    else:
        canvas = over(canvas, layer(np.zeros(x.shape + (3,)), .6 * np.exp(d.clip(max=0) / .03) * (d < 0)))
    canvas = over(canvas, paint_piece(d, r, look, aa, False))
    if look["hub"]:
        canvas = over(canvas, ring_layer(r, look["inner"] - .035, .026, aa))
    if look["ring"]:
        canvas = over(canvas, ring_layer(r, look["outer"] + .035, .022, aa))
    return canvas


def save(array, name):
    img = Image.fromarray((array.clip(0, 1) * 255).round().astype("uint8"), "RGBA")
    M.write_tga(os.path.join(OUT, name), np.asarray(img.resize((SIZE, SIZE), Image.LANCZOS)))


def main():
    n = SIZE * SS
    axis = (np.arange(n) + .5) / n * 2 - 1
    x, y = np.meshgrid(axis, -axis)
    aa = 2 / n * 1.5
    for name, look in LOOKS.items():
        save(draw(look, x, y, aa), f"Ring4-{name}-Rest-2.tga")
        save(paint_piece(piece(x, y, look), np.hypot(x, y), look, aa, True), f"Ring4-{name}-Lit-2.tga")
        print(name)


main()
