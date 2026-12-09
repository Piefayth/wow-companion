"""Lamp: the light a list's row holds while it is the cursor's, our own (the player, 2026-12-06: the
row's highlight "I believe is a repurposed Blizzard one? It's a little stretched, even if it looks
pretty ok design-wise. Might want our own", "at least for the big rows").

    python tools/make_lamp_art.py      writes addon/WowCompanion/Art/Lamp-<v>.tga

What it replaces was Blizzard's Options_List_Active (187 by 21 pixels) laid over the whole row: on a
two-line row of the player's screen 1190 by 96, so its one-pixel lines stood five pixels thick and
soft. Measured there on a capture (the light added over the stone, of 255):
- a line along the row's top, 223 at the row's middle falling in a straight line to 60 at its ends;
- a wash between, 37 at the middle to 3 at the ends;
- a line a little inside the row's foot, 162 at the middle to 8 at the ends, its glow either side.
The same light, drawn so it is never stretched in its height: one texture in three bands
(Style.Lamp lays them): the top band TOP pixels, the foot band FOOT, shown a pixel a pixel at any
row height, and between them the wash. Round 2 (the player, of round 1 beside today's: "our outer
bands should be thicker and sharper I think; our gradient smoother"): each line LINE whole pixels
at its full strength, no shoulder; every fall along the row a smooth bell, no crease at the middle,
gone to nothing at the row's ends; and the texture near the row's own size (1024 by 128), its
strengths dithered before they are rounded to the 255 an alpha holds, so the wash (40 steps from
its middle to its ends) shows no bands. Round 3 ("our borders still too thin but the smooth gradient
is good"): the lines four pixels, the rest as it was. White, its strength in its alpha; laid with ADD in the
window's lit bronze (Style.Lamp), as the old one was.

The game keeps a texture for the session under its path, so a change bumps VERSION.
"""
import os
import struct
import sys

import numpy as np

_ART = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [_ART, os.path.dirname(_ART)]
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
import artout  # noqa: E402

VERSION = 3
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion", "Art")
WIDE = 1024               # pixels along the row (a row is some 1200 on the player's screen)
TOP, MID, FOOT = 8, 104, 16  # the bands' pixels (Style.Lamp's): the top line's, the wash's, the foot line's
# a line's pixels, whole, at full strength. Today's stretched line is five soft pixels on a two-line
# row (0.76 to 0.57 of its peak under a one-pixel crest), three or four on a one-line row: 2 here was
# "still too thin" (the player, round 2); 4 matches the big row's weight at full strength.
LINE = 4
# the light as it was measured, of the strongest (the top line at the row's middle, 223 of 255 in
# the lit bronze's red: Style.Lamp's colour and alpha make it that)
TOP_MID, TOP_END = 1.0, 0.27
WASH_MID, WASH_END = 0.167, 0.015
FOOT_MID, FOOT_END = 0.73, 0.04
FOOT_IN = 5               # the foot line's lower edge over the row's foot, pixels
TAPER = 0.06              # the share of the row at each end over which everything goes to nothing


def along(mid, end):
    """A band's strength along the row: a smooth bell from its middle toward its ends (no crease at
    the middle, as a straight fall has), gone to nothing over TAPER at each end."""
    x = (np.arange(WIDE) + 0.5) / WIDE
    bell = (0.5 + 0.5 * np.cos(np.pi * (2 * x - 1))) ** 0.8
    edge = np.clip(np.minimum(x, 1 - x) / TAPER, 0, 1)
    return (end + (mid - end) * bell) * (edge * edge * (3 - 2 * edge))


def texture():
    high = TOP + MID + FOOT
    a = np.zeros((high, WIDE))
    a[:] = along(WASH_MID, WASH_END)
    a[0:LINE] = along(TOP_MID, TOP_END)
    foot = high - FOOT_IN - LINE
    a[foot:foot + LINE] = along(FOOT_MID, FOOT_END)
    # dithered: a pixel is the step under or over its strength as often as its strength is between them
    noise = np.random.default_rng(7).random(a.shape)
    rgba = np.zeros((high, WIDE, 4), np.uint8)
    rgba[..., :3] = 255
    rgba[..., 3] = np.clip(np.floor(a * 255 + noise), 0, 255).astype(np.uint8)
    return rgba


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    with open(path, "wb") as f:
        f.write(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20))
        f.write(np.ascontiguousarray(rgba[..., [2, 1, 0, 3]]).tobytes())


def main():
    os.makedirs(OUT, exist_ok=True)
    artout.clear(OUT, "Lamp-*.tga")
    write_tga(os.path.join(OUT, "Lamp-%d.tga" % VERSION), texture())
    print("Lamp-%d.tga, %d by %d: bands %d, %d, %d" % (VERSION, WIDE, TOP + MID + FOOT, TOP, MID, FOOT))


if __name__ == "__main__":
    main()
