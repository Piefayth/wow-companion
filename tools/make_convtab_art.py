"""Joined tabs (docs/looks.md, conversation tabs round 3): the open tab and the
border it stands on drawn as one piece, the folder tab's way. The border runs
up the open tab's sides and across its top, its feet bend into the border by a
fillet, and nothing lies between the tab and the panel under it.

    python tools/make_convtab_art.py   writes addon/WowCompanion_Agent/Art/JoinTab-<set>-<piece>-<v>.tga
                                       and target/jointabs.png (each set mocked over its
                                       neighbours at 4K's 2.7 px a unit, then 3x)

Two borders, each with its own sets (ConvLooks.lua's JOINS holds the same numbers):

- the chat well's rim (make_frame_art.py's carve(), the inset's own stone):
  the open conversation tab rises RISE above the well's top line, its face the
  well's floor slate. Inside the outline, below each column's top, the
  well's top shadow (make_frame_art.py's LIP, Window.lua's lip) follows the
  outline, so the shadow under the tab's top and the well's top are one.
  The fillets' insides carry the slate (the game's own tiling, at 4K); the
  tab's face between them is the game's stone, drawn by the look.
- the window's rim (make_frame_art.py's rim and title band, as its drawer
  joins the window): the chosen main tab rises RISE above the window's top,
  its face the title band, the rim round it; cut at the title rule's foot.

Each set is three columns, cut from one drawing of the joined outline: the
left join (the border's straight run, the fillet, the tab's side, its top
corner), the run (a column of the tab's middle, stretched by the game across
the tab) and the right join. The border's run beside the tab is the frame's own.

The game keeps a texture for the session under its path, so a change bumps
VERSION (and ConvLooks.lua's JOIN_ART); older files are deleted.
"""
import os

import numpy as np
from PIL import Image
from scipy import ndimage

import artout
from make_frame_art import (BAND, BRONZE, INSET, LINE, LIP, RIM, RULE, K, Layers, bar, brushed, carve, fit, outward,
                            rim_dark, rim_height, rim_metal, streaks)
from make_scrollbar_art import write_tga

VERSION = 1
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Art")
SLATE = os.path.join(ROOT, "addon", "WowCompanion", "Art", "%s-6.tga")  # Style.lua's STONE
PX_4K = 2.7  # 4K pixels a UI unit: the game tiles the slate a texel a pixel
DENSITY = 8  # texels a unit written
LIP_END = LIP[0][-1]
TW = 40.0  # the drawn tab's width (the run is cut from its middle)

# the conversation sets: rise over the well's top line, fillet radius, top corners' radius
WELL_SETS = {"Fillet": (28.0, 4.0, 3.0), "Low": (20.0, 3.0, 2.5), "Elbow": (28.0, 8.0, 4.0), "Mitre": (28.0, 1.2, 1.2)}
# the main tabs' set: its rise over the window's top, fillet, corners (the plaques' R)
FRAME_SETS = {"Frame": (26.0, 5.0, 4.5)}


def pot(n):
    p = 1
    while p < n:
        p *= 2
    return p


def grid(w, h, x0, y0):
    yy, xx = np.mgrid[0:int(round(h * K)), 0:int(round(w * K))]
    return x0 + (xx + 0.5) / K, y0 + (yy + 0.5) / K


def joined(base, tab, fillet, corner):
    """The outline of base and tab together: its inside corners filled by a
    fillet, its outside corners rounded. Drawn on the canvas carried on past
    its edges (the border runs on, the space over the tab stays clear), so
    neither pass reads the canvas's edge as the shape's."""
    p = int((fillet + corner + 2) * K)
    shape = np.pad(base | tab, p, mode="edge")
    grown = ndimage.distance_transform_edt(~shape) / K <= fillet
    shape = ndimage.distance_transform_edt(grown) / K > fillet
    core = ndimage.distance_transform_edt(shape) / K > corner
    return (ndimage.distance_transform_edt(~core) / K <= corner)[p:-p, p:-p]


def signed(shape):
    return (ndimage.distance_transform_edt(shape) - ndimage.distance_transform_edt(~shape)) / K


_slate = {}


