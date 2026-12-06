"""The arrow of our own navigation (addon/WowCompanion_Nav): what points the way, in the window's
look (bronze, the slate, the gold of a chosen row; Style.lua's palette), drawn for rotation: each
texture points up from its middle, the pivot the game turns it about (Texture:SetRotation), and its
light is the same whichever way it points (a ridge along its own axis, a halo round it, never a
light from one side of the screen).

    python tools/make_arrow_art.py            writes addon/WowCompanion_Nav/Art/<Look>-<v>.tga and
                                              a sheet of every look over the slate (SHEET)

Round 1 (docs/looks.md), three looks (drawn again as version 2 before the player saw them: the tips pulled
in, as the halo at them reached the texture's edge and its cut turned with the arrow):
  Needle   a slim kite, its front half gold and its back half dark bronze, a lit spine: a compass's
  Head     a broad arrowhead notched at the back, gold with a bronze rim and a lit ridge
  Dart     a small arrowhead turning inside Ring, a fixed bronze ring on a disc of the slate, ticked
           at its four quarters
Each is SIDE pixels square (the game shows it at 56 units: Arrow.lua's SIDE), its halo inside it at every turn.
The game keeps a texture for the session under its path, so a change bumps VERSION.
"""
import math
import os
import struct
import tempfile
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
import artout  # noqa: E402

VERSION = 2
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Nav", "Art")
SHEET = os.environ.get("ARROW_SHEET") or os.path.join(tempfile.gettempdir(), "arrow-sheet.png")  # never shipped
SIDE = 128
SS = 4  # supersampling a side

GOLD = np.array([1.0, 0.82, 0.18])
GOLD_LIT = np.array([1.0, 0.93, 0.62])
BRONZE = np.array([0.78, 0.66, 0.45])
BRONZE_DEEP = np.array([0.42, 0.31, 0.18])  # Style's icon line
LINE = np.array([0.12, 0.09, 0.06])
SLATE = np.array([0.16, 0.17, 0.19])


def grid():
    n = SIDE * SS
    yy, xx = (np.mgrid[0:n, 0:n] + 0.5) / SS
    # the texture's middle is the pivot; y up
    return xx - SIDE / 2, SIDE / 2 - yy


def sdf_polygon(x, y, pts):
    """Signed distance to a closed polygon (negative inside), in pixels."""
    d = np.full(x.shape, np.inf)
    inside = np.zeros(x.shape, bool)
    n = len(pts)
    for i in range(n):
        (ax, ay), (bx, by) = pts[i], pts[(i + 1) % n]
        ex, ey = bx - ax, by - ay
        t = np.clip(((x - ax) * ex + (y - ay) * ey) / (ex * ex + ey * ey), 0, 1)
        d = np.minimum(d, np.hypot(x - ax - t * ex, y - ay - t * ey))
        cross = ((ay > y) != (by > y)) & (x < (bx - ax) * (y - ay) / (by - ay + 1e-12) + ax)
        inside ^= cross
    return np.where(inside, -d, d)


def cover(d, soft=0.6):
    """How much of a pixel a shape of signed distance d covers."""
    return np.clip(0.5 - d / soft, 0, 1)


def over(dst, rgb, a):
    """Lay colour rgb at alpha a over dst (rgba, premultiplied)."""
    a = a[..., None]
    dst[..., :3] = rgb * a + dst[..., :3] * (1 - a)
    dst[..., 3:] = a + dst[..., 3:] * (1 - a)


def halo(dst, d, reach, strength):
    """A soft dark halo round a shape: the arrow stands off any ground, whichever way it points."""
    a = np.where(d > 0, strength * np.exp(-(d / reach) ** 2), strength)
    over(dst, LINE, a)


def ridge(x, y, axis_width):
    """1 on the arrow's own axis, falling off to the sides: the light on a ridge along it."""
    return np.clip(1 - np.abs(x) / axis_width, 0, 1)


def finish(img):
    img = img.reshape(SIDE, SS, SIDE, SS, 4).mean(axis=(1, 3))
    a = img[..., 3:]
    rgb = np.where(a > 1e-4, img[..., :3] / np.maximum(a, 1e-4), 0)
    return (np.dstack([np.clip(rgb, 0, 1), np.clip(a, 0, 1)]) * 255 + 0.5).astype(np.uint8)


def needle():
    x, y = grid()
    tip, tail, half = 50, -44, 12
    kite = [(0, tip), (half, 0), (0, tail), (-half, 0)]
    d = sdf_polygon(x, y, kite)
    img = np.zeros(x.shape + (4,))
    halo(img, d, 7, 0.55)
    over(img, LINE, cover(d - 1.6))
    front = (y > 0)[..., None]
    lit = ridge(x, y, half)[..., None]
    body = np.where(front, GOLD * (0.72 + 0.28 * lit) + (GOLD_LIT - GOLD) * lit ** 3, BRONZE_DEEP * (0.8 + 0.5 * lit))
    over(img, body, cover(d))
    spine = cover(np.abs(x) - 0.7) * (y > tail + 6) * (y < tip - 6)
    over(img, np.where(front, GOLD_LIT, BRONZE), spine * 0.85)
    hub = np.hypot(x, y)
    over(img, BRONZE, cover(hub - 4.5))
    over(img, LINE, cover(hub - 2.2) * 0.7)
    return finish(img)


