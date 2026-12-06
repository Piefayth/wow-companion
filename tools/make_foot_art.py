"""The Companion window's foot (Window.lua's WC.Window.Foot): with the keyboard
and mouse, the buttons the window offers (the agent's offer, Cancel newest)
hang below its bottom rim on a small drawer of the window's own make, shown
only while there is something to press.

    python tools/make_foot_art.py   writes addon/WowCompanion_Agent/Art/Foot-<Left|Run|Right|Glow>-<v>.tga
                                    and target/foot/foot.png (the window's foot at 4K, 2.7 px a
                                    unit: the drawer at rest, a button under the mouse and one
                                    held, and 3x zooms of its joins to the rim)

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
A button on it is its words struck into the band, as the close button's
cross is (no plate of its own); under the mouse Glow, the window's focus glow,
lies behind them.

The game keeps a texture for the session under its path, so a change bumps
VERSION (and Window.lua's FOOT_ART).
"""
import glob
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

import artout
import make_frame_art as fa
import make_tab_art as mt
from make_frame_art import BAND, BRONZE, LINE, Layers, bar, brushed, fit, outward, rim_dark, rim_height, rim_metal, streaks
from make_scrollbar_art import FOCUS_GLOW, write_tga
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

VERSION = 1
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Art")
RIM = fa.RIM
# Window.lua's FOOT_DEPTH, FOOT_SIDE, FOOT_INNER: the drawer's depth under the
# window's edge, its joins' reach outside its sides and inside them
DEPTH, SIDE, INNER = 24.0, 9.0, 11.0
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
    bcol = BAND * (1 + 0.06 * streaks(yy + 30))[..., None]
    occl = np.maximum(np.exp(-(sd - RIM) / 0.9) * 0.75, np.exp(-yy / 0.9) * 0.75)
    bcol = bcol * (1 - np.clip(occl, 0, 0.8))[..., None]
    lay = Layers(xx.shape)
    lay.over(np.where(band[..., None], bcol, col), (m | band).astype(float))
    return lay.pre(), x0


def glow():
    """The light behind a button's words under the mouse: the focus glow's
    colour, soft, wider than tall; for ADD blending, stretched to the words."""
    w, h = 64, 32
    yy, xx = np.mgrid[0:h, 0:w]
    u, v = (xx + 0.5) / w * 2 - 1, (yy + 0.5) / h * 2 - 1
    r = np.hypot(np.clip(np.abs(u) - 0.3, 0, None) / 0.7, v)
    a = np.clip(1 - r, 0, 1) ** 1.8 * 0.8  # warm and plain under the words, soft at its edge
    img = np.zeros((h, w, 4))
    img[..., :3] = FOCUS_GLOW
    img[..., 3] = a * 255
    return img


def press():
    """A button held down: the band under it pressed in, darker, an inner
    shadow along its top; stretched to the button."""
    w, h = 64, 32
    yy, xx = np.mgrid[0:h, 0:w]
    u, v = (xx + 0.5) / w, (yy + 0.5) / h
    edge = np.minimum.reduce([u * w / 6, (1 - u) * w / 6, v * h / 4, (1 - v) * h / 10])  # soft at its sides
    a = 0.5 * np.clip(edge, 0, 1) + 0.6 * np.exp(-v * h / 5) * np.clip(edge * 2, 0, 1)
    img = np.zeros((h, w, 4))
    img[..., 3] = np.clip(a, 0, 1) * 255
    return img


DIVIDER = (4.0, 14.0)  # Window.lua's FOOT_DIVIDER: a divider's width and length


def divider():
    """Between two buttons: a short bar of the rim's make hanging from it,
    its foot rounded, its dark line round it (make_frame_art.py's bar(),
    rim_metal())."""
    k = fa.K
    w, h = DIVIDER
    xx, yy = mt.grid(w, h, 0, 0)
    half = 1.0
    d = np.minimum(half - np.abs(xx - w / 2), np.where(yy < h - half, h, half - np.hypot(xx - w / 2, yy - (h - half))))
    hgt = ndimage.gaussian_filter(bar(np.clip(d, 0, None), 2 * half) * (d > 0), k * 0.08)
    col = rim_metal(hgt, BRONZE, k)
    col = col + (LINE - col) * np.clip(1 - d / 0.35, 0, 0.9)[..., None]
    lay = Layers(xx.shape)
    lay.over(np.zeros(3), ndimage.gaussian_filter(np.clip((d + 0.6) / 0.6, 0, 1), k * 0.3) * 0.5)  # its shadow on the band
    lay.over(col, np.clip((d + 0.3) / 0.3, 0, 1))
    return fit(lay.pre(), (32, 128))


