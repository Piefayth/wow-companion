"""Bar art: the fills a StatusBar draws and the troughs it sits in, in the window's
language (dark stone, washed bronze, gold), a stockpile to pick from (the player,
2026-12-04: "we are using that one loading texture everywhere, even for hp bars ...
we should stockpile our-UI compatible ones; maybe some flair for the bar it sits in").

    python tools/make_bar_art.py    writes addon/WowCompanion/Art/Bar-*-<v>.tga

Fills, 256 x 32, the same along their length but for a fine grain that tiles (a
StatusBar shows the part of its texture the value reaches): Grain, Fluted, Glass,
Satin and Vine are near-white, made to be tinted with SetStatusBarColor (health in a
class colour, power blue); Bronze is coloured, for progress.
Troughs, each three pieces, Left and Right caps 16 x 32 and a Mid 16 x 32 the game
stretches: Stone (a channel sunk in dark stone, bronze lips), Rail (a raised bronze
frame, a rivet at each end), Groove (a thin dark slot, gold hairlines). The fill sits
INSET from the trough's edges (4 px top and bottom, 6 px in from each end).
Spark, 32 x 32, additive: the warm glow at a progress bar's leading edge.

The game keeps a texture for the session under its path, so a change bumps VERSION.
"""
import os
import struct

import numpy as np

import artout

VERSION = 1
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion", "Art")
SS = 4  # drawn at 4x and averaged down
H = 32
INSET = 4  # the fill's inset from the trough's top and bottom (and 6 from each end)

BRONZE_DARK = np.array((40, 28, 17.0))
BRONZE = np.array((128, 96, 60.0))
BRONZE_LIT = np.array((214, 176, 120.0))
GOLD = np.array((255, 214, 120.0))
STONE = np.array((22, 21, 24.0))
STONE_DEEP = np.array((9, 8, 10.0))


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20)
    bgra = np.clip(rgba, 0, 255)[:, :, [2, 1, 0, 3]].astype(np.uint8)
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


def brushed(w, h, seed):
    """Fine streaks along the bar's length, wrapping: a sum of noise octaves stretched in x."""
    n = 0.5 * tiling_noise(w, h, seed, 8, 24) + 0.3 * tiling_noise(w, h, seed + 1, 16, 48) \
        + 0.2 * tiling_noise(w, h, seed + 2, 32, 64)
    return n - 0.5


def fill(profile, grain, seed, tint=None, extra=None):
    """A 256 x 32 fill: `profile(v)` the brightness across the bar (v 0 top to 1 bottom),
    grain the streaks' strength; tint None is near-white (tinted in game)."""
    w = 256
    x, y = grid(w, H)
    v = y / H
    lum = profile(v) + grain * brushed(w, H, seed)
    if extra is not None:
        lum = lum + extra(x, y, v)
    lum = np.clip(lum, 0, 1.15)
    base = np.ones(3) * 255 if tint is None else tint
    rgb = lum[..., None] * base
    a = np.full(x.shape + (1,), 255.0)
    return down(np.concatenate([rgb, a], axis=-1))


def grain_profile(v):
    # a soft cylinder: a bright edge at the top, the body, a darker belly
    return 0.78 + 0.22 * np.exp(-((v - 0.16) / 0.09) ** 2) - 0.28 * smooth(0.45, 1.0, v) - 0.10 * smooth(0.0, 0.06, 0.06 - v)


def fluted_profile(v):
    # three rounded flutes along the bar, each lit on its top edge
    k = (v * 3) % 1
    flute = 0.72 + 0.28 * np.sin(np.pi * k) ** 0.6 - 0.18 * smooth(0.6, 1.0, k)
    return flute * (0.92 + 0.08 * (1 - v))


def glass_profile(v):
    # liquid in a glass tube: a meniscus line near the top, a dark core, the bottom refracting light
    body = 0.55 + 0.30 * smooth(0.55, 1.0, v)
    menisc = 0.45 * np.exp(-((v - 0.14) / 0.035) ** 2)
    sheen = 0.18 * np.exp(-((v - 0.30) / 0.10) ** 2)
    return body + menisc + sheen


def satin_profile(v):
    return 0.70 + 0.25 * np.sin(np.pi * np.clip(v * 1.1, 0, 1)) ** 1.5 - 0.15 * smooth(0.7, 1.0, v)


def vine_etch(x, y, v):
    """A vine etched into the metal along the bar: a waving stem with leaves, cut darker
    with a lit lower lip (light from above)."""
    w = 256
    stem = 0.5 + 0.22 * np.sin(2 * np.pi * x / 64)
    d = np.abs(v - stem) * H
    cut = -0.30 * smooth(1.1, 0.4, d)
    lip = 0.12 * smooth(1.6, 0.9, np.abs(v - stem - 1.3 / H) * H)
    leaves = np.zeros_like(x)
    for i in range(8):
        cx = (i * 32 + 16) % w
        cy = 0.5 + 0.22 * np.sin(2 * np.pi * cx / 64)
        side = 1 if i % 2 == 0 else -1
        # a leaf springing from the stem: its base on the stem, leaning forward and out
        ang = side * 0.55
        lx, ly = cx + 3.2, cy * H + side * 2.4
        dx = ((x - lx + w / 2) % w) - w / 2
        dy = y - ly
        a1 = dx * np.cos(ang) + dy * np.sin(ang)
        a2 = -dx * np.sin(ang) + dy * np.cos(ang)
        e = (a1 / 3.6) ** 2 + (a2 / 1.5) ** 2
        leaves += -0.20 * smooth(1.0, 0.55, e)
    return cut + lip + leaves


