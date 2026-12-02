"""The conversation tabs (ConvLooks.lua; the player's pick of round 7's M2,
docs/looks.md): a tab of the window's own blue, its lighter slate (Style.lua's
"claude" stone, at the game's grain and its own saturation), its sides leaning
in toward its top, its top corners hard, given its form by the frame's light alone (make_frame_art.py's
light: lit where it faces it, dark where it turns away), never a rim, a trim or
another material.

    python tools/make_convtab_art.py   writes addon/WowCompanion_Agent/Art/ConvTab-<Taper|TaperOpen>-<piece>-<v>.tga
                                       and target/convtabs/M2.png (the window's real top at 4K,
                                       2.7 px a unit; a 3x zoom of its joins), G6.png (the
                                       trial below, drawn here only) and M2-G6.png

A tab is any width, so it is drawn once, IN + NP periods + IN wide, and cut
in three (ConvLooks.lua's tab()): Left (OUT outside the body's left side, IN
inside it), Run (one period P of the middle) and Right. The slate repeats
every P along the tab (its own tile is one period), and the ends are cut where
a period starts, so Run tiled a whole number of times between them meets each
end on the same texels: no join can show; P is longer than a tab's middle at
the medium size, so no tab shows the slate twice. Shade<piece> is the shadow
a tab casts, cut the same way. The game draws a slice margin a texel a unit
(measured 2026-12-02), too coarse at 2.7 px a unit, so the ends are textures
of their own at DENSITY texels a unit.

The check runs ConvLooks.lua itself (lupa) and draws what it lays out over the
window's top (the frame's, the main tabs' and the wells' own textures) with the
game's bilinear sampling. The game keeps a texture for the session under its
path, so a change bumps VERSION (and ConvLooks.lua's ART).
"""
import glob
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

import artout
from make_frame_art import fit
from make_scrollbar_art import HALF, LIGHT, write_tga

