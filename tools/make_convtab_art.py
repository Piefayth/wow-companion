"""The conversation tabs (docs/looks.md, conversation tabs round 6): each tab a
thing of its own material, painted here as a height field lit from the top left
as the window's frame is (make_frame_art.py's shade()), never Blizzard's art:

- Banner: dyed cloth on a turned iron pole, folds of unequal depth, a hem.
- Sign: a weathered board on iron straps hung by forged chains, chamfered.
- Leather: a file's index tab, tapered, its top curled over, one row of stitches.
- Note: a parchment notice tacked to the panel, ragged, aged at its edges.

    python tools/make_convtab_art.py   writes addon/WowCompanion_Agent/Art/ConvTab-<set>-<piece>-<v>.tga
                                       and target/convtabs/<look>.png (each look as the window's
                                       real top at 4K, 2.7 px a unit; a 3x zoom of its joins)

A tab is any width, so each is drawn once, IN + NP periods + IN wide, and cut
in three (ConvLooks.lua's tab()): Left (OUT outside the body's left side, IN
inside it), Run (one period P of the middle) and Right. The material repeats
every P along the tab (its noise drawn on a ring of P units), and the ends are
cut where it starts a period, so Run tiled a whole number of times between them
meets each end on the same texels: no join can show. Shade<piece> is the
shadow a tab casts, cut the same way. The game draws a slice margin a texel a
unit (measured 2026-12-02), too coarse at 2.7 px a unit, so the ends are
textures of their own at DENSITY texels a unit.

The check runs ConvLooks.lua itself (lupa) and draws what it lays out over the
window's top (the frame's, the main tabs' and the wells' own textures) with the
game's bilinear sampling. The game keeps a texture for the session under its
path, so a change bumps VERSION (and ConvLooks.lua's V).
"""
import glob
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

import artout
from make_frame_art import fit, shade
from make_scrollbar_art import write_tga

VERSION = 3
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Art")
K = 16  # samples a unit drawn
DENSITY = 8  # texels a unit written
NP = 2  # periods drawn between the ends
# Every period is longer than a tab's middle at the medium size, so no tab
# shows its material twice (16 units showed as a pattern restarting)
# ConvLooks.lua's SETS: units outside and inside each end, over the body and
# under it, the body's height, the period
SETS = {
    "Banner": dict(OUT=16, IN=16, UP=2, DOWN=6, BH=30, P=64),
    "Sign": dict(OUT=6, IN=10, UP=9, DOWN=5, BH=20, P=64),
    "Leather": dict(OUT=6, IN=10, UP=2, DOWN=0, BH=30, P=64),
    "Note": dict(OUT=6, IN=10, UP=2, DOWN=5, BH=20, P=64),
}


def pot(n):
    p = 1
    while p < n:
        p *= 2
    return p


class Tab:
    """One set's canvas: x from -OUT to TW + OUT, y from -UP to BH + DOWN (the
    body from 0 to TW, 0 to BH), K samples a unit; phase, where along its
    period the material is (0 at each end's inner edge)."""

    def __init__(self, name):
        self.name, s = name, SETS[name]
        self.__dict__.update(s)
        self.TW = 2 * self.IN + NP * self.P
        w, h = self.TW + 2 * self.OUT, self.UP + self.BH + self.DOWN
        yy, xx = np.mgrid[0:h * K, 0:w * K]
        self.x = -self.OUT + (xx + 0.5) / K
        self.y = -self.UP + (yy + 0.5) / K
        self.col = (xx - (self.OUT + self.IN) * K) % (self.P * K)  # the sample's column in its period
        self.phase = (self.col + 0.5) / (self.P * K)
        self.rng = np.random.default_rng(sum(map(ord, name)))

    def noise(self, sx, sy):
        """Smooth noise, its grain sx by sy units, repeating every P along x."""
        rows = self.y.shape[0] + 8 * K
        n = self.rng.normal(0, 1, (rows, self.P * K))
        n = ndimage.gaussian_filter(n, (sy * K, sx * K), mode=("nearest", "wrap"))
        n = n[4 * K:4 * K + self.y.shape[0]]
        n = n[:, self.col[0]]
        return n / max(n.std(), 1e-9)

    def ends(self, reach=3):
        """1 at the ends, 0 from `reach` units before each end's inner edge
        on: what only an end has (a knot, a staple) must be gone where the
        run begins, or the run would meet it on different texels."""
        return 1 - sstep(self.IN - reach, self.IN, np.minimum(self.x, self.TW - self.x))


