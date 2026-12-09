"""The Companion window's tabs (Window.lua; conversation tabs round 3's G6,
the player's pick, 2026-12-02): the chosen tab is the window's rim rising round
the title band, joined to it; the others are slate plaques behind the rim.

    python tools/make_tab_art.py   writes addon/WowCompanion_Agent/Art/Tab-Idle-<v>.tga and
                                   Tab-Chosen-<Left|Run|Right>-<v>.tga

The idle plaque: one piece a tab, the same for every tab (the names are the
game's), drawn in UI units on a canvas of U texels a unit, PLAQUE units, at its
rect in Window.lua: its top PLAQUE_UP over the window's top, the plaque from x
X0 to X1, its head HEAD down, its foot running off the piece's bottom, under
the rim. A trim on the three sides that show, of the rim's own metal
(make_frame_art.py's bar() and rim_metal()), the rim's bronze times IDLE.

The tuck: the plaque runs on behind the rim, so the slot between them is
dark. The face and the trim darken over the last TUCK units above the rim's
top line, steeply at the line, as stone does in a crevice; the trim runs
straight down into the rim at its full width.

The chosen tab (chosen()): the rim's profile by depth inside the outline of
the window and the tab together (joined()), the tab RISE over the window's top
from x X0 to X1, its feet bent into the rim by a FILLET, its top corners
CORNER round; inside, the title band, shadowed under the rim, and the rule
across, as the window's top pieces are (make_frame_art.py's frame()). Cut at
the rule's foot into three columns (columns()): the left join (the rim's run,
the fillet, the tab's side and corner), a unit of the tab's middle the game
stretches, and the right join. The focus glow (make_focus_art.py) is drawn
round chosen_shape().

The game keeps a texture for the session under its path, so a change bumps
VERSION (and Window.lua's TAB_ART); older files are deleted.
"""
import os
import artout

import numpy as np
from PIL import Image

from scipy import ndimage

import make_frame_art as fa
from make_frame_art import (BRONZE, LINE, RULE, Layers, bar, brushed, fit, outward, rim_dark, rim_height,
                            rim_metal, slate)
from make_scrollbar_art import U, Pen, ribbon, shadow, ucanvas, write_tga
import sys
_ART = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [_ART, os.path.dirname(_ART)]
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Art")
SLATE = os.path.join(ROOT, "addon", "WowCompanion", "Art", "%s-6.tga")  # Style.lua's STONE
VERSION = 7
PLAQUE = (80, 34)  # Window.lua's PLAQUE_W, PLAQUE_H
PLAQUE_UP = 30  # Window.lua's: the rim's top line, from the piece's top
HEAD = 7  # Window.lua's IDLE_HEAD
X0, X1, R = 3, 77, 4.5  # the plaque's sides and its corners' radius (the chosen tab's sides too)
TRIM = 0.85  # the trim's half-width, on the plaque's edge
EDGE = TRIM + 0.3  # the plaque's outer edge out from its outline: the trim and its dark line
TUCK = 3.2  # units above the rim the plaque starts into the slot's shade
PX_4K = 2.7  # 4K pixels a UI unit: the game tiles the slate a texel a pixel
IDLE = 0.7  # the idle tabs' trim: the rim's bronze this much darker
# the chosen tab: its rise over the window's top, the fillet its feet bend by,
# its top corners' radius (Window.lua's RISE, JOIN_SIDE = FILLET + 3, JOIN_INNER = RIM + CORNER + 2)
RISE, FILLET, CORNER = 26.0, 5.0, 4.5
DENSITY = 8  # texels a unit written, for the chosen tab
TW = 40.0  # the drawn chosen tab's width (its run is cut from the middle)


def pot(n):
    p = 1
    while p < n:
        p *= 2
    return p


_slate = {}