VERSION = 7
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Art")
K = 16  # samples a unit drawn
DENSITY = 16 / 3  # texels a unit written: an end (24 units) 128, a period (96) 512
NP = 2  # periods drawn between the ends
# ConvLooks.lua's OUT, IN, UP, ART_H (BH here), P: units outside and inside each
# end, over the body, to its foot, the period
SETS = {
    "Taper": dict(OUT=8, IN=16, UP=2, DOWN=0, BH=36, P=96),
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



def rbox(x, y, x0, y0, x1, y1, r):
    """Units inside a box with round corners (negative outside)."""
    cx, cy, hx, hy = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
    qx, qy = np.abs(x - cx) - (hx - r), np.abs(y - cy) - (hy - r)
    return -(np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - r)


def cover(sd):
    """Coverage of a sample from its signed distance, antialiased over a sample."""
    return np.clip(sd * K + 0.5, 0, 1)


def cast(t, a, dx, dy, blur):
    """The shadow alpha a shape casts: shifted down and right, softened (round
    the period when t, a tab, is given)."""
    s = ndimage.shift(a, (dy * K, dx * K), order=1, mode="nearest" if t else "constant")
    return np.clip(ndimage.gaussian_filter(s, blur * K, mode=("nearest", "wrap") if t else "constant"), 0, 1)


# --- the stone -----------------------------------------------------------------

SLATE = os.path.join(ROOT, "addon", "WowCompanion", "Art", "SlateLight-6.tga")  # Style.lua's "claude" stone
_slate = []


def slate(t):
    """The window's lighter slate where each sample is, at the game's own
    grain (a texel a 4K pixel, 2.7 a unit; here 6 samples a texel, so its
    256 texels are a period, 96 units: 1% coarser than the game's), tiled
    with the period along the tab."""
    if not _slate:
        src = Image.open(SLATE).convert("RGB")
        n = src.width * 6
        _slate.append(np.asarray(src.resize((n, n), Image.BICUBIC), float))
    s = _slate[0]
    rows = ((np.arange(t.x.shape[0]) + 7 * K) % s.shape[0])
    return s[rows][:, t.col[0] % s.shape[1]]


def stone(t, sd, hgt, k=1.0):
    """The slate where sd > 0, given form by hgt (units) lit as the frame is
    lit: its own colour, lighter where it faces the light, darker where it
    turns away, a dark line where its edge meets what is under it. Its blue
    is the slate's own: the light only scales it."""
    hgt = ndimage.gaussian_filter(hgt, K * 0.08, mode=("nearest", "wrap"))
    gy, gx = np.gradient(hgt, 1 / K)
    n = np.stack([-gx, -gy, np.ones_like(gx)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    diff = np.clip(n @ LIGHT, 0, 1)
    flat = LIGHT[2]
    f = np.where(diff < flat, 0.3 + 0.7 * diff / flat, 1 + 2.0 * (diff - flat) / (1 - flat))
    # the highlight the slate's own colour too: the tabs are as saturated as the
    # window's slate, no more (raised, they were the most saturated thing in the
    # UI, the player, 2026-12-02)
    spec = np.clip(n @ HALF, 0, 1) ** 24 * 0.48
    col = slate(t) * (k * f + spec)[..., None]
    return col * (1 - 0.6 * np.exp(-np.maximum(sd, 0) / 0.3))[..., None]



def bevel(sd, w, rise=1.6):
    """A stone edge worn round: the height rising over w units in from the edge."""
    return rise * (1 - (1 - np.clip(sd / w, 0, 1)) ** 2)


def taper():
    """A tab of the slate whose sides lean in toward its top over its top 16
    units, its top corners hard (the UI rounds no corner so; the player,
    2026-12-02), its edge worn round; its foot runs on down out of the art
    (ConvLooks.lua stands it behind the chat's border)."""
    t = Tab("Taper")
    SLANT = 4.5
    inset = SLANT * np.clip(1 - t.y / 16, 0, 1)
    u = (np.minimum(t.x, t.TW - t.x) - inset) * np.cos(np.arctan(SLANT / 16))
    sd = np.minimum(u, t.y)
    hgt = bevel(sd, 1.8) + 0.04 * t.noise(1.5, 1.5)
    # its leaning sides in shade, so each tab stands apart from the panel
    col = stone(t, sd, hgt) * (1 - 0.4 * np.exp(-np.maximum(sd, 0) / 1.4) * (t.y > 1.5))[..., None]
    return t, col, cover(sd), np.clip(cast(t, cover(sd), 1.8, 0.8, 1.4) * 1.4, 0, 1)


OPEN_BLUE = 2.1  # the open tab's slate, its chroma raised: half v5's 3.2 (the player, 2026-12-02)


def taper_open():
    """The open tab: the taper, its slate's blue raised OPEN_BLUE times (its
    hue kept, only its distance from grey grown): at the slate's own, the open
    one was "quite desaturated" (the player, 2026-12-02); the resting tabs keep
    the slate's own. Its shadow is the taper's."""
    t, col, a, _ = taper()
    t.name = "TaperOpen"
    grey = col.mean(-1, keepdims=True)
    return t, grey + (col - grey) * OPEN_BLUE, a, None


MATERIALS = [taper, taper_open]


def pieces(t, rgb, a, sh):
    """The set's textures: its three pieces, and its shadow's."""
    pre = np.concatenate([rgb * a[..., None], a[..., None]], -1)
    rows = pot(int(np.ceil(pre.shape[0] / K * DENSITY)))
    end = (t.OUT + t.IN) * K
    run = (t.OUT + t.IN + t.P) * K
    right = (t.OUT + t.IN + NP * t.P) * K

    def cut(p, a0, a1):
        return fit(p[:, a0:a1], (int(round((a1 - a0) * DENSITY / K)), rows))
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
        elif path.endswith("ShadowOverlay-Top"):
            img = np.zeros((64, 4, 4))
            img[..., 3] = np.interp((np.arange(64) + 0.5) / 64 * 16.3, *LIP)[:, None] * 255
            _files[path] = img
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

    def text(self, x, y, s, col, size=12, anchor="lm", alpha=1.0):
        im = Image.fromarray(np.clip(self.img, 0, 255).astype(np.uint8))
        layer = Image.new("RGBA", im.size, (0, 0, 0, 0))
        dr = ImageDraw.Draw(layer)
        font = ImageFont.truetype("arial.ttf", int(round(size * PX)))
        sx, sy = self.px(x, y)
        a = int(255 * alpha)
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
    lua.execute("""WC = { Conversations = { list = { "", "l1", "l2", "r1", "r2", "quick" } } }""")
    with open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "ConvLooks.lua"), encoding="utf-8") as f:
        lua.execute(f.read())
    return lua


def window_top(lua, open_="l2", hover="r1", down=False, g6=False):
    """The window's top with the strip: Chat chosen, the conversation `open_`
    open, `hover` under the mouse (held when `down`); g6: the trial below
    (g6_well), the open tab drawn by the well's border and floor."""
    C = lua.globals().WC.ConvLooks
    H = float(C.HEIGHT)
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
    if not g6:
        sh.draw(tga(os.path.join(ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga")), x0 + FLOOR, top + FLOOR,
                x1 - FLOOR, top + 200, tile=True)
        chat(sh, x0, top)
        lip = np.zeros((64, 4, 4))
        lip[..., 3] = np.interp((np.arange(64) + 0.5) / 64 * 24, *LIP)[:, None] * 255
        sh.draw(lip, x0 + INSET, top + INSET, x1 - 40, top + INSET + 24)
        sh.nine("Inset", x0, top, x1, top + 200, INSET, INSET)
    # the strip, as ConvList.lua paints it
    Ws = W - 2 * (RIM + GAP)
    lay = C.Lay(Ws, H, open_, hover, down)
    art = ART
    opened = lay.rows[open_]
    for d in sorted(list(lay.pieces.values()), key=lambda d: (LAYERS.index(d.layer), d.sub or 0)):
        x, y = x0 + d.x, WELL_TOP + d.y
        if d.after:
            x = prev  # anchored to the piece before it, as ConvList.lua does
        else:
            # g6: the open tab's own pieces (each three starts OUT left of its cell) are the well's
            skip = g6 and abs(d.x - (opened.x - SETS["Taper"]["OUT"])) < 1e-6
        prev = x + d.w
        if skip:
            continue
        coord = tuple(d.coord.values()) if d.coord else (0, 0, 0, 1, 1, 0, 1, 1)
        rgb = tuple(d.rgb.values()) if d.rgb else (1, 1, 1)
        sh.draw(texture(d.tex, art), x, y, x + d.w, y + d.h, coord=coord, wrap=bool(d.wrapH), rgb=rgb,
                alpha=d.alpha if d.alpha is not None else 1, add=bool(d.add))
    if g6:
        g6_well(sh, x0, x1, top, x0 + opened.x, opened.w)
        chat(sh, x0, top)
    for i, cap in enumerate(lay.caps.values()):
        c = list(cap.values())
        sh.glyph(x0 + c[0] + c[2] / 2, WELL_TOP + c[1] + c[3] / 2, "◀" if i == 0 else "▶", 1)
    for key, label, chord in CONV:
        r = lay.rows[key]
        y = WELL_TOP + r.h / 2 + r.dy
        on, hov = key == open_, key == hover
        a = r.alpha or 1
        sh.text(x0 + r.x + r.name, y, label, NAME_LIT if on else NAME_HL if hov else NAME, alpha=a)
        for j, g in enumerate(chord.split()):
            n = len(chord.split())
            sh.glyph(x0 + r.x + r.chord + (j - (n - 1) / 2) * 16, y, g, (1 if on else 0.6) * a)
    return np.clip(sh.img, 0, 255).astype(np.uint8)


def chat(sh, x0, top):
    """The chat's first lines."""
    for i, line in enumerate(CHAT):
        sh.text(x0 + 14, top + 14 + i * 16, line, (220, 220, 220) if i else (200, 190, 160), size=11)


# --- a trial, drawn here only: the G6 treatment for the conversation tabs ----------
#
# The lead's idea (2026-12-02), shown to the player as composites, no art in the
# addon: the chat well's own border runs up and round the open tab as one
# outline, as the window's rim runs round the chosen main tab (make_tab_art.py's
# joined()): the well and the open tab one cavity, the corners where they meet
# filled by a fillet, its border painted by depth from that one outline with
# the wells' own profile (make_frame_art.py's carve()), so no join can show; the
# open tab's face the chat's floor, one tiling of its slate, its top shadow
# following the outline's top edges; the resting tabs M2's, behind it.

G6_FILLET = 5.0  # make_tab_art.py's FILLET
G6_S = 3  # samples a 4K pixel


def g6_well(sh, x0, x1, top, tx, tw):
    """The chat well and the open tab (x tx to tx + tw, from the strip's top
    down to the well's) as one cavity, painted over sh from the strip's top
    down: its floor's slate, its top shadow, its border."""
    from make_frame_art import carve
    pa = int(np.floor(sh.px(x0 - 1, 0)[0]))
    pb = int(np.ceil(sh.px(x1 + 1, 0)[0]))
    qa = int(np.floor(sh.px(0, WELL_TOP - 2)[1]))
    qb = sh.img.shape[0]
    k = PX * G6_S  # samples a unit
    jj, ii = np.meshgrid(np.arange((pb - pa) * G6_S), np.arange((qb - qa) * G6_S))
    px, py = pa + (jj + 0.5) / G6_S, qa + (ii + 0.5) / G6_S
    x, y = (px - sh.ox) / PX, (py - sh.oy) / PX
    well = rbox(x, y, x0, top, x1, top + 400, 1.2) > 0  # the inset's corners (make_frame_art.py's inset())
    # the open tab's outline: M2's tapered tab, its sides leaning in over its top 16 units
    yt = y - WELL_TOP
    inset = 4.5 * np.clip(1 - yt / 16, 0, 1)
    u = (np.minimum(x - tx, tx + tw - x) - inset) * np.cos(np.arctan(4.5 / 16))
    tab = np.minimum(u, yt) > 0
    shape = well | (tab & (y < top + 2))
    # the corners where they meet filled by a fillet (a closing by G6_FILLET)
    grown = ndimage.distance_transform_edt(~shape) / k <= G6_FILLET
    shape = shape | (ndimage.distance_transform_edt(grown) / k > G6_FILLET) & (y > WELL_TOP + 2)
    d = ndimage.distance_transform_edt(shape) / k  # units into the cavity from its outline
    # the floor: the chat's slate, one tiling over the well and the tab, from FLOOR in
    src = tga(os.path.join(ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga"))[..., :3]
    fx, fy = sh.px(x0 + FLOOR, top + FLOOR)
    floor = src[np.floor(py - fy).astype(int) % src.shape[0], np.floor(px - fx).astype(int) % src.shape[1]]
    # its top shadow: from the outline's edges that face down (the well's top,
    # the tab's top and shoulders, the fillets), as the chat's lip falls from its top
    edge = shape & ~np.roll(shape, 1, axis=0)
    dt = ndimage.distance_transform_edt(~edge) / k
    floor = floor * (1 - np.interp(dt - INSET, *LIP))[..., None]
    a_floor = np.clip((d - FLOOR) * k + 0.5, 0, 1)
    border = carve(np.where(shape, d, -1), k)
    pre = np.concatenate([floor * a_floor[..., None], a_floor[..., None]], -1)
    pre = border + pre * (1 - border[..., 3:])
    # down to the screen's pixels, over what is there
    h, w = qb - qa, pb - pa
    pre = pre.reshape(h, G6_S, w, G6_S, 4).mean(axis=(1, 3))
    dst = sh.img[qa:qb, pa:pb]
    sh.img[qa:qb, pa:pb] = pre[..., :3] + dst * (1 - pre[..., 3:])


LAYERS = ["BACKGROUND", "BORDER", "ARTWORK", "OVERLAY"]
ART = {}


def check(art):
    ART.update(art)
    lua = lua_looks()
    C = lua.globals().WC.ConvLooks
    folder = os.path.join(ROOT, "target", "convtabs")
    os.makedirs(folder, exist_ok=True)
    out = []
    tops = []
    for name, g6 in (("M2", False), ("G6", True)):
        img = window_top(lua, g6=g6)
        held = window_top(lua, down=True, g6=g6)
        tops.append(img)
        # the strip at 3x round the open tab and its joins; at 2x the hovered one, held
        s0, s1 = int((ABOVE + WELL_TOP - 10) * PX), int((ABOVE + WELL_TOP + C.HEIGHT + 14) * PX)
        zoom = Image.fromarray(img[s0:s1, int(190 * PX):int(420 * PX)])
        zoom = zoom.resize((zoom.width * 3, zoom.height * 3), Image.NEAREST)
        heldz = Image.fromarray(held[s0:s1, int(300 * PX):int(560 * PX)])
        heldz = heldz.resize((heldz.width * 2, heldz.height * 2), Image.NEAREST)
        sheet = Image.new("RGB", (max(img.shape[1], zoom.width + heldz.width + 12), img.shape[0] + zoom.height + 12),
                          (52, 50, 46))
        sheet.paste(Image.fromarray(img), (0, 0))
        sheet.paste(zoom, (0, img.shape[0] + 12))
        sheet.paste(heldz, (zoom.width + 12, img.shape[0] + 12))
        path = os.path.join(folder, "%s.png" % name)
        sheet.save(path)
        out.append(path)
    # the two tops one over the other, at true size
    both = np.concatenate([tops[0], np.full((12,) + tops[0].shape[1:], 52, np.uint8), tops[1]])
    path = os.path.join(folder, "M2-G6.png")
    Image.fromarray(both).save(path)
    return ", ".join(out + [path])


def main():
    art = render()
    # every file this run does not write: earlier versions, sets no longer drawn
    # (this version's own are rewritten in place while it is drawn)
    keep = {"ConvTab-%s-%d.tga" % (stem, VERSION) for stem in art}
    artout.clear(OUT, *[os.path.basename(p) for p in glob.glob(os.path.join(OUT, "ConvTab-*.tga"))
                        if os.path.basename(p) not in keep])
    for stem, img in art.items():
        write_tga(os.path.join(OUT, "ConvTab-%s-%d.tga" % (stem, VERSION)), np.clip(img, 0, 255))
    print(len(art), "textures;", check(art))


if __name__ == "__main__":
    main()
