"""Ember: the light a square button of ours holds while it is the cursor's (the player, 2026-12-05:
a list row's lamp laid on a tile cut through its words, a lit hairline was "sooo subtle", a
gradient inside it "a glow in a frame"; "a glow would be good if it wasn't shit"). Drawn as the
game's own ready glows are: additive, warm, shaped to the thing, its brightness on the button's
own frame and just inside it, never a line added and never a bloom that needs room outside (the
tiles stand 8 apart).

    python tools/make_glow_art.py      writes addon/WowCompanion/Art/Ember-<v>.tga

One square texture, nine-sliced (Style.Ember), blend ADD: white, its strength in its alpha, laid in
the window's lit bronze as the row's lamp is (one highlight: the tile's glow had its own amber, the
player, 2026-12-09: "a different colour from the row highlight"). The shape is round 2's, its light
weighed as round 2's colours were (CORE, AMBER, DEEP: their brightest channel). In units from the
button's edge (the texture is PX pixels a unit):
- the frame heats: a core a unit wide on the edge, fainter a unit either side of it;
- inside, a glow that drops fast and tails long, gone by REACH units (short of a tile's picture
  and words);
- outside, a small dense bloom, gone by BLOOM units;
- lit from above: glow and bloom 1.4 at the top edge, 0.6 at the foot.

The game keeps a texture for the session under its path, so a change bumps VERSION.
"""
import os
import struct
import sys

_ART = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [_ART, os.path.dirname(_ART)]
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
import numpy as np  # noqa: E402

import artout  # noqa: E402

VERSION = 3
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion", "Art")
PX = 2          # texture pixels a unit
BLOOM = 6       # units the bloom reaches outside the edge
REACH = 22      # units the glow reaches inside it
CORNER = BLOOM + REACH   # a corner piece's side, in units (Style.Ember's)
MID = 16        # units of stretched middle in the texture
CORE = np.array([255, 216, 138]) / 255.0
AMBER = np.array([230, 160, 60]) / 255.0
DEEP = np.array([168, 100, 28]) / 255.0


def light(inside, outside, top):
    """The light added at each point: inside and outside are units from the edge (one of them 0),
    top 1 at the button's top edge and 0 at its foot. -> rgb, each 0..1 and more."""
    lit = 0.6 + 0.8 * top
    isin = outside <= 0
    rgb = np.zeros(inside.shape + (3,))
    # the frame's heat
    core = np.where(isin, np.clip(1 - inside, 0, 1), 0)
    flank = np.where(isin, np.clip(1 - np.abs(inside - 1.5), 0, 1), np.clip(1 - outside, 0, 1)) * 0.6
    rgb += core[..., None] * CORE + flank[..., None] * AMBER
    # the glow inside carries the light (the frame alone read as "a lit frame"): 0.55 at the edge,
    # about 0.22 at 6, none at REACH
    tail = np.exp(-REACH / 6.6)
    glow = np.where(isin, np.clip(0.55 * (np.exp(-inside / 6.6) - tail) / (1 - tail), 0, 1), 0) * lit
    t = np.clip(inside / REACH, 0, 1)[..., None]
    rgb += glow[..., None] * (AMBER * (1 - t) ** 1.5 + DEEP * (1 - (1 - t) ** 1.5))
    # the bloom outside
    bloom = np.where(isin, 0, 0.35 * np.exp(-(outside / (BLOOM * 0.5)) ** 1.6)) * lit
    bloom = np.where(outside >= BLOOM, 0, bloom)
    rgb += bloom[..., None] * AMBER
    return rgb


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    with open(path, "wb") as f:
        f.write(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20))
        f.write(np.ascontiguousarray(rgba[..., [2, 1, 0, 3]]).tobytes())


def texture():
    side = (2 * CORNER + MID) * PX
    ss = 4
    n = side * ss
    yy, xx = (np.mgrid[0:n, 0:n] + 0.5) / (PX * ss)          # in units from the texture's top left
    lo, hi = BLOOM, 2 * CORNER + MID - BLOOM                 # the button's edges, in units
    dx = np.maximum(np.maximum(lo - xx, xx - hi), 0)
    dy = np.maximum(np.maximum(lo - yy, yy - hi), 0)
    outside = np.hypot(dx, dy)
    inside = np.where(outside > 0, 0, np.minimum(np.minimum(xx - lo, hi - xx), np.minimum(yy - lo, hi - yy)))
    top = np.clip(1 - (yy - lo) / (hi - lo), 0, 1)
    rgb = light(inside, outside, top)
    rgb = rgb.reshape(side, ss, side, ss, 3).mean(axis=(1, 3))
    alpha = np.clip(rgb.max(axis=2), 0, 1)
    out = np.dstack([np.ones_like(rgb), alpha])
    return (out * 255 + 0.5).astype(np.uint8)


def main():
    os.makedirs(OUT, exist_ok=True)
    artout.clear(OUT, "Ember-*.tga")
    write_tga(os.path.join(OUT, f"Ember-{VERSION}.tga"), texture())
    print(f"Ember-{VERSION}.tga, {(2 * CORNER + MID) * PX} px square, corners {CORNER} units")


if __name__ == "__main__":
    main()
