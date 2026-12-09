"""Bar art: the fill a StatusBar draws and the frame it sits in, in the window's language
(dark stone, washed bronze, gold), for every bar of ours (the player, 2026-12-04: "we are
using that one loading texture everywhere, even for hp bars ... we should stockpile our-UI
compatible ones"; round 2's pick: "start with Silk/Cut"; the looks not picked are at 664dcb5).

    python tools/make_bar_art.py       writes addon/WowCompanion/Art/Bar-*-<v>.tga, and the
                                       fill into addon/SimpleController/Art/ (the suite needs
                                       nothing of ours, so its bars carry their own copy)

The fill stays BRIGHT (0.85 to 1 of the tint over its height, so a class colour stays that
colour), two bands a bar 8 px tall still shows: a lit top, a calm fall to the foot.

Silk, 256 x 32, near-white, tinted with SetStatusBarColor, a plain rectangle.
The bar is three layers on one geometry (Style.Bar). For a bar B px tall: the frame is B
tall, its caps B/2 wide; the fill's rectangle starts INSET (5/32 x B) under its top and
bottom and END (8/32 x B) in from each end; Bed and fill share that rectangle, the frame
is drawn OVER them, opaque wherever the fill's square corners reach, its shadow on the fill.
Bed, 16 x 32: the dark channel under the fill, stretched.
Cut, Left and Right caps 16 x 32 and a Mid 16 x 32 the game stretches: the window's
cut-corner bronze line, as its buttons.
Spark, 32 x 32, blend ADD, as tall as the fill and centred on its leading edge.

The game keeps a texture for the session under its path, so a change bumps VERSION.
"""
import os
import struct

import numpy as np

import artout
import sys
_ART = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [_ART, os.path.dirname(_ART)]
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

VERSION = 2
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion", "Art")
SUITE = os.path.join(ROOT, "addon", "SimpleController", "Art")
SS = 4  # drawn at 4x and averaged down
H = 32
FILL = 22  # the fill's height where the frame is 32
INSET = (H - FILL) // 2  # the fill's top under the frame's top
END = 8  # the fill's end in from the frame's end

BRONZE_DARK = np.array((40, 28, 17.0))
BRONZE = np.array((128, 96, 60.0))
BRONZE_LIT = np.array((224, 188, 132.0))
GOLD = np.array((255, 214, 120.0))
STONE = np.array((22, 21, 24.0))
STONE_DEEP = np.array((9, 8, 10.0))
BLACK = np.zeros(3)


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20)
    bgra = np.clip(np.rint(rgba), 0, 255)[:, :, [2, 1, 0, 3]].astype(np.uint8)
    with open(path, "wb") as f:
        f.write(header + bgra.tobytes())


def grid(w, h):
    """Pixel-centre coordinates at SS times: x in [0, w), y in [0, h)."""
    ys, xs = np.mgrid[0:h * SS, 0:w * SS]
    return (xs + 0.5) / SS, (ys + 0.5) / SS


def down(img):
    h, w = img.shape[0] // SS, img.shape[1] // SS
    return img.reshape(h, SS, w, SS, -1).mean(axis=(1, 3))


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def bump(x, at, width):
    return np.exp(-((x - at) / width) ** 2)


# ---- fills: each a brightness over the bar, v 0 at its top to 1 at its foot ----

W = 256


def silk(x, y, v):
    return 0.99 - 0.15 * v ** 1.4 + 0.01 * smooth(0.06, 0.0, v)


FILLS = {"Silk": silk}


def fill(shape):
    x, y = grid(W, H)
    lum = np.clip(shape(x, y, y / H), 0, 1)
    rgba = np.concatenate([np.repeat(lum[..., None] * 255, 3, axis=-1), np.full(x.shape + (1,), 255.0)], axis=-1)
    return down(rgba)


def bed():
    x, y = grid(16, H)
    v = y / H
    lum = 0.55 + 0.45 * smooth(0.0, 0.8, v)
    rgb = STONE_DEEP + (STONE * 1.25 - STONE_DEEP) * lum[..., None]
    return down(np.concatenate([rgb, np.full(x.shape + (1,), 255.0)], axis=-1))


# ---- frames: layers laid over one another (straight colour, a coverage each), then cut in three ----

FW = 48  # Left 16, Mid 16, Right 16


class Layers:
    def __init__(self, shape):
        self.rgb = np.zeros(shape + (3,))  # premultiplied
        self.a = np.zeros(shape)

    def over(self, colour, cover):
        cover = np.clip(cover, 0, 1)
        colour = np.broadcast_to(colour, self.rgb.shape)
        self.rgb = self.rgb * (1 - cover[..., None]) + colour * cover[..., None]
        self.a = self.a * (1 - cover) + cover

    def pieces(self):
        img = down(np.concatenate([self.rgb, self.a[..., None]], axis=-1))
        a = img[..., 3:4]
        img = np.concatenate([np.where(a > 0, img[..., :3] / np.maximum(a, 1e-6), 0), a * 255], axis=-1)
        return img[:, :16], img[:, 16:32], img[:, 32:]


