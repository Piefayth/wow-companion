"""The conversation tabs (docs/looks.md, conversation tabs round 4): every tab
the same tab, the open one joined to the chat well's top border as the chosen
main tab is joined to the window's rim (make_tab_art.py), the others that
same tab standing behind the border.

    python tools/make_convtab_art.py   writes addon/WowCompanion_Agent/Art/ConvTab-<set>-<piece>-<v>.tga
                                       and target/convtabs.png (each material's open tab,
                                       two resting tabs and its border at 4K's 2.7 px a
                                       unit, then 3x of the open tab's foot)

Two materials, each drawn for a tab of the same outline (TW wide in the
drawing, CORNER round at the top; the game stretches its middle):

- Stone: the chat well's own border (make_frame_art.py's carve()), the
  border the inset's top edge already draws.
- Bronze: the window's rim (rim_height(), rim_metal()) at RW wide, two thirds
  of the window's: the main tabs' language at the conversation tabs' scale.
  Its border is a rail of the same make along the well's top, over the
  inset's top edge, meeting the window's rim at each end in a T as the title
  rule does (the Rail pieces).

Each material has two sets of three columns (make_tab_art.py's columns(): the
left side, a unit of the middle, the right side):

- Join: the open tab, the border running up its sides and across its top,
  its feet bent into the border by a FILLET, RISE above the well's top line
  (the strip's height). Inside the outline the well's top shadow (make_frame_art.py's
  LIP) follows it, so the shadow under the tab's top and the well's top are
  one; the fillets' insides carry the slate. The tab's face is the game's
  stone, drawn by the look. Cut LIP_END below the border's foot.
- Rest: the same tab alone, its rim on three sides and the same shadow under
  its top, REST_H tall: the game cuts its foot off at the well's top line
  (its texture coordinates), so the border passes in front of it at any height.

The game keeps a texture for the session under its path, so a change bumps
VERSION (and ConvLooks.lua's ART); older files are deleted.
"""
import os

import numpy as np
from PIL import Image
from scipy import ndimage

import artout
from make_frame_art import (BRONZE, GAP, INSET, LINE, LIP, RIM, K, Layers, brushed, carve, fit, outward, rim_dark,
                            rim_height, rim_metal)
from make_scrollbar_art import write_tga
from make_tab_art import columns, grid, joined, pot

VERSION = 1
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Art")
SLATE = os.path.join(ROOT, "addon", "WowCompanion", "Art", "%s-6.tga")  # Style.lua's STONE
PX_4K = 2.7  # 4K pixels a UI unit: the game tiles the slate a texel a pixel
DENSITY = 8  # texels a unit written
LIP_END = LIP[0][-1]
TW = 40.0  # the drawn tab's width (the run is cut from its middle)
# ConvLooks.lua's numbers: the open tab's rise over the well's top line (the
# strip's height), its fillet, its top corners' radius; a resting tab's tallest
RISE, FILLET, CORNER = 28.0, 4.0, 3.0
REST_H = 28.0
RW = INSET  # the bronze rim's width: the inset's, so the rail covers its top edge
REACH = INSET + 1  # how far into the strip a rail's end piece reaches, past the inset's corner
# every piece standing on the well's top line is drawn on the open tab's rows
# (from a unit over the strip, JOIN_H tall), so the game maps them alike
JOIN_H = RISE + INSET + LIP_END + 1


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


def bronze(d, out=None):
    """The window's rim at RW wide on a depth field d (units in from the
    edge): its profile by depth scaled from RIM to RW, lit by its outward
    direction, the dark line outside and the lip inside; nothing deeper."""
    s = np.clip(d, 0, None) * RIM / RW
    hgt = ndimage.gaussian_filter(np.where(d >= 0, rim_height(s), 0), K * 0.1)
    col = rim_metal(hgt, BRONZE, K, outward(d) if out is None else out) * (1 + 0.09 * brushed(np.clip(s, 0, 59)))[..., None]
    col = col + (LINE - col) * np.clip(rim_dark(s), 0, 0.9)[..., None]
    lay = Layers(d.shape)
    lay.over(col, ((d >= 0) & (d < RW)).astype(float))
    return lay.pre()


