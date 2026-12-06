"""The arrow of our own navigation (addon/WowCompanion_Nav): what points the way, in the window's
look (bronze, the slate, the gold of a chosen row; Style.lua's palette), drawn for rotation: each
texture points up from its middle, the pivot the game turns it about (Texture:SetRotation), and its
light is the same whichever way it points (a ridge along its own axis, a halo round it, never a
light from one side of the screen).

    python tools/make_arrow_art.py            writes addon/WowCompanion_Nav/Art/<Look>-<v>.tga and
                                              each round's sheet over the slate (SHEET, SHEET2; round 3's by sheet4)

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


# -- round 3 (the player: "look at how Polestar does its arrow?"): the technique learnt, nothing of its art or
# code: an arrowhead lying on the ground ahead of the player, seen from above at a tilt (ELEVATION: the
# far end foreshortened), drawn as a solid, lit by a light fixed to the screen. In game it is two layers, as
# the technique uses: the body (Body) and the highlight alone (Shine: added over it). Each look a sheet of
# FRAMES headings per layer. Drawn again after a critic (Fable) read the first cut at true size (the
# shapes long and narrow went to a sliver turned sideways, a wing as sharp as the tip read as a tick mark,
# a wingtip as far from the pivot as the tip read as the tip turned sideways (the tip now the farthest),
# and four or five tones averaged to beige at 48 units): now as wide as long nearly (length to span
# 1.15), the wingtips clipped so the tip is the only sharp corner, the trailing edges curved in, the body
# planes rising from every edge to the ridges between them (the critic's 0.22 of the span made a fin that
# stood up from the notch; now at most RIDGE of it), so one half is lit and the other shaded at
# every heading (a light low enough, ELEVATION_LIGHT, and a light along the axis besides: the tip brighter,
# the tail darker); the lit half gold, the shaded half bronze; the highlight a streak by the ridge, never
# white; a dark outline, no pale rim; a shadow down and right with a dark halo all round.
ELEVATION = math.radians(52)            # the camera looks down at the ground this steeply
ELEVATION_LIGHT = math.radians(30)      # the light's height over the ground
GROUND_LIGHT = np.array([-math.cos(ELEVATION_LIGHT) * 0.80, math.cos(ELEVATION_LIGHT) * 0.60, math.sin(ELEVATION_LIGHT)])
VIEW = np.array([0.0, -math.cos(ELEVATION), math.sin(ELEVATION)])  # from the ground to the camera
GROUND_HALF = (GROUND_LIGHT + VIEW) / np.linalg.norm(GROUND_LIGHT + VIEW)
LIT_GOLD = np.array([0.95, 0.78, 0.24])     # the lit half: hue about 43, saturation 0.75
SHADE_BRONZE = np.array([0.40, 0.27, 0.12])  # the shaded half: bronze, hue about 33
STREAK = np.array([1.0, 0.92, 0.62])         # the highlight: never white
# each look: tip, wingtip (x, y) and where the notch's point is (y), in a 64 frame's pixels; how deep the
# trailing edges curve in; the highlight's sharpness and strength
HEADS = {
    "Arrowhead": dict(tip=32, wing=(20, -14), notch=-4, curve=2.0, shine=60, gloss=0.55),
    "Barbed": dict(tip=33, wing=(18, -15), notch=1, curve=3.0, shine=70, gloss=0.6),
    "Broad": dict(tip=31, wing=(22, -13), notch=-6, curve=1.5, shine=45, gloss=0.5),
}
HEAD_VERSION = 1
RIDGE, RIDGE_SLOPE = 0.12, 0.9  # the ridges' greatest height (of the span), and how steeply the planes rise


def _outline(look):
    """The look's outline (x right, y ahead): the tip, each wing clipped at its tip, the trailing edges curved."""
    p = HEADS[look]
    tip, (wx, wy), ny = p["tip"], p["wing"], p["notch"]
    length = tip - wy
    clip = 0.08 * length
    # the wingtip cut: a point back along the leading edge, a point in along the trailing edge
    lead = np.array([0.0 - wx, tip - wy])
    lead = lead / np.linalg.norm(lead)
    trail = np.array([0.0 - wx, ny - wy])
    trail = trail / np.linalg.norm(trail)
    a = (wx + lead[0] * clip, wy + lead[1] * clip)
    b = (wx + trail[0] * clip, wy + trail[1] * clip)
    # the trailing edge from b to the notch, bowed in by curve at its middle
    mid = ((b[0] + 0) / 2.0, (b[1] + ny) / 2.0)
    bow = (mid[0], mid[1] + p["curve"])
    right = [(0, tip), a, b, bow, (0, ny)]
    left = [(-x, y) for x, y in reversed(right[1:4])]
    return right + left


