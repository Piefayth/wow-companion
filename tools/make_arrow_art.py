"""The arrow of our own navigation (addon/WowCompanion_Nav) and the Crown round it, drawn by this tool
(docs/looks.md: every round shown to the player committed first).

    python tools/make_arrow_art.py            writes addon/WowCompanion_Nav/Art/<Look>Body-<v>.tga,
                                              <Look>Shine-<v>.tga and Crown<Part>-<v>.tga
    sheet4(path)                              round 3's sheet for the player's eye

Rounds 1 and 2 (flat darts, then a lit needle) are at 6662a0b4 and 3b86ea70, unpicked. Round 3 is the
arrow: the player picked Arrowhead or Broad ("1 or 3", 2026-12-05) and judges the two live (Arrow.lua's
WC.Arrow.Look), then the other leaves. The game keeps a texture for the session under its path, so a
change bumps its VERSION.
"""
import math
import os
import struct
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
import artout  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Nav", "Art")
SS = 4  # supersampling a side
FRAMES, FRAME, FRAMES_ROW = 64, 64, 8  # headings a look's sheet holds, its frames' pixels, frames a row
BRONZE = np.array([0.78, 0.66, 0.45])
LINE = np.array([0.12, 0.09, 0.06])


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


def _blur(a, r):
    """Three box blurs of radius r: near a gaussian."""
    for _ in range(3):
        for axis in (0, 1):
            c = np.cumsum(np.pad(a, [(r + 1, r) if i == axis else (0, 0) for i in range(2)], mode="edge"), axis=axis)
            a = (np.take(c, range(2 * r + 1, c.shape[axis]), axis=axis) - np.take(c, range(0, c.shape[axis] - 2 * r - 1), axis=axis)) / (2 * r + 1)
    return a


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


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    with open(path, "wb") as f:
        f.write(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20))
        f.write(np.ascontiguousarray(rgba[..., [2, 1, 0, 3]]).tobytes())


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
    for look in HEADS:
        body, shine = head_frames(look)
        write_tga(os.path.join(OUT, "%sBody-%d.tga" % (look, HEAD_VERSION)), body)
        write_tga(os.path.join(OUT, "%sShine-%d.tga" % (look, HEAD_VERSION)), shine)
    for name, fn in CROWN_PARTS.items():
        write_tga(os.path.join(OUT, "Crown%s-%d.tga" % (name, CROWN_VERSION)), fn())
    print("wrote %s and the Crown's parts" % ", ".join("%sBody/Shine-%d.tga" % (n, HEAD_VERSION) for n in HEADS))


if __name__ == "__main__":
    main()
