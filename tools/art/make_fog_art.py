"""The Compendium map's fog edges (WowCompanion_Compendium's BookMap.lua, Grid.lua's G.Fog).

    python tools/guard.py tools/art/make_fog_art.py   writes addon/WowCompanion_Compendium/Art/Fog-*-<VERSION>.tga

The fog over unwalked ground fades out over the half cell next to walked ground: its
alpha is s(distance to the nearest walked cell / half a cell), s a smoothstep. A fog
cell's quarter (half a cell a side) is then one of three pieces, by which of its three
neighbours toward that corner are walked (G.Fog), drawn here for the top left quarter
(the walked side at the left, the top or the corner), white, the fade in the alpha; the
window tints them the fog's colour and mirrors them for the other quarters:
  Edge   the side neighbour or the one above walked: s(u), the fade along x
  Mitre  both walked: s(min(u, v)), the distance to two walked sides
  Round  only the corner neighbour walked: s(min(1, hypot(u, v))), round about the corner
The field is the same either side of every quarter's edge, so the pieces meet with no seam.
The game keeps a texture for the session under its path: a change bumps VERSION (and
BookMap.lua's FOG_VERSION).
"""
import math
import os
import struct
import sys

_ART = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [_ART, os.path.dirname(_ART)]
import artout  # noqa: E402

VERSION = 1
SIZE = 64
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Compendium", "Art")


def smooth(t):
    t = min(1.0, max(0.0, t))
    return t * t * (3 - 2 * t)


def save(alpha, name):
    """A white SIZE x SIZE TGA, alpha(u, v) at each pixel's centre (u right, v down, 0-1)."""
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, SIZE, SIZE, 32, 8 | 0x20)
    px = bytearray()
    for j in range(SIZE):
        for i in range(SIZE):
            a = alpha((i + 0.5) / SIZE, (j + 0.5) / SIZE)
            px += bytes((255, 255, 255, int(round(a * 255))))
    with open(os.path.join(OUT, "Fog-%s-%d.tga" % (name, VERSION)), "wb") as f:
        f.write(header + bytes(px))


def main():
    os.makedirs(OUT, exist_ok=True)
    artout.clear(OUT, "Fog-*.tga")
    save(lambda u, v: smooth(u), "Edge")
    save(lambda u, v: smooth(min(u, v)), "Mitre")
    save(lambda u, v: smooth(math.hypot(u, v)), "Round")


main()