def render():
    pre, x0 = drawer()
    art = mt.columns(pre, x0, INNER, TW)
    art["Glow"] = glow()
    art["Press"] = press()
    art["Divider"] = divider()
    return art


# --- the check: the window's foot at 4K ----------------------------------------------

PX = 2.7
W, H = 760.0, 520.0  # the medium window
BELOW = 34.0  # units shown under the window
NAME, NAME_LIT = (199, 176, 135), (250, 235, 199)  # Style.lua's NAME, NAME_LIT
RIGHT, PAD, GAP = 30.0, 9.0, 10.0  # Window.lua's FOOT_RIGHT, FOOT_PAD, FOOT_GAP
MARGIN = RIM + 5  # Window.lua's FOOT_MARGIN: the buttons from the drawer's sides


def tga(name):
    return np.asarray(Image.open(os.path.join(OUT, name)).convert("RGBA"), float)


class Shot:
    """The window's lower part at 4K: x, y in units from its top left."""

    def __init__(self, top):
        self.top = top
        w = int(round((W + 24) * PX))
        h = int(round((H - top + BELOW) * PX))
        self.ox, self.oy = 12 * PX, -top * PX
        self.im = Image.new("RGBA", (w, h), (34, 38, 30, 255))

    def px(self, x, y):
        return int(round(self.ox + x * PX)), int(round(self.oy + y * PX))

    def put(self, img, x0, y0, x1, y1, add=False):
        a, b = self.px(x0, y0)
        c, d = self.px(x1, y1)
        if c <= a or d <= b:
            return
        im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGBA").resize((c - a, d - b), Image.BILINEAR)
        if add:
            base = np.asarray(self.im, float)
            src = np.asarray(im, float)
            base[b:d, a:c, :3] += src[..., :3] * src[..., 3:] / 255
            self.im = Image.fromarray(np.clip(base, 0, 255).astype(np.uint8), "RGBA")
        else:
            self.im.alpha_composite(im, (a, b))

    def tile(self, name, x0, y0, x1, y1, k=1.0):
        a, b = self.px(x0, y0)
        c, d = self.px(x1, y1)
        src = np.asarray(Image.open(fa.SLATE % name).convert("RGB")).astype(float)
        rgb = np.tile(src, ((d - b) // src.shape[0] + 1, (c - a) // src.shape[1] + 1, 1))[:d - b, :c - a] * k
        im = np.concatenate([rgb, np.full(rgb.shape[:2] + (1,), 255.0)], -1)
        self.im.alpha_composite(Image.fromarray(np.clip(im, 0, 255).astype(np.uint8), "RGBA"), (a, b))

    def text(self, x, y, s, col, dy=0):
        dr = ImageDraw.Draw(self.im)
        font = ImageFont.truetype("arial.ttf", int(round(12 * PX)))
        sx, sy = self.px(x, y + dy)
        dr.text((sx + PX, sy + PX), s, font=font, fill=(0, 0, 0, 255), anchor="mm")
        dr.text((sx, sy), s, font=font, fill=tuple(col) + (255,), anchor="mm")


def words_width(s):
    font = ImageFont.truetype("arial.ttf", 120)
    return font.getlength(s) / 10  # GameFontNormal's 12 units


def foot(art, labels, hover=None, held=None):
    """The window's foot with labels on the drawer (right to left, as
    Window.lua's Foot lays them), hover under the mouse, held pressed."""
    top = H - 90
    sh = Shot(top)
    sh.tile("Slate", RIM, top, W - RIM, H - RIM, 0.72)
    # the chat well's foot (the ask box's, with the mouse) over the legend's strip
    frame = {n: tga("Frame-%s-22.tga" % n) for n in ("LeftEdge", "RightEdge", "BottomEdge", "BottomLeftCorner",
                                                     "BottomRightCorner")}
    inset = {n: tga("Inset-%s-22.tga" % n) for n in ("LeftEdge", "RightEdge", "BottomEdge", "BottomLeftCorner",
                                                     "BottomRightCorner", "TopEdge", "TopLeftCorner", "TopRightCorner")}
    x0, x1, b = RIM + fa.GAP, W - RIM - fa.GAP, H - RIM - fa.FOOT
    sh.tile("Slate", x0 + 3, b - 28 + 3, x1 - 3, b - 3)
    for n, r in (("TopLeftCorner", (x0, b - 28, x0 + 4, b - 24)), ("TopRightCorner", (x1 - 4, b - 28, x1, b - 24)),
                 ("TopEdge", (x0 + 4, b - 28, x1 - 4, b - 24)), ("BottomLeftCorner", (x0, b - 4, x0 + 4, b)),
                 ("BottomRightCorner", (x1 - 4, b - 4, x1, b)), ("BottomEdge", (x0 + 4, b - 4, x1 - 4, b)),
                 ("LeftEdge", (x0, b - 24, x0 + 4, b - 4)), ("RightEdge", (x1 - 4, b - 24, x1, b - 4))):
        sh.put(inset[n], *r)
    sh.put(frame["LeftEdge"], 0, top, RIM, H - RIM)
    sh.put(frame["RightEdge"], W - RIM, top, W, H - RIM)
    sh.put(frame["BottomLeftCorner"], 0, H - RIM, RIM, H)
    sh.put(frame["BottomRightCorner"], W - RIM, H - RIM, W, H)
    sh.put(frame["BottomEdge"], RIM, H - RIM, W - RIM, H)
    # the drawer, as Window.lua's Foot lays it: the buttons right to left from
    # RIGHT in, each its words' width and PAD each side, GAP apart
    widths = [words_width(s) + 2 * PAD for s in labels]
    inner = sum(widths) + GAP * (len(widths) - 1)
    right = W - RIGHT
    left = right - inner - 2 * MARGIN
    y0, y1 = H - RIM, H + DEPTH + 0.5  # Window.lua's FOOT_H
    sh.put(art["Left"], left - SIDE, y0, left + INNER, y1)
    sh.put(art["Run"], left + INNER, y0, right - INNER, y1)
    sh.put(art["Right"], right - INNER, y0, right + SIDE, y1)
    x = right - MARGIN
    mid = H + (DEPTH - RIM) / 2
    band = DEPTH - RIM
    for i, (s, w) in enumerate(zip(labels, widths)):
        if s == hover:
            sh.put(art["Glow"], x - w, H + 1, x, H + band - 1, add=True)
        if s == held:
            sh.put(art["Press"], x - w, H, x, H + band)
        sh.text(x - w / 2, mid, s, NAME_LIT if s == hover else NAME, dy=1 if s == held else 0)
        if i < len(labels) - 1:
            dx = x - w - GAP / 2
            sh.put(art["Divider"], dx - DIVIDER[0] / 2, H - 0.5, dx + DIVIDER[0] / 2, H - 0.5 + DIVIDER[1])
        x -= w + GAP
    return sh.im.convert("RGB"), (left, right)


def check(art):
    folder = os.path.join(ROOT, "target", "foot")
    os.makedirs(folder, exist_ok=True)
    labels = ["Cancel newest", "Reload UI"]
    rest, (left, right) = foot(art, labels)
    live = foot(art, labels, hover="Reload UI", held="Cancel newest")[0]
    alone = foot(art, ["Reload UI"])[0]
    sh = Shot(H - 90)
    up = lambda im, box, n=3: im.crop(box).resize(((box[2] - box[0]) * n, (box[3] - box[1]) * n), Image.NEAREST)
    yb = sh.px(0, H)[1]
    zl = up(rest, (sh.px(left, 0)[0] - 60, yb - 40, sh.px(left, 0)[0] + 60, yb + 70))
    zr = up(rest, (sh.px(right, 0)[0] - 60, yb - 40, sh.px(right, 0)[0] + 60, yb + 70))
    rows = [[rest], [live], [alone], [zl, zr]]
    width = max(sum(i.width for i in r) + 12 * len(r) for r in rows) + 12
    height = sum(max(i.height for i in r) + 12 for r in rows) + 12
    sheet = Image.new("RGB", (width, height), (52, 50, 46))
    y = 12
    for r in rows:
        x = 12
        for i in r:
            sheet.paste(i, (x, y))
            x += i.width + 12
        y += max(i.height for i in r) + 12
    path = os.path.join(folder, "foot.png")
    sheet.save(path)
    return path


def main():
    art = render()
    # earlier versions only: this one's files are rewritten in place while it is drawn
    artout.clear(OUT, *[os.path.basename(p) for p in glob.glob(os.path.join(OUT, "Foot-*.tga"))
                        if not p.endswith("-%d.tga" % VERSION)])
    for stem, img in art.items():
        write_tga(os.path.join(OUT, "Foot-%s-%d.tga" % (stem, VERSION)), np.clip(np.asarray(img, float), 0, 255))
    print(len(art), "textures;", check(art))


if __name__ == "__main__":
    main()
