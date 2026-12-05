"""Bar art: the fills a StatusBar draws and the frames it sits in, in the window's
language (dark stone, washed bronze, gold), a stockpile to pick from (the player,
2026-12-04: "we are using that one loading texture everywhere, even for hp bars ...
we should stockpile our-UI compatible ones; maybe some flair for the bar it sits in";
of round 1: weak, "these deserve a dedicated design agent with inspiration").

    python tools/make_bar_art.py    writes addon/WowCompanion/Art/Bar-*-<v>.tga

What the bars players pick for their unit frames have in common, and these keep: the
fill stays BRIGHT (0.7 to 1 of the tint over nearly all its height, so a class colour
stays that colour), its form is two or three bands a bar 8 px tall still shows (a lit
top, the body, a darker foot), and any pattern is a few percent of contrast.

Fills, 256 x 32, near-white, tinted with SetStatusBarColor, a plain rectangle (a
StatusBar shows the part of its texture the value reaches; the patterns tile along x):
Silk (a calm fall of light), Dome (a soft cylinder), Gloss (a glass highlight over the
top half), Ingot (flat, a lit top edge and a dark foot), Brushed (metal, fine streaks),
Hammered (beaten metal's facets), Vine (a vine scroll in low relief), Notched (a tick
every eighth: experience, progress), Liquid (a meniscus line, slow depths).

The bar is three layers on one geometry. For a fill F px tall: Bed and fill share one
rectangle; the frame is drawn OVER them, 32/22 x F tall, its caps 16/22 x F wide, the
fill's rectangle starting INSET (5/22 x F) under its top and END (8/22 x F) in from
each end. A frame is opaque wherever the fill's square corners reach and casts its
shadow on the fill, so every fill meets every frame's ends.
Bed, 16 x 32: the dark channel under the fill, stretched.
Frames, each Left and Right caps 16 x 32 and a Mid 16 x 32 the game stretches: Cut (the
window's cut-corner bronze line, as its buttons), Slot (no metal: a slot sunk in the
stone, its lower lip catching the light), Ferrule (thin bronze rails between two banded
end caps).
Spark, 32 x 32, blend ADD, as tall as the fill and centred on its leading edge.

The game keeps a texture for the session under its path, so a change bumps VERSION.
"""
import os
import struct

import numpy as np

import artout

VERSION = 2
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion", "Art")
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


def tiling_noise(w, h, seed, cells_x, cells_y):
    """Value noise that wraps along x (so the fill tiles), smooth, in [0, 1]."""
    rng = np.random.default_rng(seed)
    g = rng.random((cells_y + 1, cells_x))
    x, y = grid(w, h)
    fx, fy = x / w * cells_x, y / h * cells_y
    ix, iy = np.floor(fx).astype(int), np.floor(fy).astype(int)
    tx, ty = smooth(0, 1, fx - ix), smooth(0, 1, fy - iy)
    iy1 = np.minimum(iy + 1, cells_y)
    a, b = g[iy, ix % cells_x], g[iy, (ix + 1) % cells_x]
    c, d = g[iy1, ix % cells_x], g[iy1, (ix + 1) % cells_x]
    return (a * (1 - tx) + b * tx) * (1 - ty) + (c * (1 - tx) + d * tx) * ty


# ---- fills: each a brightness over the bar, v 0 at its top to 1 at its foot ----

W = 256


def silk(x, y, v):
    return 0.99 - 0.15 * v ** 1.4 + 0.01 * smooth(0.06, 0.0, v)


def dome(x, y, v):
    return 0.79 + 0.21 * bump(v, 0.30, 0.30) - 0.13 * smooth(0.55, 1.0, v)


def gloss(x, y, v):
    lit = 1.0 - 0.07 * v / 0.45
    body = 0.77 + 0.11 * smooth(0.45, 1.0, v)
    edge = smooth(0.43, 0.47, v)
    return lit * (1 - edge) + body * edge - 0.14 * smooth(0.93, 0.97, v)


def ingot(x, y, v):
    return 0.89 - 0.03 * v + 0.11 * smooth(0.085, 0.055, v) - 0.24 * smooth(0.89, 0.92, v)