def head():
    x, y = grid()
    shape = [(0, 48), (38, -30), (0, -12), (-38, -30)]
    d = sdf_polygon(x, y, shape)
    img = np.zeros(x.shape + (4,))
    halo(img, d, 8, 0.6)
    over(img, LINE, cover(d - 1.8))
    over(img, BRONZE, cover(d))
    inner = sdf_polygon(x, y, [(0, 38), (30, -23), (0, -6), (-30, -23)])
    lit = ridge(x, y, 30)[..., None]
    fill = GOLD * (0.7 + 0.3 * lit) + (GOLD_LIT - GOLD) * lit ** 4
    over(img, fill, cover(inner))
    crest = cover(np.abs(x) - 0.8) * cover(inner + 2)
    over(img, GOLD_LIT, crest * 0.6)
    return finish(img)


def dart():
    x, y = grid()
    shape = [(0, 42), (20, -10), (0, 0), (-20, -10)]
    d = sdf_polygon(x, y, shape)
    img = np.zeros(x.shape + (4,))
    halo(img, d, 5, 0.5)
    over(img, LINE, cover(d - 1.4))
    lit = ridge(x, y, 16)[..., None]
    over(img, GOLD * (0.72 + 0.28 * lit) + (GOLD_LIT - GOLD) * lit ** 3, cover(d))
    return finish(img)


def ring():
    x, y = grid()
    r = np.hypot(x, y)
    img = np.zeros(x.shape + (4,))
    over(img, SLATE, cover(r - 58) * 0.78)
    band = np.abs(r - 56) - 3.2
    over(img, LINE, cover(band - 1.2))
    lit = np.clip(1 - np.abs(r - 56) / 3.2, 0, 1)[..., None]
    over(img, BRONZE * (0.75 + 0.35 * lit), cover(band))
    for q in range(4):
        a = q * math.pi / 2
        dx, dy = math.sin(a), math.cos(a)
        along = x * dx + y * dy
        across = np.abs(-x * dy + y * dx)
        tick = np.maximum(np.maximum(48 - along, along - 53), across - 1.3)
        over(img, BRONZE, cover(tick))
    return finish(img)


LOOKS = {"Needle": needle, "Head": head, "Dart": dart, "Ring": ring}


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    with open(path, "wb") as f:
        f.write(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20))
        f.write(np.ascontiguousarray(rgba[..., [2, 1, 0, 3]]).tobytes())


def sheet(art):
    """Every look over the slate at four headings and three sizes, with the words it would carry: for the
    player's eye before anything is wired (the slate texture tiled; the game's own font is not in reach
    here, so a serif stands in for it)."""
    from PIL import Image, ImageDraw, ImageFont
    slate = Image.open(os.path.join(ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga")).convert("RGB")
    rows = [("Needle", None), ("Head", None), ("Dart", "Ring")]
    sizes, headings = (64, 48, 36), (0, 35, 120, 250)
    cell = 120
    W, H = cell * len(headings) * len(sizes) + 40, cell * len(rows) + 60
    img = Image.new("RGB", (W, H))
    for ty in range(0, H, slate.height):
        for tx in range(0, W, slate.width):
            img.paste(slate, (tx, ty))
    draw = ImageDraw.Draw(img)
    try:
        font = ImageFont.truetype("georgia.ttf", 13)
        big = ImageFont.truetype("georgiab.ttf", 15)
    except OSError:
        font = big = ImageFont.load_default()
    pil = {k: Image.fromarray(v, "RGBA") for k, v in art.items()}
    draw.text((20, 14), "Round 1: the arrow at 64, 48 and 36 units, turned 0, 35, 120 and 250 degrees", fill=(237, 217, 173), font=big)
    for r, (look, base) in enumerate(rows):
        for s, size in enumerate(sizes):
            for h, deg in enumerate(headings):
                cx = 20 + (s * len(headings) + h) * cell + cell // 2
                cy = 60 + r * cell + cell // 2 - 12
                if base:
                    b = pil[base].resize((size, size), Image.LANCZOS)
                    img.paste(b, (cx - size // 2, cy - size // 2), b)
                a = pil[look].rotate(deg, resample=Image.BICUBIC).resize((size, size), Image.LANCZOS)
                img.paste(a, (cx - size // 2, cy - size // 2), a)
                if h == 0:
                    words = "214 yd"
                    tw = draw.textlength(words, font=font)
                    draw.text((cx - tw / 2, cy + size // 2 + 4), words, fill=(237, 217, 173), font=font)
        draw.text((20, 60 + r * cell + 4), look, fill=(255, 209, 0), font=font)
    img.save(SHEET)


def main():
    os.makedirs(OUT, exist_ok=True)
    artout.clear(OUT, "*.tga")
    art = {}
    for name, fn in LOOKS.items():
        art[name] = fn()
        write_tga(os.path.join(OUT, "%s-%d.tga" % (name, VERSION)), art[name])
    sheet(art)
    print("wrote %s and %s" % (", ".join("%s-%d.tga" % (n, VERSION) for n in LOOKS), SHEET))


if __name__ == "__main__":
    main()