def box(x, y, x0, y0, x1, y1, cut=0.0, radius=0.0):
    """Signed distance to a box (negative inside), its corners cut at 45 degrees or rounded."""
    qx = np.abs(x - (x0 + x1) / 2) - (x1 - x0) / 2
    qy = np.abs(y - (y0 + y1) / 2) - (y1 - y0) / 2
    if radius:
        qx, qy = qx + radius, qy + radius
        return np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - radius
    return np.maximum(np.maximum(qx, qy), (qx + qy + cut) / np.sqrt(2))


def edge(d):
    """Coverage of the inside of a signed distance, a pixel's soft edge."""
    return np.clip(0.5 - d, 0, 1)


def metal(t):
    """Washed bronze by brightness t: dark, bronze, lit."""
    t = np.clip(t, 0, 1)[..., None]
    return np.where(t < 0.5, BRONZE_DARK + (BRONZE - BRONZE_DARK) * t * 2, BRONZE + (BRONZE_LIT - BRONZE) * (t * 2 - 1))


def bead(across, up):
    """A raised bead's brightness: `across` 0 at its outer edge to 1 at its inner, `up` how far
    its outer side faces the light (1 the top run, -1 the bottom)."""
    return 0.47 + 0.36 * up * np.cos(np.pi * across) + 0.16 * bump(across, 0.4, 0.22)


def opening(x, y):
    """The fill's rectangle, half a pixel proud so no seam shows when the frame is scaled."""
    return x, y, END - 0.5, INSET - 0.5, FW - END + 0.5, H - INSET + 0.5


def cast_shadow(layers, y, d_in, top, sides):
    """The frame's shadow on the fill: deep under the top run, a little round the rest."""
    shade = top * np.exp(-np.maximum(y - INSET, 0) / 1.5) + sides * np.exp(np.minimum(d_in, 0) / 1.1)
    layers.over(BLACK, np.clip(shade, 0, 0.8) * edge(d_in))


def frame_cut():
    """The window's cut-corner bronze line: a bead 3 px wide, a dark line round it."""
    x, y = grid(FW, H)
    L = Layers(x.shape)
    d_in = box(*opening(x, y), cut=4.5)
    d_out = box(x, y, END - 3.5, INSET - 3.5, FW - END + 3.5, H - INSET + 3.5, cut=5.6)
    cast_shadow(L, y, d_in, 0.5, 0.30)
    L.over(BLACK, 0.8 * edge(d_out - 1.0) * (1 - edge(d_in)))
    up = -np.gradient(d_out, axis=0) * SS
    rim = edge(d_out) * (1 - edge(d_in))
    L.over(metal(bead(np.clip(-d_out / 3.0, 0, 1), up)), rim)
    L.over(BLACK, 0.55 * rim * smooth(0.9, 0.0, d_in))  # the bead's inner foot, where it meets the fill
    return L.pieces()


FRAMES = {"Cut": frame_cut}


def spark():
    """The fill's leading edge: a hot line, its light falling back over the fill and a little ahead."""
    x, y = grid(32, H)
    k = x - 16
    tall = 1 - 0.55 * np.abs(y - H / 2) / (H / 2)
    line = bump(k, 0, 1.0)
    glow = np.where(k < 0, np.exp(k / 6.5), np.exp(-k / 1.8)) * tall ** 1.5
    a = np.clip(0.95 * line * (0.55 + 0.45 * tall) + 0.55 * glow, 0, 1)
    white = np.clip(line * tall, 0, 1)[..., None]
    rgb = GOLD * (1 - 0.6 * white) + 255 * 0.6 * white
    return down(np.concatenate([rgb * np.ones(x.shape + (1,)), (a * 255)[..., None]], axis=-1))


def main():
    artout.clear(OUT, "Bar-*.tga")
    artout.clear(SUITE, "Bar-*.tga")
    os.makedirs(SUITE, exist_ok=True)
    v = VERSION
    for name, shape in FILLS.items():
        img = fill(shape)
        write_tga(os.path.join(OUT, f"Bar-Fill-{name}-{v}.tga"), img)
        write_tga(os.path.join(SUITE, f"Bar-Fill-{name}-{v}.tga"), img)
    write_tga(os.path.join(OUT, f"Bar-Bed-{v}.tga"), bed())
    for name, draw in FRAMES.items():
        for part, img in zip(("Left", "Mid", "Right"), draw()):
            write_tga(os.path.join(OUT, f"Bar-Frame-{name}-{part}-{v}.tga"), img)
    write_tga(os.path.join(OUT, f"Bar-Spark-{v}.tga"), spark())
    print("wrote the fill, the bed, the frame, the spark")


if __name__ == "__main__":
    main()