def brushed(x, y, v):
    streak = 0.6 * tiling_noise(W, H, 21, 5, 40) + 0.4 * tiling_noise(W, H, 22, 11, 64) - 0.5
    return dome(x, y, v) * (1 + 0.10 * streak) + 0.02


def hammered(x, y, v):
    """Beaten metal: shallow dimples (a Voronoi of hammer marks, wrapping in x), each
    shadowed under its upper rim and lit on its lower slope, the ridges between catching light."""
    rng = np.random.default_rng(31)
    nx, ny = 20, 3
    px = (np.arange(nx)[None, :] + 0.15 + 0.7 * rng.random((ny, nx))) * (W / nx)
    py = (np.arange(ny)[:, None] + 0.15 + 0.7 * rng.random((ny, nx))) * (H / ny)
    f1 = np.full(x.shape, 1e9)
    f2 = np.full(x.shape, 1e9)
    dy1 = np.zeros(x.shape)
    for cx, cy in zip(px.ravel(), py.ravel()):
        dx = (x - cx + W / 2) % W - W / 2
        d = np.hypot(dx, (y - cy) * 1.15)
        nearer = d < f1
        f2 = np.where(nearer, f1, np.minimum(f2, d))
        dy1 = np.where(nearer, y - cy, dy1)
        f1 = np.where(nearer, d, f1)
    inside = smooth(0.0, 3.0, f2 - f1)
    slope = np.clip(dy1 / 6.0, -1, 1)
    return silk(x, y, v) * 0.965 + 0.045 * slope * inside + 0.04 * (1 - inside)


def vine_height(x, y):
    """The vine's relief, 0 to 1: a waving stem, a leaf at each crest and trough, a curled tendril between."""
    period = 64.0
    stem_y = H / 2 + 4.6 * np.sin(2 * np.pi * x / period)
    h = smooth(1.25, 0.55, np.abs(y - stem_y))
    for i in range(int(W / period) * 2):
        cx = period / 4 + i * period / 2  # a crest (i even: low on the bar) or a trough
        up = -1 if i % 2 else 1
        cy = H / 2 + 4.6 * up
        dx = (x - cx + W / 2) % W - W / 2
        # the leaf: a pointed lens leaning forward, springing from the stem toward the middle
        ang = -up * 0.62
        lx, ly = dx - 4.6, y - (cy - up * 4.4)
        a1 = lx * np.cos(ang) + ly * np.sin(ang)
        a2 = -lx * np.sin(ang) + ly * np.cos(ang)
        half = 2.0 * (1 - (a1 / 5.2) ** 2)
        leaf = smooth(0.0, 0.7, half - np.abs(a2)) * (np.abs(a1) < 5.2)
        vein = smooth(0.45, 0.1, np.abs(a2)) * (np.abs(a1) < 4.2)
        h = np.maximum(h, leaf * (1 - 0.45 * vein))
        # the tendril: three quarters of a ring curling back toward the stem
        tx, ty = dx + 9.0, y - (cy - up * 5.6)
        ring = smooth(0.95, 0.4, np.abs(np.hypot(tx, ty) - 2.6))
        sweep = np.arctan2(up * ty, tx)
        h = np.maximum(h, ring * (1 - smooth(1.0, 1.9, sweep) * smooth(3.0, 2.2, sweep)))
    return h


def vine(x, y, v):
    h = vine_height(x, y)
    lit = np.roll(h, -SS, axis=0) - np.roll(h, SS, axis=0)  # the relief's upper edges face the light
    return silk(x, y, v) * 0.93 + 0.085 * lit + 0.03 * h


def notched(x, y, v):
    k = (x + 16) % 32 - 16  # a tick at every 32 px: a dark cut, its far wall lit
    cut = -0.20 * smooth(0.9, 0.35, np.abs(k + 0.5)) + 0.07 * smooth(0.9, 0.35, np.abs(k - 0.8))
    return ingot(x, y, v) + cut * smooth(0.02, 0.10, v) * smooth(0.98, 0.90, v)


def liquid(x, y, v):
    depth = tiling_noise(W, H, 41, 6, 3) * 0.6 + tiling_noise(W, H, 42, 12, 5) * 0.4 - 0.5
    body = 0.79 + 0.13 * smooth(0.45, 0.95, v) + 0.16 * depth * smooth(0.2, 0.5, v)
    return body + 0.21 * bump(v, 0.13, 0.05) + 0.06 * bump(v, 0.30, 0.12) - 0.12 * smooth(0.94, 1.0, v)