def _height(look, x, y):
    """The solid's height over the ground at its own x, y (0 off it), and the signed distance to its edge:
    two planes falling from a ridge along the axis (0.22 of the span high) to the edge."""
    p = HEADS[look]
    d = sdf_polygon(x, y, _outline(look))
    inner = np.clip(-d, 0, None)
    span = 2 * p["wing"][0]
    z = np.minimum(inner * RIDGE_SLOPE, RIDGE * span)  # planes rising from every edge to the ridges between them
    return np.where(d < 0, z, 0.0), d


def arrowhead(look, heading, size=FRAME):
    """One heading (radians, counterclockwise from straight ahead) of a look, size pixels square: body (rgba),
    shine (white, its alpha the highlight) and a preview of both."""
    k = FRAME / float(size)
    n = size * SS
    yy, xx = (np.mgrid[0:n, 0:n] + 0.5) / SS
    sx = (xx - size / 2.0) * k
    sy = (size / 2.0 - yy) * k
    se, ce = math.sin(ELEVATION), math.cos(ELEVATION)
    s, c = math.sin(heading), math.cos(heading)

    def local(gx, gy):
        return gx * c + gy * s, -gx * s + gy * c   # the ground point in the arrow's own frame

    # the ray through each pixel, marched down from above the ridge: the first height where it is inside
    # the solid (a high ridge foreshortened: a fixed point of the height would not settle)
    top = RIDGE * 2 * HEADS[look]["wing"][0] + 1.0
    z = np.zeros_like(sx)
    found = np.zeros(sx.shape, bool)
    for t in np.linspace(top, 0.0, 48):
        gy_t = (sy - t * ce) / se
        h, _ = _height(look, *local(sx, gy_t))
        hit = ~found & (h >= t) & (h > 0)
        z = np.where(hit, h, z)
        found |= hit
    gx, gy = sx, (sy - z * ce) / se
    z, d = _height(look, *local(gx, gy))
    lx, ly = local(gx, gy)
    inside = d < 0
    e = 0.2
    zx = (_height(look, *local(gx + e, gy))[0] - _height(look, *local(gx - e, gy))[0]) / (2 * e)
    zy = (_height(look, *local(gx, gy + e))[0] - _height(look, *local(gx, gy - e))[0]) / (2 * e)
    normal = np.dstack([-zx, -zy, np.ones_like(zx)])
    normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    diff = np.clip(normal @ GROUND_LIGHT, 0, 1)
    p = HEADS[look]
    lit = np.clip((diff - 0.15) / 0.75, 0, 1)
    along = np.clip((ly - p["wing"][1]) / (p["tip"] - p["wing"][1]), 0, 1)   # 0 at the tail, 1 at the tip
    rgb = SHADE_BRONZE[None, None] * (1 - lit[..., None]) + LIT_GOLD[None, None] * lit[..., None]
    rgb = rgb * (0.85 + 0.25 * along)[..., None]
    spec = np.clip(normal @ GROUND_HALF, 0, 1) ** p["shine"] * p["gloss"] * inside * (lit > 0.5)
    # the shadow on the ground, moved down and right, blurred, and a dark halo all round
    g0y = sy / se
    ox, oy = local(sx - 2.0 * k * 48 / 64.0, g0y + 2.0 * k * 48 / 64.0 / se)
    shadow = _blur((sdf_polygon(ox, oy, _outline(look)) < 0).astype(float), max(1, int(3.0 * SS / k * 64 / 48.0 / 2)))
    halo = np.clip(1.0 - np.clip(d, 0, None) / (1.6 * k), 0, 1) * (d >= 0)
    edge = np.clip(1.0 - np.abs(d + 0.5 * k) / (0.9 * k), 0, 1)

    def down(img):
        return img.reshape(size, SS, size, SS, -1).mean(axis=(1, 3))

    body = np.zeros((n, n, 4))
    over(body, LINE, shadow * 0.58)
    over(body, LINE, halo * 0.5)
    over(body, np.clip(rgb, 0, 1), inside.astype(float))
    over(body, LINE, edge * inside * 0.7)
    shine = np.dstack([np.broadcast_to(STREAK, spec.shape + (3,)), np.clip(spec, 0, 1)])
    preview = body.copy()
    preview[..., :3] = np.clip(preview[..., :3] + spec[..., None] * STREAK, 0, 0.97)

    def out(img, premult=True):
        img = down(img)
        a = img[..., 3:]
        rgb_ = np.where(a > 1e-4, img[..., :3] / np.maximum(a, 1e-4), 0) if premult else img[..., :3]
        return (np.dstack([np.clip(rgb_, 0, 1), np.clip(a, 0, 1)]) * 255 + 0.5).astype(np.uint8)

    return out(body), out(shine, premult=False), out(preview)