def stone(c, m, lit=False):
    """The chat's slate where m is, at the game's own scale (the lighter one
    when lit: make_button_art.py's)."""
    stem, k = ("SlateLight", 1.45) if lit else ("Slate", 1.0)
    key = (stem, c.s)
    if key not in _slate:
        src = Image.open(SLATE % stem).convert("RGB")
        n = int(round(src.width * U * c.s / PX_4K))
        _slate[key] = np.asarray(src.resize((n, n), Image.BICUBIC), float)
    t = _slate[key]
    reps = (c.H // t.shape[0] + 1, c.W // t.shape[1] + 1, 1)
    c.over(np.tile(t, reps)[:c.H, :c.W] * k, m)


def arc(cx, cy, r, a0, a1, n=16):
    t = np.radians(np.linspace(a0, a1, n))
    return [(cx + r * np.cos(a), cy + r * np.sin(a)) for a in t]


def outline(head, foot=PLAQUE[1] + 10):
    """The plaque's edge, in piece units: up the left from below the piece,
    round its head, down the right."""
    return [(X0, foot)] + arc(X0 + R, head + R, R, 180, 270) + arc(X1 - R, head + R, R, 270, 360) + [(X1, foot)]


def tuck(c):
    """Each canvas row's light left in the slot under the rim: 1 above it,
    falling over TUCK units to its line, steepest there."""
    yy = (np.arange(c.H) / c.s - c.pad) / U
    t = np.clip((PLAQUE_UP - yy) / TUCK, 0, 1)
    return (0.3 + 0.7 * (1 - (1 - t) ** 2.4))[:, None, None]


def trim(c, m, pal):
    """The trim where m is: a bar of the rim's make across it, in the rim's
    metal in pal, its shadow and the rim's dark line round it."""
    k = U * c.s  # samples a unit
    shadow(c, m, 0.4)
    ring = ndimage.gaussian_filter(ndimage.maximum_filter(m, size=int(0.6 * k) | 1), k * 0.06)
    c.over(np.broadcast_to(LINE, c.rgb.shape), ring * 0.9)
    d = ndimage.distance_transform_edt(m > 0.5) / k  # units in from its edge
    hgt = ndimage.gaussian_filter(bar(d, 2 * TRIM), k * 0.1)
    c.over(rim_metal(hgt, pal, k), m)


def plaque():
    w, h = PLAQUE
    c = ucanvas(w, h)
    pen = Pen(c, h)
    edge = outline(HEAD)
    m = pen.mask([edge])
    shadow(c, m, 0.7)
    stone(c, m)
    trim(c, pen.mask([ribbon(np.array(edge, float), TRIM)]), tuple(col * IDLE for col in BRONZE))
    c.rgb = c.rgb * tuck(c)
    return c.final()


# --- the chosen tab, joined to the rim ----------------------------------------------

def grid(w, h, x0, y0, k=fa.K):
    yy, xx = np.mgrid[0:int(round(h * k)), 0:int(round(w * k))]
    return x0 + (xx + 0.5) / k, y0 + (yy + 0.5) / k


def joined(base, tab, fillet, corner, k=fa.K):
    """The outline of base and tab together (masks, k samples a unit): its
    inside corners filled by a fillet, its outside corners rounded. Drawn on
    the canvas carried on past its edges (the border runs on, the space over
    the tab stays clear), so neither pass reads the canvas's edge as the
    shape's."""
    p = int((fillet + corner + 2) * k)
    shape = np.pad(base | tab, p, mode="edge")
    grown = ndimage.distance_transform_edt(~shape) / k <= fillet
    shape = ndimage.distance_transform_edt(grown) / k > fillet
    core = ndimage.distance_transform_edt(shape) / k > corner
    return (ndimage.distance_transform_edt(~core) / k <= corner)[p:-p, p:-p]


def chosen_shape(xx, yy, k):
    """The window and the chosen tab as one outline, at points in the plaque
    piece's units (the window's top at PLAQUE_UP), k samples a unit."""
    return joined(yy >= PLAQUE_UP, (xx >= X0) & (xx <= X1) & (yy >= PLAQUE_UP - RISE), FILLET, CORNER, k)


def chosen():
    """The chosen tab on the window's rim, y down from the window's top (the
    tab's top at -RISE), cut at the title rule's foot, its left side at x 0.
    Returns the premultiplied picture and its x origin in units."""
    side = FILLET + 3
    x0, y0 = -side, -RISE - 1
    xx, yy = grid(TW + 2 * side, RISE + 1 + RULE[1], x0, y0)
    shape = joined(yy >= 0, (xx >= 0) & (xx <= TW) & (yy >= -RISE), FILLET, CORNER)
    k = fa.K
    sd = (ndimage.distance_transform_edt(shape) / k).astype(np.float32)
    hr = np.where(shape, rim_height(sd), 0)
    rc, rh = (RULE[0] + RULE[1]) / 2, (RULE[1] - RULE[0]) / 2
    hrule = np.where((np.abs(yy - rc) < rh) & (sd > 2.5), bar(yy - RULE[0], RULE[1] - RULE[0]) * 0.85, 0)
    hrule = np.where(hrule > hr, hrule, 0)
    hgt = ndimage.gaussian_filter(np.maximum(hr, hrule), k * 0.1)
    metal = shape & (sd < fa.RIM) | (hrule > 0)
    out = np.where(((hrule > hr) | (sd >= fa.RIM))[..., None], np.array((0, -1.0)), outward(sd))
    col = rim_metal(hgt, BRONZE, k, out) * (1 + 0.09 * brushed(np.clip(sd, 0, 59)))[..., None]
    rule = hrule > 0
    col = np.where(rule[..., None], col * (1 + 0.07 * brushed(yy - y0, 5))[..., None], col)
    edge_r = np.minimum(np.abs(yy - RULE[0]), np.abs(yy - RULE[1]))
    dark = np.where(rule, np.clip(1 - edge_r / 0.4, 0, 1), rim_dark(sd))
    col = col + (LINE - col) * np.clip(dark, 0, 0.9)[..., None]
    band = shape & (sd >= fa.RIM) & (yy < RULE[0])
    bcol = slate(yy.shape, "tab")
    occl = np.maximum(np.exp(-(sd - fa.RIM) / 0.9) * 0.75, np.exp(-(RULE[0] - yy) / 0.6) * 0.45)
    bcol = bcol * (1 - np.clip(occl, 0, 0.8))[..., None]
    lay = Layers(xx.shape)
    lay.over(np.where(band[..., None], bcol, col), (metal | band).astype(float))
    return lay.pre(), x0


def columns(pre, x0, inner, tw=TW, k=fa.K):
    """A drawn tab's left join, run and right join: the joins reach from the
    picture's edge (x0, its left; as far past the right side) to `inner` in
    from the tab's side, the run is a unit of the tab's middle; each averaged
    down to power-of-two sides at DENSITY texels a unit."""
    def cut(a, b):
        p = pre[:, int(round((a - x0) * k)):int(round((b - x0) * k))]
        w, h = (b - a), pre.shape[0] / k
        return fit(p, (pot(int(np.ceil(w * DENSITY))), pot(int(np.ceil(h * DENSITY)))))
    return {"Left": cut(x0, inner), "Run": cut(tw / 2 - 0.5, tw / 2 + 0.5), "Right": cut(tw - inner, tw - x0)}


def main():
    idle = Image.fromarray(np.clip(plaque(), 0, 255).astype(np.uint8), "RGBA")
    # stretched to power-of-two sides (the game draws it at its rect)
    art = {"Idle": np.asarray(idle.resize((pot(idle.width), pot(idle.height)), Image.LANCZOS))}
    pre, x0 = chosen()
    for piece, im in columns(pre, x0, fa.RIM + CORNER + 2).items():
        art["Chosen-" + piece] = im
    artout.clear(OUT, "Tab-*.tga")
    for stem, im in art.items():
        write_tga(os.path.join(OUT, "Tab-%s-%d.tga" % (stem, VERSION)), np.asarray(im))
    print(len(art), "textures")


if __name__ == "__main__":
    main()