def tab(material, join):
    """A tab's picture, y down from its top (the well's top line at RISE for
    a join), its left side at x 0. Returns it premultiplied and its x origin."""
    side = FILLET + 3 if join else 1.5
    x0, y0 = -side, -1.0
    h = JOIN_H if join else REST_H + 1
    xx, yy = grid(TW + 2 * side, h, x0, y0)
    body = (xx >= 0) & (xx <= TW) & (yy >= 0)
    shape = joined(yy >= RISE if join else np.zeros_like(body), body, FILLET if join else 0.0, CORNER)
    d = signed(shape)
    pre = carve(d) if material == "Stone" else bronze(d)
    if join:
        # the slate in the fillets' insides, down to the border's foot: the
        # look's stone covers the tab's own width
        floor = shape & ((xx < 0) | (xx > TW)) & (yy < RISE + INSET)
        a = pre[..., 3:]
        pre[..., :3] = pre[..., :3] + slate(xx.shape) * floor[..., None] * (1 - a)
        pre[..., 3] = np.maximum(pre[..., 3], floor)
    # the well's top shadow, down each column from its top
    top = np.argmax(shape, axis=0) / K + y0
    below = yy - top[None, :] - INSET
    lip = np.where(shape & (below >= 0), np.interp(below, *LIP), 0)
    lip = ndimage.gaussian_filter(lip, K * 0.25)
    pre[..., :3] = pre[..., :3] * (1 - lip)[..., None]
    pre[..., 3] = pre[..., 3] + lip * (1 - pre[..., 3])
    return pre, x0


def rail_end(right):
    """The bronze rail's end, meeting the window's rim in a T as the title rule
    does (make_frame_art.py's frame()): from the window's outer edge to REACH
    into the strip, on the open tab's rows (y from the rail's top)."""
    w = RIM + GAP + REACH
    xx, yy = grid(w, JOIN_H, 0, -RISE - 1)
    sw = (w - xx) if right else xx  # into the window's rim from its outer edge
    hr = np.where((sw >= 0) & (sw < RIM), rim_height(sw), 0)
    s = np.clip(yy, 0, None) * RIM / RW
    hrail = np.where((yy >= 0) & (yy < RW) & (sw > 2.5), rim_height(s), 0)
    hrail = np.where(hrail > hr, hrail, 0)  # the rim's bar runs over the rail's end
    hgt = ndimage.gaussian_filter(np.maximum(hr, hrail), K * 0.1)
    rail = hrail > 0
    out = np.where(rail[..., None], np.array((0, -1.0)), outward(sw))
    grain = np.where(rail, brushed(np.clip(s, 0, 59)), brushed(np.clip(sw, 0, 59)))
    col = rim_metal(hgt, BRONZE, K, out) * (1 + 0.09 * grain)[..., None]
    dark = np.where(rail, rim_dark(s), rim_dark(sw))
    col = col + (LINE - col) * np.clip(dark, 0, 0.9)[..., None]
    lay = Layers(xx.shape)
    lay.over(col, (((sw >= 0) & (sw < RIM) & (yy >= -1) & (yy < RW + 1)) | rail).astype(float))
    return lay.pre()


def rail_run():
    """A column of the rail away from any tab, the same rows as rail_end()."""
    xx, yy = grid(2, JOIN_H, 0, -RISE - 1)
    return bronze(yy, np.broadcast_to(np.array((0, -1.0)), yy.shape + (2,)))


def render():
    art, drawn = {}, {}
    for material in ("Stone", "Bronze"):
        for kind, join in (("Join", True), ("Rest", False)):
            pre, x0 = tab(material, join)
            drawn[material, kind] = (pre, x0)
            inner = (INSET if material == "Stone" else RW) + CORNER + 1
            for piece, img in columns(pre, x0, inner, TW, K).items():
                art["%s-%s-%s" % (material, kind, piece)] = img
    h = pot(int(np.ceil(JOIN_H * DENSITY)))
    for name, pre in (("Left", rail_end(False)), ("Right", rail_end(True))):
        drawn["Rail", name] = (pre, 0)
        art["Rail-" + name] = fit(pre, (pot(int(np.ceil((RIM + GAP + REACH) * DENSITY))), h))
    run = rail_run()
    drawn["Rail", "Run"] = (run, 0)
    art["Rail-Run"] = fit(run[:, :K], (16, h))
    return art, drawn


