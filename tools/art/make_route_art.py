"""The way's dots on the maps (the player, 2026-12-10: "different line styles? Polestar's dots were always cool"):
Route.lua's Dots, Dashes and Glow styles draw the walk with these, tinted in the line's own colours (walks gold,
flights sky blue) by vertex colour, so each texture is white.

    python tools/guard.py tools/art/make_route_art.py      writes addon/WowCompanion_Pins/Art/Route*-<v>.tga

- RouteDot: a round dot filling its square, its edge smoothed over about a pixel at the size it is drawn most (a 4 px
  dot from a 32 px texture: EDGE of its radius), so it stays round when the game scales it. Drawn once as the
  core and once larger and dark as its rim (Polestar's breadcrumbs: a 4 px dot, a 1 px rim).
- RouteGlow: a soft light for the Glow style, laid additively under a small core: a bright middle falling off as
  exp(-(r / SOFT)^2), gone to nothing at the square's edge (no hard circle where it ends).

The game keeps a texture for the session under its path, so a change bumps VERSION.
"""
import os
import struct
import sys

_ART = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [_ART, os.path.dirname(_ART)]
import numpy as np  # noqa: E402

import artout  # noqa: E402

VERSION = 1
ROOT = os.path.join(_ART, "..", "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Pins", "Art")
SIDE = 32     # pixels a side of each texture
EDGE = 0.35  # the dot's edge smoothed over this share of its radius (about a pixel at the 3 to 4 px it is drawn)
SOFT = 0.45   # the glow's fall, as a share of the square's half side


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    with open(path, "wb") as f:
        f.write(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20))
        f.write(np.ascontiguousarray(rgba[..., [2, 1, 0, 3]]).tobytes())


def radius():
    """each pixel's distance from the middle, as a share of the half side (sampled 4 x 4 a pixel)"""
    ss = 4
    c = (np.arange(SIDE * ss) + 0.5) / ss - SIDE / 2
    x, y = np.meshgrid(c, c)
    return np.sqrt(x * x + y * y) / (SIDE / 2), ss


def shrink(a, ss):
    return a.reshape(SIDE, ss, SIDE, ss).mean(axis=(1, 3))


def dot():
    r, ss = radius()
    alpha = shrink(np.clip((1 - r) / EDGE, 0, 1), ss)
    return alpha


def glow():
    r, ss = radius()
    fall = np.exp(-(r / SOFT) ** 2) - np.exp(-(1 / SOFT) ** 2)
    alpha = shrink(np.clip(fall / fall.max(), 0, 1) * (r < 1), ss)
    return alpha


def rgba(alpha):
    out = np.zeros((SIDE, SIDE, 4), dtype=np.uint8)
    out[..., :3] = 255
    out[..., 3] = np.round(alpha * 255).astype(np.uint8)
    return out


def main():
    os.makedirs(OUT, exist_ok=True)
    artout.clear(OUT, "RouteDot-*.tga", "RouteGlow-*.tga")
    write_tga(os.path.join(OUT, f"RouteDot-{VERSION}.tga"), rgba(dot()))
    write_tga(os.path.join(OUT, f"RouteGlow-{VERSION}.tga"), rgba(glow()))
    print(f"RouteDot-{VERSION}.tga, RouteGlow-{VERSION}.tga, {SIDE} px square")


if __name__ == "__main__":
    main()