def trough(kind):
    """Left, Mid and Right, each 16 x 32 (Mid stretched by the game): one drawing 48 wide cut in three."""
    w = 48
    x, y = grid(w, H)
    # distance inside the trough's outline, a capsule with rounded ends
    r = H / 2 - 1
    cx = np.clip(x, r + 1, w - r - 1)
    outer = r - np.hypot(x - cx, y - H / 2)  # > 0 inside
    rgb = np.zeros(x.shape + (3,))
    alpha = smooth(-0.5, 0.5, outer)
    if kind == "Stone":
        # sunk stone: dark, shadowed under the top lip, a bronze lip round the edge
        depth = smooth(0, 5, outer)
        shade = 0.65 + 0.35 * smooth(0.0, 0.5, (y - 4) / H)
        stone = STONE_DEEP + (STONE - STONE_DEEP) * depth[..., None] * shade[..., None]
        stone = stone * (1 + 0.15 * (tiling_noise(w, H, 5, 6, 4) - 0.5))[..., None]
        lip = smooth(2.6, 1.2, outer) * smooth(-0.4, 0.4, outer)
        lit = smooth(H * 0.6, 0, y)  # the upper lip catches the light
        metal = BRONZE_DARK + (BRONZE_LIT - BRONZE_DARK) * (0.25 + 0.6 * lit)[..., None]
        rgb = stone * (1 - lip[..., None]) + metal * lip[..., None]
    elif kind == "Rail":
        # a raised bronze frame 3.5 px wide, bevelled, the inside dark; a rivet at each end
        band = smooth(4.2, 3.2, outer)
        bevel = np.clip((outer - 1.75) / 1.75, -1, 1)
        top = smooth(H, 0, y)
        metal = BRONZE_DARK + (BRONZE_LIT - BRONZE_DARK) * np.clip(0.35 + 0.45 * top - 0.25 * bevel, 0, 1)[..., None]
        inner = STONE_DEEP + (STONE - STONE_DEEP) * smooth(4, 9, outer)[..., None] * 0.8
        rgb = inner * (1 - band[..., None]) + metal * band[..., None]
        for rx in (r - 2, w - r + 2):
            d = np.hypot(x - rx, y - H / 2)
            stud = smooth(2.6, 2.0, d)
            lit = np.clip(0.5 + (H / 2 - y) / 4 + (rx - x) / 8, 0, 1)
            rgb = rgb * (1 - stud[..., None]) + (BRONZE + (BRONZE_LIT - BRONZE) * lit[..., None]) * stud[..., None]
    else:  # Groove: a thin dark slot, a gold hairline above and a fainter one below
        inside = smooth(1.0, 2.0, outer)
        rgb = STONE_DEEP * np.ones(x.shape + (3,)) * (0.7 + 0.3 * inside)[..., None]
        hair = smooth(1.3, 0.6, outer) * smooth(-0.4, 0.3, outer)
        topw = np.where(y < H / 2, 1.0, 0.45)
        rgb = rgb * (1 - hair[..., None]) + (GOLD * 0.85) * (hair * topw)[..., None] + STONE_DEEP * (hair * (1 - topw))[..., None]
    img = down(np.concatenate([rgb, (alpha * 255)[..., None]], axis=-1))
    return img[:, :16], img[:, 16:32], img[:, 32:]


def spark():
    w = 32
    x, y = grid(w, H)
    d = np.hypot((x - 16) / 3.5, (y - 16) / 13)
    core = np.exp(-d ** 2 * 1.6)
    line = np.exp(-((x - 16) / 0.9) ** 2) * smooth(15, 9, np.abs(y - 16))
    a = np.clip(core * 0.9 + line * 0.8, 0, 1)
    rgb = GOLD * np.ones(x.shape + (3,)) * (0.7 + 0.3 * line)[..., None]
    return down(np.concatenate([rgb * a[..., None], (a * 255)[..., None]], axis=-1))


def main():
    artout.clear(OUT, "Bar-*.tga")
    v = VERSION
    fills = {
        "Grain": fill(grain_profile, 0.10, 11),
        "Fluted": fill(fluted_profile, 0.06, 12),
        "Glass": fill(glass_profile, 0.04, 13),
        "Satin": fill(satin_profile, 0.03, 14),
        "Vine": fill(satin_profile, 0.04, 15, extra=vine_etch),
        "Bronze": fill(grain_profile, 0.16, 16, tint=np.array((196, 150, 92.0))),
    }
    for name, img in fills.items():
        write_tga(os.path.join(OUT, f"Bar-Fill-{name}-{v}.tga"), img)
    for kind in ("Stone", "Rail", "Groove"):
        for part, img in zip(("Left", "Mid", "Right"), trough(kind)):
            write_tga(os.path.join(OUT, f"Bar-Trough-{kind}-{part}-{v}.tga"), img)
    write_tga(os.path.join(OUT, f"Bar-Spark-{v}.tga"), spark())
    print("wrote", len(fills), "fills, 3 troughs, a spark")


if __name__ == "__main__":
    main()