def head_frames(look):
    """The look's two sheets (body, shine): FRAMES headings, frame i turned i / FRAMES of a turn counterclockwise."""
    rows = FRAMES // FRAMES_ROW
    body = np.zeros((rows * FRAME, FRAMES_ROW * FRAME, 4), np.uint8)
    shine = body.copy()
    for i in range(FRAMES):
        r, q = divmod(i, FRAMES_ROW)
        b, s, _ = arrowhead(look, 2 * math.pi * i / FRAMES)
        body[r * FRAME:(r + 1) * FRAME, q * FRAME:(q + 1) * FRAME] = b
        shine[r * FRAME:(r + 1) * FRAME, q * FRAME:(q + 1) * FRAME] = s
    return body, shine


POLESTAR_ART = r"S:\World of Warcraft\_forever_\Interface\AddOns\Polestar\Media\Nav"  # compared, never an input


def sheet4(path):
    """Round 3 for the player's eye (about 1600 wide, for a phone): each look large at three headings and at
    64 and 48 units at four, over the slate; below, for comparison only, Polestar's 3D arrow (its own sheet,
    GPL: never ours to ship) and Blizzard's quest-tracking arrow (the client's) at the same sizes."""
    import struct
    from PIL import Image, ImageDraw, ImageFont
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "nav"))
    import casc
    slate = Image.open(os.path.join(ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga")).convert("RGB")
    big, bigs, smalls, sizes = 200, (35, 160, 290), (0, 35, 90, 160, 225, 290), (64, 48)
    W = 170 + big * len(bigs) + 20 + 6 * 72 + 30
    rows = list(HEADS) + ["Polestar", "Blizzard"]
    H = 70 + len(rows) * (big + 10)
    img = Image.new("RGB", (W, H))
    for ty in range(0, H, slate.height):
        for tx in range(0, W, slate.width):
            img.paste(slate, (tx, ty))
    d = ImageDraw.Draw(img)
    f, fb = ImageFont.truetype("georgia.ttf", 16), ImageFont.truetype("georgiab.ttf", 18)
    d.text((16, 16), "Round 3: the arrowhead lying on the ground, large (200) and true size (64 and 48 units), six headings",
           fill=(237, 217, 173), font=fb)

    def polestar(deg, size):
        body = Image.open(os.path.join(POLESTAR_ART, "arrow3d.tga")).convert("RGBA")
        spec = Image.open(os.path.join(POLESTAR_ART, "arrow3d-spec.tga")).convert("RGBA")
        i = int(round(-deg / 3.6)) % 100  # its sheet turns clockwise
        col, row = i % 10, i // 10
        b = np.array(body.crop((col * 102, row * 102, (col + 1) * 102, (row + 1) * 102))).astype(float)
        sc = spec.width * 102 // body.width
        sp = np.array(spec.crop((col * sc, row * sc, (col + 1) * sc, (row + 1) * sc)).resize((102, 102), Image.LANCZOS)).astype(float)
        b[..., :3] = np.clip(b[..., :3] * np.array([1.0, 0.82, 0.18]) + sp[..., :3] * sp[..., 3:] / 255.0, 0, 255)
        return Image.fromarray(b.astype(np.uint8), "RGBA").resize((size, size), Image.LANCZOS)

    raw = casc.Storage().read(4618666)  # Blizzard's minimap arrows (raw BGRA BLP)
    w_, h_ = struct.unpack_from("<II", raw, 12)
    off = struct.unpack_from("<I", raw, 20)[0]
    atlas = Image.fromarray(np.ascontiguousarray(np.frombuffer(raw, np.uint8, w_ * h_ * 4, off).reshape(h_, w_, 4)[..., [2, 1, 0, 3]]), "RGBA")
    quest = atlas.crop((441, 118, 499, 176))

    def blizzard(deg, size):
        sq = Image.new("RGBA", (64, 64))
        sq.paste(quest, (3, 3))
        return sq.rotate(deg, resample=Image.BICUBIC).resize((size, size), Image.LANCZOS)

    for r, name in enumerate(rows):
        oy = 70 + r * (big + 10)
        d.text((16, oy + big // 2 - 10), name, fill=(255, 209, 0), font=f)
        if r == len(HEADS):
            d.text((16, oy + big // 2 + 12), "GPL, compare only", fill=(200, 190, 160), font=f)
        if r == len(HEADS) + 1:
            d.text((16, oy + big // 2 + 12), "quest-tracking", fill=(200, 190, 160), font=f)

        def one(deg, size):
            if r < len(HEADS):
                return Image.fromarray(arrowhead(name, math.radians(deg), size)[2], "RGBA")
            return polestar(deg, size) if r == len(HEADS) else blizzard(deg, size)
        for i, deg in enumerate(bigs):
            im = one(deg, big)
            img.paste(im, (170 + i * big, oy), im)
        x0 = 170 + len(bigs) * big + 20
        for si, size in enumerate(sizes):
            for i, deg in enumerate(smalls):
                im = one(deg, size)
                img.paste(im, (x0 + i * 72, oy + 20 + si * 100), im)
            d.text((x0, oy + 20 + si * 100 + size + 2), "%d units" % size, fill=(200, 190, 160), font=f)
    img.save(path)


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


# -- the Crown (the player picked it of the warmth concepts, 2026-12-05: "that top one is kinda sick"): a
# ring of twelve bars round the needle, each as long and as warm as the warmest ground that way (Arrow.lua
# tints each by the warmth's colour), unknown ways hollow, ways whose warmest was gone to notched, and the
# done mark at the middle (a closed ring cut through: checked, the creature not there). Every texture is
# CROWN pixels square, its middle the needle's pivot, a bar pointing up (the game turns each to its way):
#   Bar<n>   a bar of length step n (1 short: cold, 5 long: the warmest), white over a dark edge
#   Hollow   a bar's outline only (unknown ground), white (tinted bronze in game)
#   Notch    a dark slit along a bar's middle (the way's warmest was gone to)
#   Done     the done mark, white over a dark edge
CROWN = 128
CROWN_VERSION = 1
CROWN_IN, CROWN_STEPS, CROWN_HALF = 34.0, (6.0, 11.0, 16.0, 21.0, 26.0), 0.2  # pixels, pixels, radians


def _crown_canvas():
    n = CROWN * SS
    yy, xx = (np.mgrid[0:n, 0:n] + 0.5) / SS
    x, y = xx - CROWN / 2.0, CROWN / 2.0 - yy
    return x, y, np.hypot(x, y), np.arctan2(x, y)


def _crown_finish(img):
    img = img.reshape(CROWN, SS, CROWN, SS, 4).mean(axis=(1, 3))
    a = img[..., 3:]
    rgb = np.where(a > 1e-4, img[..., :3] / np.maximum(a, 1e-4), 0)
    return (np.dstack([np.clip(rgb, 0, 1), np.clip(a, 0, 1)]) * 255 + 0.5).astype(np.uint8)


def _sector(r, ang, r0, r1, half):
    """Signed distance (pixels, negative inside) to the annular sector r0..r1 within half of up."""
    across = r * np.sin(np.clip(np.abs(ang) - half, 0, None))
    radial = np.maximum(r0 - r, r - r1)
    return np.where(np.abs(ang) <= half, radial, np.maximum(radial, across))


def crown_bar(step):
    x, y, r, ang = _crown_canvas()
    d = _sector(r, ang, CROWN_IN, CROWN_IN + CROWN_STEPS[step - 1], CROWN_HALF)
    img = np.zeros(x.shape + (4,))
    over(img, LINE, cover(d - 1.2) * 0.85)
    over(img, np.ones(3), cover(d))
    return _crown_finish(img)


def crown_hollow():
    x, y, r, ang = _crown_canvas()
    d = _sector(r, ang, CROWN_IN, CROWN_IN + CROWN_STEPS[2], CROWN_HALF)
    img = np.zeros(x.shape + (4,))
    over(img, LINE, cover(np.abs(d + 0.8) - 1.8) * 0.7)
    over(img, np.ones(3), cover(np.abs(d + 0.8) - 0.9))
    return _crown_finish(img)


def crown_notch():
    x, y, r, ang = _crown_canvas()
    slit = np.maximum(np.abs(x) - 1.1, np.maximum(CROWN_IN - 1 - y, y - (CROWN_IN + CROWN_STEPS[-1] + 1)))
    img = np.zeros(x.shape + (4,))
    over(img, LINE, cover(slit))
    return _crown_finish(img)


def crown_done():
    x, y, r, ang = _crown_canvas()
    ring = np.abs(r - 9.0) - 1.6
    cut = np.abs((x - y) / math.sqrt(2)) - 1.5
    mark = np.minimum(ring, np.maximum(cut, r - 9.0))
    img = np.zeros(x.shape + (4,))
    over(img, LINE, cover(mark - 1.2) * 0.85)
    over(img, np.ones(3), cover(mark))
    return _crown_finish(img)


CROWN_PARTS = dict({"Bar%d" % n: (lambda n=n: crown_bar(n)) for n in range(1, len(CROWN_STEPS) + 1)},
                   Hollow=crown_hollow, Notch=crown_notch, Done=crown_done)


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
    for look in HEADS:
        body, shine = head_frames(look)
        write_tga(os.path.join(OUT, "%sBody-%d.tga" % (look, HEAD_VERSION)), body)
        write_tga(os.path.join(OUT, "%sShine-%d.tga" % (look, HEAD_VERSION)), shine)
    for name, fn in CROWN_PARTS.items():
        write_tga(os.path.join(OUT, "Crown%s-%d.tga" % (name, CROWN_VERSION)), fn())
    print("wrote %s, %s, the Crown's parts and the sheets %s, %s" % (
        ", ".join("%s-%d.tga" % (n, VERSION) for n in LOOKS), ", ".join("%s-%d.tga" % (n, NEEDLE_VERSION) for n in NEEDLES),
        SHEET, SHEET2))

if __name__ == "__main__":
    main()
