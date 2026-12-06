"""The arrow of our own navigation (addon/WowCompanion_Nav): what points the way, in the window's
look (bronze, the slate, the gold of a chosen row; Style.lua's palette), drawn for rotation: each
texture points up from its middle, the pivot the game turns it about (Texture:SetRotation), and its
light is the same whichever way it points (a ridge along its own axis, a halo round it, never a
light from one side of the screen).

    python tools/make_arrow_art.py            writes addon/WowCompanion_Nav/Art/<Look>-<v>.tga and
                                              each round's sheet over the slate (SHEET, SHEET2, SHEET3)

Round 1 (docs/looks.md), three looks (drawn again as version 2 before the player saw them: the tips pulled
in, as the halo at them reached the texture's edge and its cut turned with the arrow):
  Needle   a slim kite, its front half gold and its back half dark bronze, a lit spine: a compass's
  Head     a broad arrowhead notched at the back, gold with a bronze rim and a lit ridge
  Dart     a small arrowhead turning inside Ring, a fixed bronze ring on a disc of the slate, ticked
           at its four quarters
Each is SIDE pixels square (the game shows it at 56 units: Arrow.lua's SIDE), its halo inside it at every turn.
Round 2 (the player, of round 1: "a more elegant 3D arrow, like the top one but not ugly"): the needle as a
lit solid, four looks (Polished, Satin, Capped, Tapered: NEEDLES), each a sheet of FRAMES headings lit
from the screen's top (needle3d, below), and their own sheet (SHEET2).
Warmth, round 1: the needle's treatments for guiding toward warmer ground inside a creature's area (below).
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
NEEDLE_VERSION = 1  # round 2's
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Nav", "Art")
SHEET = os.environ.get("ARROW_SHEET") or os.path.join(tempfile.gettempdir(), "arrow-sheet.png")  # never shipped
SHEET2 = os.environ.get("ARROW_SHEET2") or os.path.join(tempfile.gettempdir(), "arrow-sheet-2.png")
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


# -- round 2: the needle as a lit, solid object (the player, of round 1: "a more elegant 3D arrow, like
# the top one but not ugly"). Light from the screen's top, so it cannot be one texture turned: each look
# is a sheet of FRAMES headings (FRAME pixels each, FRAMES_ROW a row), the game showing the nearest two
# crossfaded (Arrow.lua). A heading is drawn from a height field: the needle's plan a kite, its height a
# ridge along its axis falling to its edges (planar facets), its normals from the field, lit by LIGHT
# (diffuse, ambient and a Blinn highlight), metal: the front a muted gold, the tail a dark bronze, a cap
# at the pivot on some looks; under it a cast shadow (the silhouette, offset down and right, blurred).
FRAMES, FRAME, FRAMES_ROW = 64, 64, 8
LIGHT = np.array([-0.35, 0.62, 0.70])  # from the top left, toward the viewer (x right, y up, z out)
LIGHT = LIGHT / np.linalg.norm(LIGHT)
HALF = (LIGHT + np.array([0, 0, 1.0])) / np.linalg.norm(LIGHT + np.array([0, 0, 1.0]))
FRONT = np.array([0.86, 0.72, 0.40])   # muted gold (low saturation: the player's TV)
TAIL = np.array([0.48, 0.38, 0.26])    # dark bronze, lifted off the slate
CAP = np.array([0.70, 0.60, 0.44])
SPEC = np.array([1.0, 0.95, 0.84])
MIN_HALF = 4.0  # units: the narrowest a needle's half-width is drawn at any size (legible at 36)

# each look: tip and tail (FRAME pixels from the pivot), widest half-width and where along the axis,
# the ridge's rise per pixel inward, the highlight's sharpness and strength, whether it has a cap
NEEDLES = {
    "Polished": dict(tip=29, tail=24, half=5.5, at=0, rise=1.6, shine=40, gloss=0.6, cap=False),
    "Satin": dict(tip=28, tail=22, half=7.5, at=0, rise=1.0, shine=10, gloss=0.3, cap=False),
    "Capped": dict(tip=29, tail=24, half=6.0, at=0, rise=1.4, shine=36, gloss=0.5, cap=True),
    "Tapered": dict(tip=29, tail=25, half=6.5, at=5, rise=1.3, shine=24, gloss=0.45, cap=False),
}


def _blur(a, r):
    """Three box blurs of radius r: near a gaussian."""
    for _ in range(3):
        for axis in (0, 1):
            c = np.cumsum(np.pad(a, [(r + 1, r) if i == axis else (0, 0) for i in range(2)], mode="edge"), axis=axis)
            a = (np.take(c, range(2 * r + 1, c.shape[axis]), axis=axis) - np.take(c, range(0, c.shape[axis] - 2 * r - 1), axis=axis)) / (2 * r + 1)
    return a


def needle3d(look, heading, size=FRAME):
    """One heading (radians, counterclockwise from pointing up) of a look, size pixels square, rgba bytes."""
    p = dict(NEEDLES[look])
    k = FRAME / float(size)            # the look's pixels per drawn pixel
    half = max(p["half"], MIN_HALF * k * 64 / 56.0) if size < 48 else p["half"]
    n = size * SS
    yy, xx = (np.mgrid[0:n, 0:n] + 0.5) / SS
    x = (xx - size / 2.0) * k
    y = (size / 2.0 - yy) * k
    s, c = math.sin(heading), math.cos(heading)

    def plan(x, y):
        u = -x * s + y * c                 # along the needle, toward its tip
        v = x * c + y * s                  # across it
        w = np.where(u >= p["at"], half * (p["tip"] - u) / (p["tip"] - p["at"]), half * (u + p["tail"]) / (p["tail"] + p["at"]))
        w = np.clip(w, 0, None)
        inside = (u <= p["tip"]) & (u >= -p["tail"]) & (np.abs(v) < w)
        z = np.where(inside, p["rise"] * (w - np.abs(v)), 0.0)
        return u, inside, z

    u, inside, z = plan(x, y)
    if p["cap"]:
        r = np.hypot(x, y)
        dome = np.sqrt(np.clip(9.0 - r * r, 0, None)) * 1.6 + 1.0
        capped = r < 3.0
        z = np.where(capped, np.maximum(z, dome), z)
        inside = inside | capped
    gy, gx = np.gradient(z, 1.0 / SS)
    normal = np.dstack([-gx * 1.0 / k, gy * 1.0 / k, np.ones_like(z)])  # y grows down the array
    normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    diff = np.clip(normal @ LIGHT, 0, 1)
    spec = np.clip(normal @ HALF, 0, 1) ** p["shine"] * p["gloss"]
    base = np.where((u >= 0)[..., None], FRONT, TAIL)
    if p["cap"]:
        base = np.where((np.hypot(x, y) < 3.0)[..., None], CAP, base)
    rgb = base * (0.4 + 0.8 * diff[..., None]) + SPEC * spec[..., None]
    img = np.zeros((n, n, 4))
    # the cast shadow: the silhouette 2.5 down and 2 right (light from the top left), soft
    _, sin_, _ = plan(x - 2.5, y + 3.0)
    shadow = _blur(sin_.astype(float), max(1, int(1.6 * SS / k)))
    over(img, LINE, shadow * 0.6)
    edge = _blur(inside.astype(float), max(1, int(0.5 * SS / k)))
    over(img, LINE, np.clip(edge * 1.6, 0, 1) * 0.85)   # a fine dark edge round the metal
    over(img, np.clip(rgb, 0, 1), inside.astype(float))
    img = img.reshape(size, SS, size, SS, 4).mean(axis=(1, 3))
    a = img[..., 3:]
    out = np.where(a > 1e-4, img[..., :3] / np.maximum(a, 1e-4), 0)
    return (np.dstack([np.clip(out, 0, 1), np.clip(a, 0, 1)]) * 255 + 0.5).astype(np.uint8)


def frames(look):
    """The look's sheet: FRAMES headings, frame i turned i / FRAMES of a turn counterclockwise."""
    rows = FRAMES // FRAMES_ROW
    out = np.zeros((rows * FRAME, FRAMES_ROW * FRAME, 4), np.uint8)
    for i in range(FRAMES):
        r, q = divmod(i, FRAMES_ROW)
        out[r * FRAME:(r + 1) * FRAME, q * FRAME:(q + 1) * FRAME] = needle3d(look, 2 * math.pi * i / FRAMES)
    return out


