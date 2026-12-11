"""The way's line and marks on the maps (the player, 2026-12-10: of round 1's styles, "I kinda hate the aliasing on all
of the options"; of round 2, "let's ship the dashes, the AA helped"): Route.lua draws every line and dash, and the
marks where the way changes, with these, tinted in the line's own colours (walks gold, flights sky blue) by vertex
colour, so each texture is white. Nothing of the way is drawn with a hard edge.

    python tools/guard.py tools/art/make_route_art.py      writes addon/WowCompanion_Pins/Art/Route*-<v>.tga

- RouteLine: a Line's texture (as Blizzard's flight paths: a Line drawn with _UI-Taxi-Line), white along its length,
  its cross-section opaque in the middle and falling to nothing over SOFT pixels at each side: Route.lua draws each
  line that much wider than its width (Route.lua's SOFT, a pixel), so its sides are smooth at any angle. LINE pixels
  across at the 6 it is drawn (a 4 px line and a pixel each side): the client makes no mipmaps for our files, so a
  texture far larger than its place samples only some of its pixels and its edge shimmers.
- RouteDot: a round mark, opaque to EDGE of its radius and falling to nothing at its rim: Route.lua draws it a pixel
  wider each side than the mark, so the fall is that pixel. DOT pixels a side: at most four times the size it is
  drawn, for the same reason. Drawn as a dark disc under a white one where the way changes (a flight master, a
  boat's stop).

Round 2 (RouteLine-2, RouteDot-2, RouteGlow-2; the dots' and glow's styles) is at c5b12866. The game keeps a texture
for the session under its path, so a change bumps VERSION.
"""
import os
import struct
import sys

_ART = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [_ART, os.path.dirname(_ART)]
import numpy as np  # noqa: E402

import artout  # noqa: E402

VERSION = 2
ROOT = os.path.join(_ART, "..", "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Pins", "Art")
LINE = 16        # pixels across the line's texture (and 8 along it)
LINE_DRAWN = 6   # pixels it is drawn across (Route.lua: a 4 px line and SOFT each side)
SOFT = 1         # pixels it falls off over at each side, drawn
DOT = 32         # pixels a side of the mark's texture
DOT_DRAWN = 10   # pixels a mark is drawn across, about (9 on the minimap and a pixel each side)
SS = 8           # samples a pixel each way


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    with open(path, "wb") as f:
        f.write(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20))
        f.write(np.ascontiguousarray(rgba[..., [2, 1, 0, 3]]).tobytes())


def rgba(alpha):
    out = np.zeros(alpha.shape + (4,), dtype=np.uint8)
    out[..., :3] = 255
    out[..., 3] = np.round(np.clip(alpha, 0, 1) * 255).astype(np.uint8)
    return out


def line():
    """the cross-section: distance from the middle as a share of the half width; opaque to 1 - edge, then a linear fall
    (the edge the share of the half width SOFT pixels are, drawn); each texel the mean over its samples"""
    edge = 2 * SOFT / LINE_DRAWN
    v = (np.arange(LINE * SS) + 0.5) / (LINE * SS) * 2 - 1
    a = np.clip((1 - np.abs(v)) / edge, 0, 1).reshape(LINE, SS).mean(axis=1)
    return np.repeat(a[:, None], 8, axis=1)


def dot():
    edge = 2 * SOFT / DOT_DRAWN
    c = (np.arange(DOT * SS) + 0.5) / SS - DOT / 2
    x, y = np.meshgrid(c, c)
    r = np.sqrt(x * x + y * y) / (DOT / 2)
    return np.clip((1 - r) / edge, 0, 1).reshape(DOT, SS, DOT, SS).mean(axis=(1, 3))


def main():
    os.makedirs(OUT, exist_ok=True)
    artout.clear(OUT, "RouteDot-*.tga", "RouteLine-*.tga")
    write_tga(os.path.join(OUT, f"RouteLine-{VERSION}.tga"), rgba(line()))
    write_tga(os.path.join(OUT, f"RouteDot-{VERSION}.tga"), rgba(dot()))
    print(f"RouteLine-{VERSION}.tga ({LINE} across), RouteDot-{VERSION}.tga ({DOT} a side)")


if __name__ == "__main__":
    main()
