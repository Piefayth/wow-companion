"""The Companion window's foot (Window.lua's WC.Window.Foot): with the keyboard
and mouse, the buttons the window offers (every key the legend would say)
hang below its bottom rim on a drawer of the window's own make, shown only
while there is something to press.

    python tools/make_foot_art.py   writes addon/WowCompanion_Agent/Art/Foot-<Left|Run|Right>-<v>.tga

The drawer is ConvMenu's drawer (make_frame_art.py's drawer()) turned to hang:
the window's bottom rim runs on straight across it, the drawer's own rim, the
rim's profile by depth, bends up into the window's by an elbow at each side,
its bottom corners cut at 45 degrees as the window's are; inside it the title
band's dark slate, shadowed under the rims. Drawn once, TW wide, and cut as
the chosen main tab is (make_tab_art.py's columns()): Left from SIDE outside
its left side to INNER inside it, a unit of its middle (the same all along:
the band's grain runs along it) that the game stretches, and Right; each from
the rim's inner edge (RIM over the window's bottom edge) down to the drawer's
foot, DEPTH under it. The joins hold the window's rim beside the drawer, put
over the window's own (make_frame_art.py's profile, the same depth function).
Its buttons are our own (Style.ButtonLook: the slab every button of ours is,
28 tall), so the drawer is deep enough to hold one with 5 clear over and under
it, the room a lit button's glow takes (4: at 3 clear it touched the drawer's
rims, on a capture; it was 24 deep for words struck into its band with no plate; the player,
2026-12-06: "mouse button looks like shit when we have nice buttons", and of
the window's own foot strip, "too small for our button art").

The game keeps a texture for the session under its path, so a change bumps
VERSION (and Window.lua's FOOT_ART).
"""
import glob
import os

import numpy as np
from scipy import ndimage

import artout
import make_frame_art as fa
import make_tab_art as mt
from make_frame_art import BRONZE, LINE, Layers, brushed, outward, rim_dark, rim_height, rim_metal, slate
from make_scrollbar_art import write_tga
import sys
_ART = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [_ART, os.path.dirname(_ART)]
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

VERSION = 4
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Art")
RIM = fa.RIM
# Window.lua's FOOT_DEPTH, FOOT_SIDE, FOOT_INNER: the drawer's depth under the
# window's edge, its joins' reach outside its sides and inside them
DEPTH, SIDE, INNER = 44.0, 9.0, 11.0
ELBOW = 6.0  # the radius the drawer's rim bends up into the window's by
CUT = 3.0  # its bottom corners cut at 45 degrees
TW = 40.0  # the drawn drawer's width (its run is cut from the middle)


def drawer():
    """The drawer under the window's bottom rim: y down from the window's
    bottom edge (the rim from -RIM to 0), x from its left side (0) to TW;
    returns the premultiplied picture from (-SIDE, -RIM) and its x origin."""
    k = fa.K
    x0, y0 = -SIDE, -RIM
    xx, yy = mt.grid(TW + 2 * SIDE, RIM + DEPTH + 0.5, x0, y0)
    box = (xx >= 0) & (xx <= TW) & (yy >= -1) & (yy <= DEPTH)
    box &= (xx + DEPTH - yy >= CUT) & (TW - xx + DEPTH - yy >= CUT)
    shape = mt.joined(yy < 0, box, ELBOW, 0.4)
    sd = (ndimage.distance_transform_edt(shape) / k).astype(np.float32)
    sw = -yy  # into the window's rim from its outer edge
    # members by height, the higher showing where they overlap, with the way each
    # faces for its light (rim_metal's out): as make_frame_art.py's drawer()
    h = np.zeros(xx.shape)
    dark = np.zeros(xx.shape)
    grain = np.zeros(xx.shape)
    face = np.broadcast_to(np.array((0, 1.0)), xx.shape + (2,))
    m = np.zeros(xx.shape, bool)

    def add(mask, hh, dd, gg, oo):
        nonlocal h, dark, grain, face, m
        won = mask & (~m | (hh > h))
        h, dark, grain = np.where(won, hh, h), np.where(won, dd, dark), np.where(won, gg, grain)
        face = np.where(won[..., None], oo, face)
        m = m | mask
    # the window's rim, straight on across the drawer; the drawer's own rim round it
    add((sw > 0) & (sw < RIM), rim_height(sw), rim_dark(sw), brushed(np.clip(sw, 0, fa.N - 1)), np.array((0, 1.0)))
    add((sw <= 0) & (sd > 0) & (sd < RIM), rim_height(sd), rim_dark(sd), brushed(np.clip(sd, 0, fa.N - 1)), outward(sd, k))
    hgt = ndimage.gaussian_filter(h, k * 0.1)
    col = rim_metal(hgt, BRONZE, k, face) * (1 + 0.09 * grain)[..., None]
    col = col + (LINE - col) * np.clip(dark, 0, 0.9)[..., None]
    # the band: the title band's dark slate, shadowed under the window's rim and the drawer's
    band = (yy >= 0) & (sd >= RIM)
    bcol = slate(yy.shape, "foot")
    occl = np.maximum(np.exp(-(sd - RIM) / 0.9) * 0.75, np.exp(-yy / 0.9) * 0.75)
    bcol = bcol * (1 - np.clip(occl, 0, 0.8))[..., None]
    lay = Layers(xx.shape)
    lay.over(np.where(band[..., None], bcol, col), (m | band).astype(float))
    return lay.pre(), x0


def render():
    pre, x0 = drawer()
    return mt.columns(pre, x0, INNER, TW)


def main():
    art = render()
    # earlier versions only: this one's files are rewritten in place while it is drawn
    artout.clear(OUT, *[os.path.basename(p) for p in glob.glob(os.path.join(OUT, "Foot-*.tga"))
                        if not p.endswith("-%d.tga" % VERSION)])
    for stem, img in art.items():
        write_tga(os.path.join(OUT, "Foot-%s-%d.tga" % (stem, VERSION)), np.clip(np.asarray(img, float), 0, 255))
    print(len(art), "textures")


if __name__ == "__main__":
    main()