FILLS = {"Silk": silk, "Dome": dome, "Gloss": gloss, "Ingot": ingot, "Brushed": brushed,
         "Hammered": hammered, "Vine": vine, "Notched": notched, "Liquid": liquid}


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


def frame_slot():
    """A slot sunk in the stone: its cut edge dark, the stone's lower lip catching the light."""
    x, y = grid(FW, H)
    L = Layers(x.shape)
    d_in = box(*opening(x, y), radius=2.5)
    cast_shadow(L, y, d_in, 0.66, 0.40)
    down_facing = np.gradient(d_in, axis=0) * SS  # 1 under the slot, -1 above it
    lip = edge(d_in - 2.7) * (1 - edge(d_in - 1.2))
    L.over(np.array((176, 156, 128.0)), 0.55 * lip * np.clip(down_facing, 0, 1))
    L.over(BLACK, 0.30 * lip * np.clip(-down_facing, 0, 1))
    L.over(STONE_DEEP * 0.5, edge(d_in - 1.5) * (1 - edge(d_in)))
    return L.pieces()


def frame_ferrule():
    """Thin bronze rails between two end caps: a banded ferrule, a stub of a finial beyond it."""
    x, y = grid(FW, H)
    L = Layers(x.shape)
    d_in = box(*opening(x, y))
    cast_shadow(L, y, d_in, 0.5, 0.30)
    # the rails, 2.5 px, over the fill's top and bottom edges
    d_rail = box(x, y, END - 1, INSET - 2.8, FW - END + 1, H - INSET + 2.8)
    L.over(BLACK, 0.8 * edge(d_rail - 1.0) * (1 - edge(d_in)))
    rail = edge(d_rail) * (1 - edge(d_in))
    L.over(metal(bead(np.clip(-d_rail / 2.8, 0, 1), np.where(y < H / 2, 1.0, -1.0))), rail)
    L.over(BLACK, 0.5 * rail * smooth(0.8, 0.0, d_in))
    # the caps: a barrel round the bar's end, lit along its upper third, two bands cut in it
    mx = np.minimum(x, FW - x)  # the distance in from the nearer end, so both caps are one drawing
    v = y / H
    d_stub = box(mx, y, 0.6, H / 2 - 4.5, 4, H / 2 + 4.5, radius=1.5)
    d_cap = box(mx, y, 2.2, 0.8, END + 0.6, H - 0.8, radius=1.6)
    barrel = 0.30 + 0.62 * bump(v, 0.30, 0.22) - 0.16 * smooth(0.7, 1.0, v)
    L.over(BLACK, 0.8 * edge(np.minimum(d_stub, d_cap) - 1.0) * (1 - rail) * (1 - edge(d_in + 1.5)))
    L.over(metal(barrel * 0.85), edge(d_stub))
    bands = -0.30 * (bump(mx, 4.3, 0.42) + bump(mx, 6.9, 0.42)) + 0.14 * (bump(mx, 3.5, 0.4) + bump(mx, 6.1, 0.4))
    L.over(metal(barrel + bands - 0.25 * smooth(1.2, 0.0, -d_cap)), edge(d_cap))
    return L.pieces()


FRAMES = {"Cut": frame_cut, "Slot": frame_slot, "Ferrule": frame_ferrule}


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
    v = VERSION
    for name, shape in FILLS.items():
        write_tga(os.path.join(OUT, f"Bar-Fill-{name}-{v}.tga"), fill(shape))
    write_tga(os.path.join(OUT, f"Bar-Bed-{v}.tga"), bed())
    for name, draw in FRAMES.items():
        for part, img in zip(("Left", "Mid", "Right"), draw()):
            write_tga(os.path.join(OUT, f"Bar-Frame-{name}-{part}-{v}.tga"), img)
    write_tga(os.path.join(OUT, f"Bar-Spark-{v}.tga"), spark())
    print("wrote", len(FILLS), "fills, a bed,", len(FRAMES), "frames, a spark")


if __name__ == "__main__":
    main()
