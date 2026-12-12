"""The arrow of our own navigation (addon/WowCompanion_Nav) and the Crown round it, drawn by this tool
(docs/looks.md: every round shown to the player committed first).

    python tools/guard.py tools/art/make_arrow_art.py            writes addon/WowCompanion_Nav/Art/<Look>Body<1..4>-<v>.tga,
                                              <Look>Shine-<v>.tga and Crown<Part>-<v>.tga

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
from PIL import Image

_ART = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [_ART, os.path.dirname(_ART)]
import artout  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Nav", "Art")
SS = 4  # supersampling a side
FRAMES, FRAMES_ROW = 64, 8  # headings a look's sheet holds, frames a row
# A frame's pixels. The arrow is 96 units across its frame (Arrow.lua's SIDE): 173 pixels on a 2160
# screen at the UI scale measured (0.64), 122 on a 1080 one at 0.9. Drawn 64 a frame it was enlarged
# 2.7 times, "extremely blurry" (the player, 2026-12-06); at 256 the game only ever makes it smaller.
# The highlight is a soft streak: half that. A heading's design is still said in a 64 frame's pixels.
DESIGN, FRAME, SHINE_FRAME = 64, 256, 128
BODY_SHEETS, BODY_ROW = 4, 4  # the body's frames in four files of sixteen, four a row (Arrow.lua's)
HEAD_SS = 2  # supersampling a side, an arrowhead's (a frame is 512 a side as it is drawn, then shown smaller: 22 s a frame at 3)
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
    "Arrowhead": dict(tip=26, wing=(16.2, -11.4), notch=-3.2, curve=2.0, shine=60, gloss=0.55),
    "Broad": dict(tip=25, wing=(18.0, -10.6), notch=-4.9, curve=1.5, shine=45, gloss=0.5),
}
HEAD_VERSION = 5  # 2: drawn 19% smaller; 3: 256 a frame; 4: pivoted on centroid; 5: lossless RLE + pitched up/down
PITCH_UP = math.radians(30)
PITCH_DOWN = math.radians(-30)
# pixels round every frame no heading draws in (2 of the design's): sampling never bleeds a neighbour
# in, nor does a frame turned half a step about its middle (Arrow.lua: 3.6 degrees on the screen, its
# corners 11.3 past it, into its neighbour's margin)
MARGIN = 2 * FRAME // DESIGN
TAIL = 6    # the most alpha (of 255) the shadow's blur may reach into the margin, there cut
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
    pts = right + left
    # pivot on the polygon's area centroid so the arrowhead turns about its own visual centre
    area = cy = 0.0
    for i in range(len(pts)):
        x0, y0 = pts[i]
        x1, y1 = pts[(i + 1) % len(pts)]
        cr = x0 * y1 - x1 * y0
        area += cr
        cy += (y0 + y1) * cr
    cy /= 3.0 * area
    return [(x, y - cy) for x, y in pts]


def _height(look, x, y):
    """The solid's height over the ground at its own x, y (0 off it), and the signed distance to its edge:
    planes rising from every edge (RIDGE_SLOPE) to the ridges between them, at most RIDGE of the span."""
    p = HEADS[look]
    d = sdf_polygon(x, y, _outline(look))
    inner = np.clip(-d, 0, None)
    span = 2 * p["wing"][0]
    z = np.minimum(inner * RIDGE_SLOPE, RIDGE * span)  # planes rising from every edge to the ridges between them
    return np.where(d < 0, z, 0.0), d


def arrowhead(look, heading, size=FRAME, pitch=0.0):
    """One heading (radians, counterclockwise from straight ahead) of a look, size pixels square: body (rgba),
    shine (white, its alpha the highlight) and a preview of both. pitch > 0 tilts the tip upward."""
    k = DESIGN / float(size)   # design pixels a pixel
    fine = k * size / 128.0    # an outline's design width for one as wide on the texture at any size
    SS = HEAD_SS
    n = size * SS
    yy, xx = (np.mgrid[0:n, 0:n] + 0.5) / SS
    sx = (xx - size / 2.0) * k
    sy = (size / 2.0 - yy) * k
    se, ce = math.sin(ELEVATION), math.cos(ELEVATION)
    s, c = math.sin(heading), math.cos(heading)
    sp, cp = math.sin(pitch), math.cos(pitch)

    def local(gx, gy):
        return gx * c + gy * s, -gx * s + gy * c   # the ground point in the arrow's own frame

    def unpitch(gx, gy, gz):
        hx, hy = local(gx, gy)
        return hx, hy * cp + gz * sp, -hy * sp + gz * cp

    # the ray through each pixel, marched down from above the ridge: the first height where it is inside
    # the solid (a high ridge foreshortened: a fixed point of the height would not settle)
    p = HEADS[look]
    ridge_top = RIDGE * 2 * p["wing"][0] + 1.0
    if pitch == 0.0:
        z = np.zeros_like(sx)
        found = np.zeros(sx.shape, bool)
        for t in np.linspace(ridge_top, 0.0, 48):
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
    else:
        span_z = max(abs(p["tip"]), abs(p["wing"][1])) * abs(sp) + ridge_top
        gz = np.zeros_like(sx)
        found = np.zeros(sx.shape, bool)
        for t in np.linspace(span_z, -span_z, 64):
            gy_t = (sy - t * ce) / se
            lx_t, ly_t, lz_t = unpitch(sx, gy_t, t)
            h, _ = _height(look, lx_t, ly_t)
            hit = ~found & (h > 0) & (lz_t <= h) & (lz_t >= -0.6)
            gz = np.where(hit, t, gz)
            found |= hit
        gx, gy = sx, (sy - gz * ce) / se
        lx, ly, _ = unpitch(gx, gy, gz)
        _, d = _height(look, lx, ly)
        inside = found & (d < 0)
        e = 0.2
        dlx = (_height(look, lx + e, ly)[0] - _height(look, lx - e, ly)[0]) / (2 * e)
        dly = (_height(look, lx, ly + e)[0] - _height(look, lx, ly - e)[0]) / (2 * e)
        # local normal (-dlx, -dly, 1), pitched forward by +pitch then turned by +heading
        nx0, ny0, nz0 = -dlx, -dly, np.ones_like(dlx)
        ny1 = ny0 * cp - nz0 * sp
        nz1 = ny0 * sp + nz0 * cp
        nx2 = nx0 * c - ny1 * s
        ny2 = nx0 * s + ny1 * c
        normal = np.dstack([nx2, ny2, nz1])
        normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    diff = np.clip(normal @ GROUND_LIGHT, 0, 1)
    lit = np.clip((diff - 0.15) / 0.75, 0, 1)
    pts = _outline(look)
    lo_y, hi_y = min(y for _, y in pts), max(y for _, y in pts)
    along = np.clip((ly - lo_y) / (hi_y - lo_y), 0, 1)   # 0 at the tail, 1 at the tip
    rgb = SHADE_BRONZE[None, None] * (1 - lit[..., None]) + LIT_GOLD[None, None] * lit[..., None]
    rgb = rgb * (0.85 + 0.25 * along)[..., None]
    spec = np.clip(normal @ GROUND_HALF, 0, 1) ** p["shine"] * p["gloss"] * inside * (lit > 0.5)
    # the shadow on the ground, moved down and right, blurred, and a dark halo all round
    g0y = sy / se
    ox, oy = local(sx - 2.0 * k * 48 / 64.0, g0y + 2.0 * k * 48 / 64.0 / se)
    shadow = _blur((sdf_polygon(ox, oy, _outline(look)) < 0).astype(float), max(1, int(3.0 * SS / k * 64 / 48.0 / 2)))
    halo = np.clip(1.0 - np.clip(d, 0, None) / (1.6 * fine), 0, 1) * (d >= 0)
    edge = np.clip(1.0 - np.abs(d + 0.5 * fine) / (0.9 * fine), 0, 1)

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


def _heading(job):
    look, i, pitch = job
    b, s, _ = arrowhead(look, 2 * math.pi * i / FRAMES, pitch=pitch)
    return i, b, s


def head_frames(look, pool, pitch=0.0):
    """The look's two sheets (body, shine): FRAMES headings, frame i turned i / FRAMES of a turn counterclockwise.
    A frame is ten seconds to draw: two at a time (pool)."""
    rows = FRAMES // FRAMES_ROW
    body = np.zeros((rows * FRAME, FRAMES_ROW * FRAME, 4), np.uint8)
    shine = body.copy()
    for i, b, s in pool.imap_unordered(_heading, [(look, i, pitch) for i in range(FRAMES)]):
        r, q = divmod(i, FRAMES_ROW)
        edge = np.ones(b.shape[:2], bool)
        edge[MARGIN:-MARGIN, MARGIN:-MARGIN] = False
        if pitch == 0.0 and b[edge, 3].max() > TAIL:
            sys.exit("%s heading %d draws within %d px of its frame's edge" % (look, i, MARGIN))
        b[edge] = 0  # the shadow's faintest tail, under TAIL, cut
        s[edge] = 0
        body[r * FRAME:(r + 1) * FRAME, q * FRAME:(q + 1) * FRAME] = b
        shine[r * FRAME:(r + 1) * FRAME, q * FRAME:(q + 1) * FRAME] = s
    # the highlight at SHINE_FRAME a frame: each pixel the mean of the block it stands for
    f = FRAME // SHINE_FRAME
    h, w = shine.shape[:2]
    shine = (shine.reshape(h // f, f, w // f, f, 4).astype(np.float64).mean(axis=(1, 3)) + 0.5).astype(np.uint8)
    return body, shine


def body_sheets(body):
    """The body's 64 frames as BODY_SHEETS sheets of 16, four a row: each 1024 a side (the largest
    texture file known to load here; one sheet of 64 would be 2048)."""
    per, row = FRAMES // BODY_SHEETS, BODY_ROW
    out = []
    for k in range(BODY_SHEETS):
        sheet = np.zeros((per // row * FRAME, row * FRAME, 4), np.uint8)
        for j in range(per):
            r, q = divmod(k * per + j, FRAMES_ROW)
            y, x = divmod(j, row)
            sheet[y * FRAME:(y + 1) * FRAME, x * FRAME:(x + 1) * FRAME] = body[r * FRAME:(r + 1) * FRAME, q * FRAME:(q + 1) * FRAME]
        out.append(sheet)
    return out


def write_tga(path, rgba):
    Image.fromarray(np.ascontiguousarray(rgba), "RGBA").save(path, format="TGA", compression="tga_rle")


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
    pitched_only = "--pitched-only" in sys.argv
    import multiprocessing
    workers = 4
    if pitched_only:
        # Lossless RLE-convert existing -4.tga level sheets to -5.tga without re-rendering
        for look in HEADS:
            for k in range(1, BODY_SHEETS + 1):
                src = os.path.join(OUT, "%sBody%d-4.tga" % (look, k))
                if os.path.exists(src):
                    write_tga(os.path.join(OUT, "%sBody%d-%d.tga" % (look, k, HEAD_VERSION)), np.array(Image.open(src).convert("RGBA")))
            src = os.path.join(OUT, "%sShine-4.tga" % look)
            if os.path.exists(src):
                write_tga(os.path.join(OUT, "%sShine-%d.tga" % (look, HEAD_VERSION)), np.array(Image.open(src).convert("RGBA")))
        with multiprocessing.Pool(workers) as pool:
            for suffix, pitch in (("Up", PITCH_UP), ("Down", PITCH_DOWN)):
                body, shine = head_frames("Arrowhead", pool, pitch=pitch)
                for k, sheet in enumerate(body_sheets(body)):
                    write_tga(os.path.join(OUT, "Arrowhead%sBody%d-%d.tga" % (suffix, k + 1, HEAD_VERSION)), sheet)
                write_tga(os.path.join(OUT, "Arrowhead%sShine-%d.tga" % (suffix, HEAD_VERSION)), shine)
        print("wrote RLE -5.tga level sheets and Arrowhead Up/Down pitched sheets")
        return
    artout.clear(OUT, "*.tga")
    with multiprocessing.Pool(workers) as pool:
        for look in HEADS:
            for suffix, pitch in (("", 0.0), ("Up", PITCH_UP), ("Down", PITCH_DOWN)):
                body, shine = head_frames(look, pool, pitch=pitch)
                for k, sheet in enumerate(body_sheets(body)):
                    write_tga(os.path.join(OUT, "%s%sBody%d-%d.tga" % (look, suffix, k + 1, HEAD_VERSION)), sheet)
                write_tga(os.path.join(OUT, "%s%sShine-%d.tga" % (look, suffix, HEAD_VERSION)), shine)
    for name, fn in CROWN_PARTS.items():
        write_tga(os.path.join(OUT, "Crown%s-%d.tga" % (name, CROWN_VERSION)), fn())
    print("wrote %s and the Crown's parts" % ", ".join("%sBody1..%d/Shine-%d.tga" % (n, BODY_SHEETS, HEAD_VERSION) for n in HEADS))


if __name__ == "__main__":
    main()