def slate(shape, stem="Slate"):
    """The slate tiled over a canvas of `shape`, a texel a 4K pixel."""
    if stem not in _slate:
        src = Image.open(SLATE % stem).convert("RGB")
        n = int(round(src.width * K / PX_4K))
        _slate[stem] = np.asarray(src.resize((n, n), Image.BICUBIC), float)
    t = _slate[stem]
    reps = (shape[0] // t.shape[0] + 1, shape[1] // t.shape[1] + 1, 1)
    return np.tile(t, reps)[:shape[0], :shape[1]]


def well_set(rise, fillet, corner):
    """A conversation tab on the chat well's rim, y down from the well's top
    line minus rise (the tab's top at 0). Returns the premultiplied picture,
    its x and y origin in units (the tab's left side at x 0)."""
    side = fillet + 3
    x0, y0 = -side, -1.0
    w, h = TW + 2 * side, rise + INSET + LIP_END + 1
    xx, yy = grid(w, h, x0, y0)
    line = rise
    shape = joined(yy >= line, (xx >= 0) & (xx <= TW) & (yy >= 0), fillet, corner)
    d = signed(shape)
    pre = carve(d)
    # the slate under the fillets' insides and the well's run beside the tab,
    # down to the inset's foot: the look's stone covers the tab's own width
    floor = shape & ((xx < 0) | (xx > TW)) & (yy < line + INSET)
    a = pre[..., 3:]  # premultiplied, alpha 0..1
    pre[..., :3] = pre[..., :3] + slate(xx.shape) * floor[..., None] * (1 - a)
    pre[..., 3] = np.maximum(pre[..., 3], floor)
    # the well's top shadow, down each column from its top
    top = np.argmax(shape, axis=0) / K + y0
    below = yy - top[None, :] - INSET
    lip = np.where(shape & (below >= 0), np.interp(below, *LIP), 0)
    lip = ndimage.gaussian_filter(lip, K * 0.25)
    pre[..., :3] = pre[..., :3] * (1 - lip)[..., None]
    pre[..., 3] = pre[..., 3] + lip * (1 - pre[..., 3])
    return pre, x0, y0


def frame_set(rise, fillet, corner):
    """The chosen main tab on the window's rim, y down from the window's top
    (the tab's top at -rise), cut at the title rule's foot. The window's rim
    profile by depth inside the joined outline, the title band inside it,
    shadowed under the rim, the rule across (as make_frame_art.py's drawer)."""
    side = fillet + 3
    x0, y0 = -side, -rise - 1
    w, h = TW + 2 * side, rise + 1 + RULE[1]
    xx, yy = grid(w, h, x0, y0)
    shape = joined(yy >= 0, (xx >= 0) & (xx <= TW) & (yy >= -rise), fillet, corner)
    sd = (ndimage.distance_transform_edt(shape) / K).astype(np.float32)
    hr = np.where(shape, rim_height(sd), 0)
    rc, rh = (RULE[0] + RULE[1]) / 2, (RULE[1] - RULE[0]) / 2
    hrule = np.where((np.abs(yy - rc) < rh) & (sd > 2.5), bar(yy - RULE[0], RULE[1] - RULE[0]) * 0.85, 0)
    hrule = np.where(hrule > hr, hrule, 0)
    hgt = ndimage.gaussian_filter(np.maximum(hr, hrule), K * 0.1)
    metal = shape & (sd < RIM) | (hrule > 0)
    out = np.where(((hrule > hr) | (sd >= RIM))[..., None], np.array((0, -1.0)), outward(sd))
    col = rim_metal(hgt, BRONZE, K, out) * (1 + 0.09 * brushed(np.clip(sd, 0, 59)))[..., None]
    rule = hrule > 0
    col = np.where(rule[..., None], col * (1 + 0.07 * brushed(yy - y0, 5))[..., None], col)
    edge_r = np.minimum(np.abs(yy - RULE[0]), np.abs(yy - RULE[1]))
    dark = np.where(rule, np.clip(1 - edge_r / 0.4, 0, 1), rim_dark(sd))
    col = col + (LINE - col) * np.clip(dark, 0, 0.9)[..., None]
    band = shape & (sd >= RIM) & (yy < RULE[0])
    bcol = BAND * (1 + 0.06 * streaks(yy - y0))[..., None]
    occl = np.maximum(np.exp(-(sd - RIM) / 0.9) * 0.75, np.exp(-(RULE[0] - yy) / 0.6) * 0.45)
    bcol = bcol * (1 - np.clip(occl, 0, 0.8))[..., None]
    lay = Layers(xx.shape)
    lay.over(np.where(band[..., None], bcol, col), (metal | band).astype(float))
    return lay.pre(), x0, y0


def columns(pre, x0, y0, inner):
    """The left join, the run and the right join: the joins reach from the
    fillet's start (side units out) to `inner` in from the tab's side."""
    def cut(a, b):
        p = pre[:, int(round((a - x0) * K)):int(round((b - x0) * K))]
        w, h = (b - a), pre.shape[0] / K
        return fit(p, (pot(int(np.ceil(w * DENSITY))), pot(int(np.ceil(h * DENSITY)))))
    return {"Left": cut(x0, inner), "Run": cut(TW / 2 - 0.5, TW / 2 + 0.5), "Right": cut(TW - inner, TW - x0)}


def render():
    art, drawn = {}, {}
    for name, (rise, fillet, corner) in WELL_SETS.items():
        pre, x0, y0 = well_set(rise, fillet, corner)
        drawn[name] = (pre, x0, y0, rise)
        for piece, img in columns(pre, x0, y0, max(INSET, corner) + 1).items():
            art["%s-%s" % (name, piece)] = img
    for name, (rise, fillet, corner) in FRAME_SETS.items():
        pre, x0, y0 = frame_set(rise, fillet, corner)
        drawn[name] = (pre, x0, y0, rise)
        for piece, img in columns(pre, x0, y0, RIM + corner + 2).items():
            art["%s-%s" % (name, piece)] = img
    return art, drawn


# --- the check -----------------------------------------------------------------
#
# Each set over what lies round it in the game, at 4K's 2.7 px a unit: for a
# well set, the window's body (the slate at 0.72), a dark neighbour each side
# behind the border, the well's floor and its own top edge and lip beside
# the tab, the face's slate between the joins (tiled from the tab's left, as the
# game tiles a texture from its own corner); for the frame set, the body over
# the title band's rule. Then 3x of the left foot.

def check(art, drawn):
    from make_frame_art import TOP_H, frame_pieces, inset
    edge = inset()["Inset-TopEdge"]
    tiles = []
    for name, (pre, x0, y0, rise) in drawn.items():
        k = PX_4K
        span = 120.0
        W, H = int(span * k), int((rise + 46) * k)
        well = name in WELL_SETS
        ox, oy = 40.0, 6.0 if well else rise + 6  # the tab's left and its border's top line less rise
        img = Image.new("RGBA", (W, H), (0, 0, 0, 255))
        body = slate((H * 4, W * 4))[::4, ::4][:H, :W] * 0.72

        def place(im, x, y, w, h):
            a, b = int(round((x + ox) * k)), int(round((y + oy) * k))
            c, d = int(round((x + w + ox) * k)), int(round((y + h + oy) * k))
            img.alpha_composite(Image.fromarray(np.clip(im, 0, 255).astype(np.uint8), "RGBA").resize((c - a, d - b), Image.BILINEAR), (a, b))

        def stone(x, y, w, h, shade=1.0, stem="Slate"):
            a, b = int(round((x + ox) * k)), int(round((y + oy) * k))
            c, d = int(round((x + w + ox) * k)), int(round((y + h + oy) * k))
            src = np.asarray(Image.open(SLATE % stem).convert("RGB"), float) * shade
            rgb = np.tile(src, ((d - b) // 256 + 1, (c - a) // 256 + 1, 1))[:d - b, :c - a]
            img.alpha_composite(Image.fromarray(np.concatenate([rgb, np.full(rgb.shape[:2] + (1,), 255.0)], -1).astype(np.uint8)), (a, b))
        img.alpha_composite(Image.fromarray(np.concatenate([body, np.full(body.shape[:2] + (1,), 255.0)], -1).astype(np.uint8)), (0, 0))
        line = rise if well else 0.0
        inner = max(INSET, WELL_SETS[name][2]) + 1 if well else RIM + FRAME_SETS[name][2] + 2
        # neighbours behind the border
        for nx in (-40.0, TW + 4):
            if well:
                stone(nx, 6, 36, line - 6, 0.5)
            else:
                stone(nx, 7 - rise, 36, rise - 7, 0.5)
        if well:
            stone(-ox, line, span, 40, 1.0)
            place(edge, -ox, line, span, INSET)
            lipcol = np.zeros((int(LIP_END * 8), 4, 4))
            lipcol[..., 3] = np.interp((np.arange(lipcol.shape[0]) + 0.5) / 8, *LIP)[:, None] * 255
            place(lipcol, -ox, line + INSET, x0 + ox, LIP_END)
            place(lipcol, TW - x0, line + INSET, span - ox - TW + x0, LIP_END)
            stone(0, 0, TW, line + INSET)
        else:
            place(frame_pieces()["Frame-TopEdge"], -ox, 0, span, TOP_H)
        hpx = pre.shape[0] / K
        place(art[name + "-Left"], x0, y0, inner - x0, hpx)
        place(art[name + "-Run"], inner, y0, TW - 2 * inner, hpx)
        place(art[name + "-Right"], TW - inner, y0, TW + (-x0) - (TW - inner), hpx)
        im = img.convert("RGB")
        foot = im.crop((int((ox - 14) * k), int((oy + line - 14) * k), int((ox + 14) * k), int((oy + line + 10) * k)))
        tiles.append((im, foot.resize((foot.width * 3, foot.height * 3), Image.NEAREST)))
    Wt = max(a.width + b.width for a, b in tiles) + 36
    Ht = sum(max(a.height, b.height) + 12 for a, b in tiles) + 12
    sheet = Image.new("RGB", (Wt, Ht), (52, 50, 46))
    y = 12
    for a, b in tiles:
        sheet.paste(a, (12, y))
        sheet.paste(b, (24 + a.width, y))
        y += max(a.height, b.height) + 12
    path = os.path.join(ROOT, "target", "jointabs.png")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    sheet.save(path)
    return path


def main():
    art, drawn = render()
    artout.clear(OUT, "JoinTab-*.tga")
    for stem, img in art.items():
        write_tga(os.path.join(OUT, "JoinTab-%s-%d.tga" % (stem, VERSION)), img)
    print(len(art), "textures;", check(art, drawn))


if __name__ == "__main__":
    main()