def sheet2(path):
    """Round 2 for the player's eye: each look over the slate at 64, 48 and 36 units and four headings."""
    from PIL import Image, ImageDraw, ImageFont
    slate = Image.open(os.path.join(ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga")).convert("RGB")
    sizes, headings = (64, 48, 36), (0, 35, 120, 250)
    cell = 104
    W, H = cell * len(headings) * len(sizes) + 130, cell * len(NEEDLES) + 60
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
    draw.text((20, 14), "Round 2: the needle, lit from above, at 64, 48 and 36 units, turned 0, 35, 120 and 250 degrees",
              fill=(237, 217, 173), font=big)
    for r, look in enumerate(NEEDLES):
        draw.text((20, 60 + r * cell + cell // 2 - 20), look, fill=(255, 209, 0), font=font)
        for si, size in enumerate(sizes):
            for h, deg in enumerate(headings):
                cx = 130 + (si * len(headings) + h) * cell + cell // 2
                cy = 60 + r * cell + cell // 2 - 12
                a = Image.fromarray(needle3d(look, math.radians(deg), size), "RGBA")
                img.paste(a, (cx - size // 2, cy - size // 2), a)
                if h == 0:
                    tw = draw.textlength("214 yd", font=font)
                    draw.text((cx - tw / 2, cy + size // 2 + 2), "214 yd", fill=(237, 217, 173), font=font)
    img.save(path)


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


# -- warmth, round 1 (the player: inside a creature's area the needle guides toward warmer ground, "not just a
# meter; it needs to be useful"): the needle as ever, pointing at the warmest ground near the player that
# a walk reaches (the Compendium's choice), plus a treatment saying how warm, and the values under it.
# Warmth is a share as sure as its sample (the Compendium's heat: times there of looks, weighed by
# looks / (looks + 10)); ground looked at fewer than 10 times is no warmth at all, said apart ("unlooked").
# Three treatments, each a texture the game tints by the warmth's colour (WARM: cold to hot):
#   Ember   a glow round the needle (Glow: the needle's shape blurred, turned with it), its strength the warmth
#   Tint    the needle itself tinted from cool steel to hot gold (no texture: the needle's vertex colour)
#   Halo    a soft disc under the needle (Halo: round, never turned), its colour and strength the warmth
# Unlooked ground: the needle greyed, no glow, the values say so.
WARM_VERSION = 1
SHEET3 = os.environ.get("ARROW_SHEET3") or os.path.join(tempfile.gettempdir(), "arrow-warmth-1.png")
WARM = [(0.0, np.array([0.50, 0.60, 0.70])), (0.35, np.array([0.62, 0.62, 0.58])), (0.65, np.array([0.92, 0.62, 0.28])),
        (1.0, np.array([1.0, 0.84, 0.46]))]  # cold slate blue, neutral, amber, hot gold: muted for the TV


def warm_colour(w):
    for (a, ca), (b, cb) in zip(WARM, WARM[1:]):
        if w <= b:
            t = (w - a) / (b - a)
            return ca * (1 - t) + cb * t
    return WARM[-1][1]


def glow():
    """The needle's silhouette, blurred, white: an additive glow round it, turned with it (it has no light)."""
    n = SIDE * SS
    yy, xx = (np.mgrid[0:n, 0:n] + 0.5) / SS
    x, y = (xx - SIDE / 2.0) / 2.0, (SIDE / 2.0 - yy) / 2.0   # the needle's pixels (a 64 frame in 128)
    p = NEEDLES["Polished"]
    w = np.where(y >= 0, 9.0 * (p["tip"] + 2 - y) / (p["tip"] + 2), 9.0 * (y + p["tail"] + 2) / (p["tail"] + 2))
    inside = (np.abs(x) < np.clip(w, 0, None)).astype(float)
    a = _blur(inside, 5 * SS) * 0.9
    a = a.reshape(SIDE, SS, SIDE, SS).mean(axis=(1, 3))
    return (np.dstack([np.ones((SIDE, SIDE, 3)), np.clip(a, 0, 1)]) * 255 + 0.5).astype(np.uint8)


def halo_disc():
    """A soft round disc, white: under the needle, tinted."""
    x, y = grid()
    r = np.hypot(x, y)
    a = np.clip(1 - (r / 58.0) ** 2, 0, 1) ** 1.5 * 0.85
    img = np.dstack([np.ones(r.shape + (3,)), a])
    img = img.reshape(SIDE, SS, SIDE, SS, 4).mean(axis=(1, 3))
    return (np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8)


WARMTHS = {"Glow": glow, "Halo": halo_disc}


def sheet3(path, warm_art):
    """Warmth, round 1, for the player's eye: three treatments in six states at 56 units, with their values."""
    from PIL import Image, ImageDraw, ImageFont, ImageEnhance
    slate = Image.open(os.path.join(ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga")).convert("RGB")
    states = [  # (words, warmth or None for unlooked, heading)
        ("never looked at\n18 yd", None, 0.5),
        ("1/30  here\n6/22  41 yd", 0.12, 2.4),
        ("4/26  here\n9/20  28 yd", 0.4, -0.7),
        ("9/20  here\n12/18  15 yd", 0.7, 0.2),
        ("12/18  here\n13/17  6 yd", 0.92, -2.0),
        ("13/17  here, not now\nnext 9/20  35 yd", 0.95, 1.9),
    ]
    looks = ["Ember", "Tint", "Halo"]
    cell, size = 170, 56
    W, H = cell * len(states) + 120, cell * len(looks) + 70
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
    draw.text((20, 14), "Warmth, round 1: inside a creature's area the needle points to the warmest ground a walk reaches;"
              " its times there of looks, here and there", fill=(237, 217, 173), font=big)
    glow_img = Image.fromarray(warm_art["Glow"], "RGBA")
    halo_img = Image.fromarray(warm_art["Halo"], "RGBA")

    def tinted(im, rgb, strength):
        arr = np.array(im).astype(float)
        arr[..., :3] = rgb * 255
        arr[..., 3] *= strength
        return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")

    for r, look in enumerate(looks):
        draw.text((20, 70 + r * cell + 40), look, fill=(255, 209, 0), font=font)
        for c, (words, w, heading) in enumerate(states):
            cx, cy = 120 + c * cell + cell // 2, 70 + r * cell + 50
            needle_im = Image.fromarray(needle3d("Polished", heading, size), "RGBA")
            if w is None:
                needle_im = ImageEnhance.Color(needle_im).enhance(0.0)
                needle_im = ImageEnhance.Brightness(needle_im).enhance(0.75)
            if look == "Ember" and w is not None:
                g = tinted(glow_img.rotate(math.degrees(heading), resample=Image.BICUBIC), warm_colour(w), 0.25 + 0.75 * w)
                g = g.resize((size + 16, size + 16), Image.LANCZOS)
                base = img.crop((cx - (size + 16) // 2, cy - (size + 16) // 2, cx + (size + 16) // 2, cy + (size + 16) // 2)).convert("RGBA")
                add = np.clip(np.array(base).astype(float)[..., :3] + np.array(g).astype(float)[..., :3] * (np.array(g)[..., 3:] / 255.0), 0, 255)
                img.paste(Image.fromarray(add.astype(np.uint8), "RGB"), (cx - (size + 16) // 2, cy - (size + 16) // 2))
            if look == "Halo" and w is not None:
                h = tinted(halo_img, warm_colour(w), 0.25 + 0.6 * w).resize((size + 20, size + 20), Image.LANCZOS)
                img.paste(h, (cx - (size + 20) // 2, cy - (size + 20) // 2), h)
            if look == "Tint" and w is not None:
                arr = np.array(needle_im).astype(float)
                arr[..., :3] = arr[..., :3] * warm_colour(w) / np.array([0.86, 0.72, 0.40]).max()
                needle_im = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")
            img.paste(needle_im, (cx - size // 2, cy - size // 2), needle_im)
            for k, line in enumerate(words.split("\n")):
                tw = draw.textlength(line, font=font)
                draw.text((cx - tw / 2, cy + size // 2 + 6 + 16 * k), line, fill=(237, 217, 173) if k == 0 else (200, 190, 160), font=font)
    img.save(path)


def main():
    os.makedirs(OUT, exist_ok=True)
    artout.clear(OUT, "*.tga")
    art = {}
    for name, fn in LOOKS.items():
        art[name] = fn()
        write_tga(os.path.join(OUT, "%s-%d.tga" % (name, VERSION)), art[name])
    sheet(art)
    for look in NEEDLES:
        write_tga(os.path.join(OUT, "%s-%d.tga" % (look, NEEDLE_VERSION)), frames(look))
    sheet2(SHEET2)
    warm = {}
    for name, fn in WARMTHS.items():
        warm[name] = fn()
        write_tga(os.path.join(OUT, "%s-%d.tga" % (name, WARM_VERSION)), warm[name])
    sheet3(SHEET3, warm)
    print("wrote %s, %s, %s and the sheets %s, %s, %s" % (
        ", ".join("%s-%d.tga" % (n, VERSION) for n in LOOKS), ", ".join("%s-%d.tga" % (n, NEEDLE_VERSION) for n in NEEDLES),
        ", ".join("%s-%d.tga" % (n, WARM_VERSION) for n in WARMTHS), SHEET, SHEET2, SHEET3))


if __name__ == "__main__":
    main()