def sstep(e0, e1, v):
    t = np.clip((v - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def rbox(x, y, x0, y0, x1, y1, r):
    """Units inside a box with round corners (negative outside)."""
    cx, cy, hx, hy = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
    qx, qy = np.abs(x - cx) - (hx - r), np.abs(y - cy) - (hy - r)
    return -(np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - r)


def cover(sd):
    """Coverage of a sample from its signed distance, antialiased over a sample."""
    return np.clip(sd * K + 0.5, 0, 1)


def pal(*cols):
    return tuple(np.array(c, float) for c in cols)


def cast(t, a, dx, dy, blur):
    """The shadow alpha a shape casts: shifted down and right, softened (round
    the period when t, a tab, is given)."""
    s = ndimage.shift(a, (dy * K, dx * K), order=1, mode="nearest" if t else "constant")
    return np.clip(ndimage.gaussian_filter(s, blur * K, mode=("nearest", "wrap") if t else "constant"), 0, 1)


# --- the materials -------------------------------------------------------------

# blackened forged iron, cool, its lights catching
IRON = pal((12, 12, 13), (50, 50, 54), (168, 166, 162))


def banner():
    """Dyed cloth hung on a turned iron pole: its top wrapped round the pole
    (a sleeve), gathered folds of unequal depth deepening down it (each fold's
    underside in shadow), a weighted hem turned up along a dagged edge, the
    pole's ends with collars and turned finials out past it."""
    t = Tab("Banner")
    x, y, TW, BH = t.x, t.y, t.TW, t.BH
    RY, RR, REACH = 1.7, 1.7, 4.2  # the pole's centre and radius, its finials' reach past the cloth
    SLEEVE = 4.6
    D = 3.2  # the hem's notches, up from the tongues' tips
    p = t.phase
    foot = BH - D * np.abs(2 * ((2 * p) % 1) - 1) ** 1.6  # two tongues a period
    sd = np.minimum.reduce([x, TW - x, y, (foot - y) * 0.7])
    a_cloth = cover(sd)
    # the pole: a rod, a collar and a turned finial (a ball on a neck) each end
    along = (x > -REACH + 1) & (x < TW + REACH - 1)
    rod_r = np.where(along, RR - np.abs(y - RY), -1)
    ex = np.maximum(-x, x - TW)  # out past the cloth's sides
    collar = np.where(np.abs(ex - 1.2) < 0.75, RR + 0.5 - np.abs(y - RY), -1)
    ball = 2.3 - np.hypot(ex - REACH, y - RY)
    neck = np.where(np.abs(ex - 2.3) < 0.6, RR - 0.3 - np.abs(y - RY), -1)
    rsd = np.maximum.reduce([rod_r, collar, ball, neck])
    a_rod = cover(rsd)
    rod_h = np.maximum.reduce([np.sqrt(np.clip(1 - ((y - RY) / RR) ** 2, 0, 1)) * along,
                               np.sqrt(np.clip(1 - ((y - RY) / (RR + 0.5)) ** 2, 0, 1)) * 1.25 * (collar > -0.4),
                               np.sqrt(np.clip(1 - (np.hypot(ex - REACH, y - RY) / 2.3) ** 2, 0, 1)) * 2.0])
    rod = shade(ndimage.gaussian_filter(rod_h, K * 0.07), IRON, K, gloss=0.4, power=18)
    rod = rod * (1 - 0.55 * np.exp(-np.maximum(rsd, 0) / 0.25))[..., None]
    pole_shade = np.exp(-np.maximum(y - RY - RR, 0) / 1.4) * (y > RY)  # the pole's shadow on the cloth
    # the folds: two to a period, one deep, one shallow, each a soft round
    # crest with a sharper valley, deepening down the cloth
    u = np.clip((y - SLEEVE) / (BH - SLEEVE), 0, 1)
    amp = 0.4 + 2.8 * u ** 0.7
    # folds of unequal width and depth: harmonics of the period, each crest
    # softened, each valley sharp
    rng = np.random.default_rng(11)
    wave = sum(rng.uniform(0.3, 1.0) / k ** 0.6 * np.sin(2 * np.pi * k * p + rng.uniform(0, 6.3)) for k in range(2, 6))
    fold = amp * 0.9 * (np.abs(wave) ** 0.7)
    sleeve = np.sqrt(np.clip(1 - ((y - SLEEVE / 2) / (SLEEVE / 2)) ** 2, 0, 1)) * 1.5
    crease = 0.6 * np.exp(-((y - SLEEVE) / 0.5) ** 2)
    hem = 0.5 * (1 - sstep(0.9, 1.7, foot - y))  # the turned-up hem, a step proud of the cloth above it
    hgt = np.where(y < SLEEVE, sleeve, fold + hem) - crease
    hgt = hgt + 0.012 * t.noise(0.1, 0.1) + 0.04 * t.noise(0.6, 4) + 0.45 * sstep(0, 1.2, sd)
    dye = pal((14, 8, 8), (54, 30, 28), (132, 88, 74))  # an old guild banner's wine gone brown
    col = shade(ndimage.gaussian_filter(hgt, K * 0.1, mode=("nearest", "wrap")), dye, K, gloss=0.05, power=8)
    col = col * (1 + 0.04 * t.noise(6, 8))[..., None]
    col = col * (0.72 + 0.28 * sstep(0, 7, y))[..., None] * (1 - 0.35 * pole_shade)[..., None]
    col = col * (1 - 0.3 * np.exp(-((foot - y - 1.7) / 0.3) ** 2) - 0.4 * np.exp(-np.maximum(sd, 0) / 0.45)
                 * (y > SLEEVE))[..., None]  # the hem's seam, the cut edge
    a = a_cloth + a_rod * (1 - a_cloth)
    rgb = (col * a_cloth[..., None] + rod * (a_rod * (1 - a_cloth))[..., None]) / np.maximum(a, 1e-6)[..., None]
    return t, rgb, a, cast(t, a, 1.0, 2.2, 1.4)


def sign():
    """A signboard hung on two chains: a weathered board, its face chamfered
    round (a lit bevel on top, a dark one under), chipped at the edges, grain
    along it; an iron strap round the board under each chain, riveted, its
    ring taking the chain; the chains, forged links, run up to the art's top
    (the rule)."""
    t = Tab("Sign")
    x, y, TW, BH, UP = t.x, t.y, t.TW, t.BH, t.UP
    box = rbox(x, y, 0, 0, TW, BH, 1.4)
    sd = box - 0.4 * np.maximum(t.noise(1.0, 0.5), 0) * (box < 1.2)  # bites out of its edges
    a_board = cover(sd)
    hgt = 1.6 * np.clip(sd / 2.0, 0, 1) ** 0.8
    ring = y * 0.6 + 1.5 * t.noise(9, 2.4) + 0.2 * t.noise(2, 0.5)
    lines = (0.5 + 0.5 * np.sin(2 * np.pi * ring)) ** 6
    hgt = hgt - 0.06 * lines + 0.02 * t.noise(5, 0.08)
    wood = pal((14, 11, 8), (48, 40, 32), (150, 134, 112))  # weathered, gone grey, its lit edges pale
    col = shade(ndimage.gaussian_filter(hgt, K * 0.06, mode=("nearest", "wrap")), wood, K, gloss=0.05, power=10)
    col = col * (1 - 0.3 * lines)[..., None] * (1 + 0.08 * t.noise(12, 4))[..., None]
    col = col * (1 - 0.6 * np.exp(-np.maximum(sd, 0) / 0.3))[..., None]
    # the straps: a band round the board under each chain, two rivets, a ring
    metal = np.zeros_like(x)
    mh = np.zeros_like(x)
    v = y + UP  # down from the rule
    hang = (v >= 0) & (y < -1.2)
    link = v % 2.6
    face = (np.floor(v / 2.6) % 2) == 0
    for cx in (5.5, TW - 5.5):
        strap = (np.abs(x - cx) < 1.6) & (box > -0.3)
        sh = np.clip(np.minimum(1.6 - np.abs(x - cx), box + 0.3) / 0.5, 0, 1) * 0.9
        rivets = np.maximum(np.sqrt(np.clip(1 - (np.hypot(x - cx, y - 4.5) / 0.65) ** 2, 0, 1)),
                            np.sqrt(np.clip(1 - (np.hypot(x - cx, y - BH + 4.5) / 0.65) ** 2, 0, 1)))
        eye = np.clip(1 - np.abs(np.hypot((x - cx) / 1.0, y + 0.6) - 1.05) / 0.38, 0, 1) * (y < 0.2)
        ring_d = np.abs(np.hypot((x - cx) / 1.2, (link - 1.3) / 1.45) - 1)
        side = np.clip(1 - np.abs(x - cx) / 0.75, 0, 1) * np.clip(1 - np.abs(link - 1.3) / 1.7, 0, 1)
        chain = np.where(face, np.clip(1 - ring_d / 0.5, 0, 1), side) * hang
        metal = np.maximum.reduce([metal, strap * 1.0, chain, eye])
        mh = np.maximum.reduce([mh, np.where(strap, sh + 0.6 * rivets, 0), chain, eye])
    a_metal = np.clip(metal * 3, 0, 1)
    iron = shade(ndimage.gaussian_filter(mh, K * 0.05), IRON, K, gloss=0.35, power=16)
    a = a_board + a_metal * (1 - a_board)
    rgb = (col * (a_board * (1 - a_metal))[..., None] + iron * a_metal[..., None]) / np.maximum(
        a_board * (1 - a_metal) + a_metal, 1e-6)[..., None]
    return t, rgb, a, cast(t, np.maximum(a_board, a_metal * 0.6), 1.3, 2.0, 1.4)


def leather():
    """A file's index tab of oiled leather: its sides tapered in toward the
    top, round shoulders, its top edge curled over (a lit roll, its underside
    dark), one row of stitches under the curl, a shade off the leather, fine
    grain; its foot runs on down out of the art (ConvLooks.lua stands it
    behind the chat's edge)."""
    t = Tab("Leather")
    x, y, TW, BH = t.x, t.y, t.TW, t.BH
    R, SLANT = 3.5, 4.5  # the shoulders' radius; how far each side leans in over the tab's height
    inset = SLANT * np.clip(1 - y / 16, 0, 1)  # the sides lean in toward the top, straight below
    u = (np.minimum(x, TW - x) - inset) * np.cos(np.arctan(SLANT / 16))  # in from the nearer side
    qx, qy = np.maximum(R - u, 0), np.maximum(R - y, 0)
    sd = np.where((qx > 0) & (qy > 0), R - np.hypot(qx, qy), np.minimum(u, y))
    a = cover(sd)
    top = y  # down from the top edge
    curl = np.sqrt(np.clip(1 - ((top - 1.4) / 1.4) ** 2, 0, 1)) * 1.5 * (top < 2.8)
    under = np.exp(-((top - 3.0) / 0.45) ** 2)  # the curl's shadow on the face
    side = 0.9 * sstep(0, 1.6, sd)  # the edge's thickness rounding down
    ST, STEP = 4.6, 2.0  # the stitches, along under the curl only
    run = (x - t.IN) % STEP
    on = (np.abs(y - ST) < 0.3) & (sd > 2.4)
    dash = on & (run / STEP < 0.6)
    thread = ndimage.gaussian_filter(dash.astype(float), K * 0.07)
    holes = ndimage.gaussian_filter((on & ~dash).astype(float), K * 0.08) * on
    grain = t.noise(0.14, 0.14)
    hgt = np.maximum(curl, side * 0.9 + 0.35 * sstep(3, 8, sd)) + 0.018 * grain + 0.2 * thread
    hide = pal((15, 10, 7), (56, 38, 27), (140, 108, 82))  # umber
    col = shade(ndimage.gaussian_filter(hgt, K * 0.07, mode=("nearest", "wrap")), hide, K, gloss=0.22, power=12)
    col = col * (1 + 0.07 * t.noise(5, 3) + 0.025 * grain)[..., None]
    col = col * (1 - 0.55 * np.exp(-np.maximum(sd, 0) / 0.35) - 0.4 * under * (sd > 1))[..., None]
    linen = shade(ndimage.gaussian_filter(thread * 0.5, K * 0.06), pal((30, 20, 13), (76, 54, 36), (116, 88, 62)),
                  K, gloss=0.05, power=8)
    col = col + (linen - col) * np.clip(thread * 1.3, 0, 1)[..., None]
    col = col * (1 - 0.4 * holes)[..., None]
    return t, col, a, None


def note():
    """A parchment notice tacked to the panel, as on a town's notice board:
    aged paper, its edges ragged and darkened, cockled a little, mottled,
    an iron tack through each top corner."""
    t = Tab("Note")
    x, y, TW, BH = t.x, t.y, t.TW, t.BH
    box = rbox(x, y, 0, 0, TW, BH, 0.8)
    sd = box - 0.45 * np.abs(t.noise(0.5, 0.5)) * (box < 1.5)  # a ragged edge
    a = cover(sd)
    hgt = 0.5 * sstep(0, 2.5, sd) + 0.08 * t.noise(3.5, 2.5) + 0.004 * t.noise(0.15, 0.15)
    paper = pal((62, 48, 30), (146, 122, 86), (208, 188, 148))
    col = shade(ndimage.gaussian_filter(hgt, K * 0.08, mode=("nearest", "wrap")), paper, K, gloss=0.02, power=6)
    col = col * (1 - 0.05 * np.abs(t.noise(7, 4)) - 0.04 * np.maximum(t.noise(3, 2), 0) ** 1.5
                 - 0.06 * sstep(4, BH, y))[..., None]
    col = col * (1 - 0.6 * np.exp(-np.maximum(sd, 0) / 1.6) - 0.35 * np.exp(-np.maximum(sd, 0) / 0.3))[..., None]
    tacks = np.zeros_like(x)
    ring = np.zeros_like(x)
    for cx in (3.4, TW - 3.4):
        r = np.hypot(x - cx, y - 3.2)
        tacks = np.maximum(tacks, np.sqrt(np.clip(1 - (r / 1.1) ** 2, 0, 1)))
        ring = np.maximum(ring, np.exp(-((r - 1.2) / 0.35) ** 2) + 0.5 * np.exp(-(np.hypot(x - cx - 0.7, y - 4.1) / 1.0) ** 2))
    col = col * (1 - 0.45 * ring)[..., None]
    iron = shade(ndimage.gaussian_filter(tacks, K * 0.06), IRON, K, gloss=0.4, power=18)
    col = col + (iron - col) * np.clip(tacks * 5, 0, 1)[..., None]
    return t, col, a, cast(t, a, 1.1, 1.6, 1.2)


MATERIALS = [banner, sign, leather, note]


def pieces(t, rgb, a, sh):
    """The set's textures: its three pieces, and its shadow's."""
    pre = np.concatenate([rgb * a[..., None], a[..., None]], -1)
    rows = pot(int(np.ceil(pre.shape[0] / K * DENSITY)))
    end = (t.OUT + t.IN) * K
    run = (t.OUT + t.IN + t.P) * K
    right = (t.OUT + t.IN + NP * t.P) * K

    def cut(p, a0, a1):
        return fit(p[:, a0:a1], ((a1 - a0) * DENSITY // K, rows))
    out = {"Left": cut(pre, 0, end), "Run": cut(pre, end, run), "Right": cut(pre, right, pre.shape[1])}
    if sh is not None:
        spre = np.concatenate([np.zeros(sh.shape + (3,)), sh[..., None]], -1)
        out.update({"Shade" + k: v for k, v in
                    {"Left": cut(spre, 0, end), "Run": cut(spre, end, run), "Right": cut(spre, right, spre.shape[1])}.items()})
    return out


def render():
    art = {}
    for make in MATERIALS:
        t, rgb, a, sh = make()
        for piece, img in pieces(t, rgb, a, sh).items():
            art["%s-%s" % (t.name, piece)] = img
    return art


# --- the check: each look as the window's real top --------------------------------

PX = 2.7  # 4K pixels a unit
WINDOW = 760.0  # the medium window
RIM, GAP, BAND, RULE_FOOT, INSET, FLOOR = 6.0, 7.0, 22.6, 25.6, 4.0, 3.0
WELL_TOP = RULE_FOOT + GAP
PLAQUE_W, PLAQUE_H, PLAQUE_UP, TABS_X, STEP, IDLE_HEAD = 80.0, 34.0, 30.0, 32.0, 80.0, 7.0
RISE, JOIN_SIDE, JOIN_INNER = 26.0, 8.0, 12.5
MAIN = ["Chat", "Settings", "Status", "Prices", "Auction", "Errands", "Loot"]
CONV = [("", "Main", ""), ("l1", "L1", "L1"), ("l2", "L2", "L2"), ("r1", "R1", "R1"), ("r2", "R2", "R2"),
        ("quick", "Quick", "L2 R2")]
NAME, NAME_HL, NAME_LIT = (199, 176, 135), (232, 214, 171), (250, 235, 199)
ABOVE, BELOW = 36.0, 64.0  # units shown over the window's top and under the strip
CHAT = ["You: What did Linen Cloth go for on the last scan?",
        "Linen Cloth sold at 12s a stack on the Alliance house and 9s on the Horde's;",
        "40 stacks left between the last two scans."]
LIP = ((0, 1.5, 3.0, 4.4, 5.9, 7.4, 8.9, 10.4, 11.9, 13.3, 16.3),
       (0.67, 0.57, 0.48, 0.40, 0.33, 0.24, 0.17, 0.12, 0.07, 0.02, 0))


def tga(path):
    return np.asarray(Image.open(path).convert("RGBA"), float)


_files = {}


def texture(path, art):
    """A texture the game would load from `path`, as straight RGBA."""
    if path not in _files:
        name = path.split("\\")[-1]
        if name.startswith("ConvTab-"):
            _files[path] = art[name[len("ConvTab-"):name.rindex("-")]]
        elif path.endswith("ShadowOverlay-Bottom"):
            v = np.interp(16.3 - (np.arange(64) + 0.5) / 64 * 16.3, *LIP)
            img = np.zeros((64, 4, 4))
            img[..., 3] = v[:, None] * 255
            _files[path] = img
        else:
            parts = path.split("\\")
            _files[path] = tga(os.path.join(ROOT, "addon", parts[2], *parts[3:]) + ".tga")
    return _files[path]


class Shot:
    """The window's top at 4K: x, y in units from the window's top left."""

    def __init__(self, h):
        self.ox, self.oy = 12 * PX, ABOVE * PX
        w = int(round((WINDOW + 24) * PX))
        self.img = np.zeros((int(round((ABOVE + h) * PX)), w, 3))
        self.img[:] = (34, 38, 30)  # the world behind, dim

    def px(self, x, y):
        return self.ox + x * PX, self.oy + y * PX

    def draw(self, tex, x0, y0, x1, y1, coord=(0, 0, 0, 1, 1, 0, 1, 1), wrap=False, rgb=(1, 1, 1), alpha=1.0,
             add=False, tile=False):
        """tex over the rect (units), sampled as the game does: bilinear, the
        texture's own wrap; pixels whose centres are inside. tile: a texel a pixel."""
        a, b = self.px(x0, y0)
        c, d = self.px(x1, y1)
        i0, i1 = int(np.ceil(b - 0.5)), int(np.ceil(d - 0.5))
        j0, j1 = int(np.ceil(a - 0.5)), int(np.ceil(c - 0.5))
        i0, j0 = max(i0, 0), max(j0, 0)
        i1, j1 = min(i1, self.img.shape[0]), min(j1, self.img.shape[1])
        if i1 <= i0 or j1 <= j0:
            return
        th, tw = tex.shape[:2]
        py, px = np.mgrid[i0:i1, j0:j1] + 0.5
        if tile:
            tu, tv = px - a - 0.5, py - b - 0.5
            wrap = True
        else:
            s, t = (px - a) / (c - a), (py - b) / (d - b)
            u = coord[0] + s * (coord[4] - coord[0])
            v = coord[1] + t * (coord[3] - coord[1])
            tu, tv = u * tw - 0.5, v * th - 0.5
        xa, ya = np.floor(tu).astype(int), np.floor(tv).astype(int)
        fx, fy = (tu - xa)[..., None], (tv - ya)[..., None]

        def at(yi, xi):
            xi = xi % tw if wrap else np.clip(xi, 0, tw - 1)
            yi = yi % th if tile else np.clip(yi, 0, th - 1)
            p = tex[yi, xi]
            return np.concatenate([p[..., :3] * p[..., 3:] / 255, p[..., 3:]], -1)  # premultiplied
        p = (at(ya, xa) * (1 - fx) + at(ya, xa + 1) * fx) * (1 - fy) + (at(ya + 1, xa) * (1 - fx) + at(ya + 1, xa + 1) * fx) * fy
        col = p[..., :3] * np.array(rgb)
        al = p[..., 3:] / 255 * alpha
        dst = self.img[i0:i1, j0:j1]
        if add:
            self.img[i0:i1, j0:j1] = dst + col * alpha
        else:
            self.img[i0:i1, j0:j1] = dst * (1 - al) + col * alpha

    def nine(self, prefix, x0, y0, x1, y1, rim, top):
        p = lambda n: tga(os.path.join(OUT, "%s-%s-22.tga" % (prefix, n)))
        self.draw(p("TopLeftCorner"), x0, y0, x0 + rim, y0 + top)
        self.draw(p("TopRightCorner"), x1 - rim, y0, x1, y0 + top)
        self.draw(p("TopEdge"), x0 + rim, y0, x1 - rim, y0 + top)
        self.draw(p("LeftEdge"), x0, y0 + top, x0 + rim, y1)
        self.draw(p("RightEdge"), x1 - rim, y0 + top, x1, y1)

    def text(self, x, y, s, col, size=12, anchor="lm", alpha=1.0, shadow=True):
        im = Image.fromarray(np.clip(self.img, 0, 255).astype(np.uint8))
        layer = Image.new("RGBA", im.size, (0, 0, 0, 0))
        dr = ImageDraw.Draw(layer)
        font = ImageFont.truetype("arial.ttf", int(round(size * PX)))
        sx, sy = self.px(x, y)
        a = int(255 * alpha)
        if shadow:
            dr.text((sx + PX, sy + PX), s, font=font, fill=(0, 0, 0, a), anchor=anchor)
        dr.text((sx, sy), s, font=font, fill=tuple(col) + (a,), anchor=anchor)
        self.img = np.asarray(Image.alpha_composite(im.convert("RGBA"), layer).convert("RGB"), float)

    def glyph(self, x, y, s, alpha):
        """A chord's glyph: the pad key's dark rounded square, its name on it."""
        im = Image.fromarray(np.clip(self.img, 0, 255).astype(np.uint8)).convert("RGBA")
        layer = Image.new("RGBA", im.size, (0, 0, 0, 0))
        dr = ImageDraw.Draw(layer)
        font = ImageFont.truetype("arialbd.ttf", int(round(7 * PX)))
        cx, cy = self.px(x, y)
        r = 7 * PX
        a = int(255 * alpha)
        dr.rounded_rectangle((cx - r, cy - r * 0.8, cx + r, cy + r * 0.8), radius=PX * 2, fill=(28, 28, 30, a),
                             outline=(120, 120, 120, a), width=int(PX * 0.6))
        dr.text((cx, cy), s, font=font, fill=(235, 235, 235, a), anchor="mm")
        self.img = np.asarray(Image.alpha_composite(im, layer).convert("RGB"), float)


def lua_looks():
    """ConvLooks.lua run as the game runs it, with the little of WC it reads."""
    import lupa
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("""WC = { Conversations = { list = { "", "l1", "l2", "r1", "r2", "quick" } },
        Style = { Vine = function(p) return [[Interface\\AddOns\\WowCompanion\\Art\\Vine-]] .. p .. "-9" end } }""")
    with open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "ConvLooks.lua"), encoding="utf-8") as f:
        lua.execute(f.read())
    return lua


def window_top(lua, look, open_="l2", hover="r1", down=False):
    """The window's top with `look`'s strip: Chat chosen, the conversation
    `open_` open, `hover` under the mouse (held when `down`)."""
    C = lua.globals().WC.ConvLooks
    H = float(C.LOOKS[look].height)
    sh = Shot(WELL_TOP + H + BELOW)
    W = WINDOW
    # the panel, the idle tabs under the rim, the rim, the chosen tab over it
    sh.draw(tga(os.path.join(ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga")), RIM, RIM, W - RIM, 400, tile=True,
            rgb=(0.72,) * 3)
    for i in range(1, len(MAIN)):
        x = TABS_X + i * STEP
        sh.draw(tga(os.path.join(OUT, "Tab-Idle-4.tga")), x, -PLAQUE_UP, x + PLAQUE_W, PLAQUE_H - PLAQUE_UP)
    sh.nine("Frame", 0, 0, W, 400, RIM, 28.0)
    xa = TABS_X + 3
    xb = xa + PLAQUE_W - 6
    for name, a, b in (("Left", xa - JOIN_SIDE, xa + JOIN_INNER), ("Run", xa + JOIN_INNER, xb - JOIN_INNER),
                       ("Right", xb - JOIN_INNER, xb + JOIN_SIDE)):
        sh.draw(tga(os.path.join(OUT, "Tab-Chosen-%s-4.tga" % name)), a, -RISE - 1, b, RULE_FOOT)
    sh.draw(tga(os.path.join(OUT, "Close-Normal-22.tga")), W - RIM - 3 - 14, (RIM + BAND - 14) / 2, W - RIM - 3,
            (RIM + BAND + 14) / 2)
    for i, name in enumerate(MAIN):
        x = TABS_X + i * STEP + PLAQUE_W / 2
        sh.text(x, -(RISE - RIM) / 2 if i == 0 else -(PLAQUE_UP - IDLE_HEAD) / 2, name, NAME_LIT if i == 0 else NAME,
                anchor="mm")
    sh.text(W / 2, (RIM + BAND) / 2, "Companion", (230, 201, 140), anchor="mm")
    # the chat well under the strip, its floor, its top shadow, its first lines
    x0, x1, top = RIM + GAP, W - RIM - GAP, WELL_TOP + H
    sh.draw(tga(os.path.join(ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga")), x0 + FLOOR, top + FLOOR,
            x1 - FLOOR, top + 200, tile=True)
    for i, line in enumerate(CHAT):
        sh.text(x0 + 14, top + 14 + i * 16, line, (220, 220, 220) if i else (200, 190, 160), size=11)
    lip = np.zeros((64, 4, 4))
    lip[..., 3] = np.interp((np.arange(64) + 0.5) / 64 * 24, *LIP)[:, None] * 255
    sh.draw(lip, x0 + INSET, top + INSET, x1 - 40, top + INSET + 24)
    sh.nine("Inset", x0, top, x1, top + 200, INSET, INSET)
    # the strip, as ConvList.lua paints it
    Ws = W - 2 * (RIM + GAP)
    lay = C.Lay(Ws, H, open_, hover, look, down)
    art = ART
    for d in sorted(list(lay.pieces.values()), key=lambda d: (LAYERS.index(d.layer), d.sub or 0)):
        x, y = x0 + d.x, WELL_TOP + d.y
        if d.after:
            x = prev  # anchored to the piece before it, as ConvList.lua does
        prev = x + d.w
        if d.stone:
            sh.draw(tga(os.path.join(ROOT, "addon", "WowCompanion", "Art",
                                     "SlateLight-6.tga" if d.stone == "claude" else "Slate-6.tga")),
                    x, y, x + d.w, y + d.h, tile=True, rgb=(d.shade or 1,) * 3, alpha=d.alpha or 1, add=bool(d.add))
            continue
        coord = tuple(d.coord.values()) if d.coord else (0, 0, 0, 1, 1, 0, 1, 1)
        rgb = tuple(d.rgb.values()) if d.rgb else (1, 1, 1)
        sh.draw(texture(d.tex, art), x, y, x + d.w, y + d.h, coord=coord, wrap=bool(d.wrapH), rgb=rgb,
                alpha=d.alpha if d.alpha is not None else 1, add=bool(d.add))
    for i, cap in enumerate(lay.caps.values()):
        c = list(cap.values())
        sh.glyph(x0 + c[0] + c[2] / 2, WELL_TOP + c[1] + c[3] / 2, "◀" if i == 0 else "▶", 1)
    for key, label, chord in CONV:
        r = lay.rows[key]
        y = WELL_TOP + r.h / 2 + r.dy
        on, hov = key == open_, key == hover
        a = r.alpha or 1
        ink = tuple(int(v * 255) for v in r.ink.values()) if r.ink else None
        sh.text(x0 + r.x + r.name, y, label, ink or (NAME_LIT if on else NAME_HL if hov else NAME), alpha=a,
                shadow=not ink)
        for j, g in enumerate(chord.split()):
            n = len(chord.split())
            sh.glyph(x0 + r.x + r.chord + (j - (n - 1) / 2) * 16, y, g, (1 if on else 0.6) * a)
    return np.clip(sh.img, 0, 255).astype(np.uint8)


LAYERS = ["BACKGROUND", "BORDER", "ARTWORK", "OVERLAY"]
ART = {}


def check(art):
    ART.update(art)
    lua = lua_looks()
    C = lua.globals().WC.ConvLooks
    folder = os.path.join(ROOT, "target", "convtabs")
    os.makedirs(folder, exist_ok=True)
    out = []
    for page in C.PAGES.values():
        for look in page.values():
            path = os.path.join(folder, "%s.png" % look)
            if path in out:
                continue
            img = window_top(lua, look)
            held = window_top(lua, look, down=True)
            # the strip at 3x: the open tab and its neighbours, the hovered one, held
            s0, s1 = int((ABOVE + WELL_TOP - 10) * PX), int((ABOVE + WELL_TOP + C.LOOKS[look].height + 14) * PX)
            zoom = Image.fromarray(img[s0:s1, int(130 * PX):int(480 * PX)])
            zoom = zoom.resize((zoom.width * 2, zoom.height * 2), Image.NEAREST)
            heldz = Image.fromarray(held[s0:s1, int(300 * PX):int(560 * PX)])
            heldz = heldz.resize((heldz.width * 2, heldz.height * 2), Image.NEAREST)
            sheet = Image.new("RGB", (max(img.shape[1], zoom.width + heldz.width + 12), img.shape[0] + zoom.height + 12),
                              (52, 50, 46))
            sheet.paste(Image.fromarray(img), (0, 0))
            sheet.paste(zoom, (0, img.shape[0] + 12))
            sheet.paste(heldz, (zoom.width + 12, img.shape[0] + 12))
            sheet.save(path)
            out.append(path)
    return out


def main():
    art = render()
    # earlier versions only: this one's files are rewritten in place while it is drawn
    artout.clear(OUT, *[os.path.basename(p) for p in glob.glob(os.path.join(OUT, "ConvTab-*.tga"))
                        if not p.endswith("-%d.tga" % VERSION)])
    for stem, img in art.items():
        write_tga(os.path.join(OUT, "ConvTab-%s-%d.tga" % (stem, VERSION)), np.clip(img, 0, 255))
    print(len(art), "textures;", ", ".join(check(art)))


if __name__ == "__main__":
    main()
