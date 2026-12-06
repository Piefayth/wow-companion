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
row height, and between them the wash, the same at every height, stretched. Along the row every
band is one smooth fall from the middle to the ends, stretched to the row's width (a smooth fall
has no detail to stretch). White, its strength in its alpha; laid with ADD in the window's lit
bronze (Style.Lamp), as the old one was.

The game keeps a texture for the session under its path, so a change bumps VERSION.
"""
import os
import struct
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
import artout  # noqa: E402

VERSION = 1
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion", "Art")
WIDE = 256             # pixels along the row (stretched to it)
TOP, MID, FOOT = 8, 8, 16  # the bands' pixels (Style.Lamp's): the top line's, the wash's, the foot line's
# the light as it was measured, of the strongest (the top line at the row's middle, 223 of 255 in
# the lit bronze's red: Style.Lamp's colour and alpha make it that)
TOP_MID, TOP_END = 1.0, 0.27
WASH_MID, WASH_END = 0.167, 0.015
FOOT_MID, FOOT_END = 0.73, 0.04
# down the top band from the row's edge: the line itself a pixel, a short shoulder under it (stretched
# it was five pixels of 0.76 to 0.57: here the same light in three), then the wash
TOP_FALL = (1.0, 0.62, 0.36, 0.16)
# up and down from the foot line's own pixel: its glow either side; the line FOOT_IN pixels over the row's foot
FOOT_FALL = (1.0, 0.7, 0.36, 0.12)
FOOT_IN = 6


def along(mid, end):
    """A band's strength along the row: a straight fall from its middle to its ends."""
    x = (np.arange(WIDE) + 0.5) / WIDE
    return end + (mid - end) * (1 - np.abs(2 * x - 1))


def texture():
    high = TOP + MID + FOOT
    a = np.zeros((high, WIDE))
    wash, top, foot = along(WASH_MID, WASH_END), along(TOP_MID, TOP_END), along(FOOT_MID, FOOT_END)
    a[:] = wash
    for y, k in enumerate(TOP_FALL):
        a[y] = np.maximum(a[y], wash + (top - wash) * k)
    line = high - 1 - FOOT_IN
    for d, k in enumerate(FOOT_FALL):
        for y in {line - d, line + d}:
            a[y] = np.maximum(a[y], wash + (foot - wash) * k)
    rgba = np.zeros((high, WIDE, 4), np.uint8)
    rgba[..., :3] = 255
    rgba[..., 3] = np.clip(a * 255 + 0.5, 0, 255).astype(np.uint8)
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