# --- the check -----------------------------------------------------------------
#
# Each material at 4K's 2.7 px a unit: the panel (the slate at 0.72), the
# well's floor below its top line, its border (the inset's top edge, or the
# rail), two resting tabs (their face the slate at 0.75, their art dimmed to
# 0.75, cut at the line) either side of the open tab (its face the slate,
# from its top to the border's foot). Then 3x of the open tab's left foot.

def check(art):
    from make_frame_art import inset
    edge = inset()["Inset-TopEdge"]
    k = PX_4K
    tiles = []
    for material in ("Stone", "Bronze"):
        span, H, rest = 200.0, RISE, 7.0
        W, Hp = int(span * k), int((H + 40) * k)
        ox, oy = 20.0, 4.0
        img = Image.new("RGBA", (W, Hp), (0, 0, 0, 255))

        def px(x, y):
            return int(round((x + ox) * k)), int(round((y + oy) * k))

        def place(im, x, y, w, h, tint=1.0, v=1.0):
            (a, b), (c, d) = px(x, y), px(x + w, y + h)
            im = np.clip(im, 0, 255)[:max(1, int(round(im.shape[0] * v)))].copy()
            im[..., :3] *= tint
            pic = Image.fromarray(im.astype(np.uint8), "RGBA").resize((max(1, c - a), max(1, d - b)), Image.BILINEAR)
            img.alpha_composite(pic, (a, b))

        def stone(x, y, w, h, shade):
            (a, b), (c, d) = px(x, y), px(x + w, y + h)
            src = np.asarray(Image.open(SLATE % "Slate").convert("RGB"), float) * shade
            rgb = np.tile(src, ((d - b) // 256 + 1, (c - a) // 256 + 1, 1))[:d - b, :c - a]
            img.alpha_composite(Image.fromarray(np.concatenate([rgb, np.full(rgb.shape[:2] + (1,), 255.0)], -1).astype(np.uint8)), (a, b))

        def three(prefix, xa, xb, top, h, side, inner, tint=1.0, v=1.0):
            place(art[prefix + "-Left"], xa - side, top - 1, side + inner, h, tint, v)
            place(art[prefix + "-Run"], xa + inner, top - 1, xb - xa - 2 * inner, h, tint, v)
            place(art[prefix + "-Right"], xb - inner, top - 1, inner + side, h, tint, v)
        stone(-ox, -oy, span, H + oy, 0.72)
        stone(-ox, H, span, 40, 1.0)
        inner = (INSET if material == "Stone" else RW) + CORNER + 1
        for xa in (0.0, 120.0):
            stone(xa, rest, 50, H - rest, 0.75)
            three("%s-Rest" % material, xa, xa + 50, rest, H - rest + 1, 1.5, inner, 0.75, (H - rest + 1) / (REST_H + 1))
        if material == "Stone":
            place(edge, -ox, H, span, INSET)
        else:
            place(art["Rail-Left"], -ox, -1, RIM + GAP + REACH, JOIN_H)
            place(art["Rail-Run"], -ox + RIM + GAP + REACH, -1, span - 2 * (RIM + GAP + REACH), JOIN_H)
            place(art["Rail-Right"], span - ox - (RIM + GAP + REACH), -1, RIM + GAP + REACH, JOIN_H)
        stone(60, 0, 50, H + INSET, 1.0)
        three("%s-Join" % material, 60, 110, 0, JOIN_H, FILLET + 3, inner)
        im = img.convert("RGB")
        a, b = px(46, H - 12)
        foot = im.crop((a, b, a + int(28 * k), b + int(22 * k)))
        tiles.append((im, foot.resize((foot.width * 3, foot.height * 3), Image.NEAREST)))
    Wt = max(a.width + b.width for a, b in tiles) + 36
    Ht = sum(max(a.height, b.height) + 12 for a, b in tiles) + 12
    sheet = Image.new("RGB", (Wt, Ht), (52, 50, 46))
    y = 12
    for a, b in tiles:
        sheet.paste(a, (12, y))
        sheet.paste(b, (24 + a.width, y))
        y += max(a.height, b.height) + 12
    path = os.path.join(ROOT, "target", "convtabs.png")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    sheet.save(path)
    return path


def main():
    art, _ = render()
    artout.clear(OUT, "ConvTab-*.tga")
    for stem, img in art.items():
        write_tga(os.path.join(OUT, "ConvTab-%s-%d.tga" % (stem, VERSION)), img)
    print(len(art), "textures;", check(art))


if __name__ == "__main__":
    main()
