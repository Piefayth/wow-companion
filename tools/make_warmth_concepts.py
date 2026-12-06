"""Warmth concepts, for the player's eye (a trial tool: removed once a concept is picked, docs/looks.md).

The player, of warmth round 1: "not exactly what I envision, especially not the words; ... some UX that
makes the heat map easy to use from the arrow". So no words or numbers on the indicator: each concept
answers, at a glance while walking, where to go next, am I getting closer, is this spot done, and is
this ground unknown. Round 1 had five concepts (Radar, Pulse, Sectors, Ribbon, Ground); a critic (Fable)
found none answering all four, and every one asking "no warmth" to mean cold, checked and unknown at
once. Round 2: four concepts, each in five states (far, approaching, on the warm spot, the spot checked
and empty, unlooked ground), where cold, done and unknown are three shapes, never three greys:
  cold     slate, short or thin
  unknown  hollow: a bronze outline with no fill (on a dark play field a dark fill vanishes)
  done     a closed ring with a notch cut through it: the spot checked this visit, the creature not there
  closer   shown by geometry, never by hue alone

  Crown    a ring of twelve bars round the needle, each as long and as warm as the warmest ground that
           way (cold a short slate tick, warm a tall gold bar), unknown ways hollow, ways already swept
           notched; the needle at the tallest bar not notched, hollow itself when only unknown is left
  Crumbs   three or four large chevrons from the needle toward the warm spot, fewer as it nears; filled
           gold over warm ground, thin slate over cold, hollow over unknown
  Radar    the heat field round the player in a disc (heading up), warm patches as blobs, unknown ground
           in bold hatching, the done mark where a spot was checked
  Ground   a pool of light under the player as warm as where they stand; unknown hatched; done the mark

    python tools/make_warmth_concepts.py      writes the sheet (SHEET; never shipped)
"""
import math
import os
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
import make_arrow_art as art  # noqa: E402

SHEET = os.environ.get("WARMTH_SHEET") or os.path.join(tempfile.gettempdir(), "warmth-concepts.png")
COLD = np.array([0.42, 0.52, 0.62])
NEUTRAL = np.array([0.50, 0.50, 0.48])
WARM = np.array([0.84, 0.58, 0.30])
HOT = np.array([0.98, 0.82, 0.50])
GREY = np.array([0.45, 0.45, 0.45])
UNLOOKED = np.array([0.30, 0.31, 0.33])


def ramp(w):
    """A warmth 0..1 as a colour: cold slate blue, neutral, amber, hot gold."""
    w = float(np.clip(w, 0, 1))
    stops = [(0, COLD), (0.35, NEUTRAL), (0.7, WARM), (1, HOT)]
    for (a, ca), (b, cb) in zip(stops, stops[1:]):
        if w <= b:
            t = (w - a) / (b - a)
            return ca * (1 - t) + cb * t
    return HOT


# the five states: where the warm spot is from the player (yards ahead, to the right), how warm the
# ground under the player is, whether the warm spot was checked empty, whether the ground round is unlooked
STATES = [
    ("far", dict(spot=(55, 22), here=0.15, checked=False, unlooked=False)),
    ("approaching", dict(spot=(22, 8), here=0.45, checked=False, unlooked=False)),
    ("on the warm spot", dict(spot=(0, 0), here=0.95, checked=False, unlooked=False)),
    ("checked, empty", dict(spot=(0, 0), here=0.95, checked=True, unlooked=False, next=(40, -30))),
    ("unlooked ground", dict(spot=(30, -18), here=None, checked=False, unlooked=True)),
]
REACH = 60.0  # yards the local field shows round the player


def field(st, ahead, right):
    """Warmth at points (yards ahead, to the right) for a state; nan where unlooked."""
    spots = []
    if not st["checked"]:
        spots.append((st["spot"], 1.0, 9.0))
    if st.get("next"):
        spots.append((st["next"], 0.8, 9.0))
    spots += [((-35, 30), 0.35, 12.0), ((45, -40), 0.25, 14.0)]
    w = np.full(ahead.shape, 0.05)
    for (a, r), peak, s in spots:
        w = np.maximum(w, peak * np.exp(-((ahead - a) ** 2 + (right - r) ** 2) / (2 * s * s)))
    if st["checked"]:
        # the checked spot: looked at, and empty now (grey, not cold)
        d = np.hypot(ahead - st["spot"][0], right - st["spot"][1])
        w = np.where(d < 10, np.nan * 0 - 1, w)
    if st["unlooked"]:
        w = np.where(right < -5, np.nan, w)
    return w


def target(st):
    return st.get("next") if st["checked"] else st["spot"]


def colour_of(w):
    out = np.zeros(w.shape + (3,))
    look = np.isfinite(w) & (w >= 0)
    for i in range(3):
        stops = [(0, COLD[i]), (0.35, NEUTRAL[i]), (0.7, WARM[i]), (1, HOT[i])]
        out[..., i] = np.interp(np.clip(np.nan_to_num(w), 0, 1), [s[0] for s in stops], [s[1] for s in stops])
    out[~np.isfinite(w)] = UNLOOKED
    out[np.isfinite(w) & (w < 0)] = GREY
    return out


def arrow_img(size, turn, alpha=1.0, grey=False):
    """The needle (round 2's Polished, standing in until the arrow is picked) turned clockwise by turn radians."""
    from PIL import Image, ImageEnhance
    im = Image.fromarray(art.needle3d("Polished", -turn, size), "RGBA")
    if grey:
        im = ImageEnhance.Color(im).enhance(0)
    if alpha < 1:
        a = np.array(im)
        a[..., 3] = (a[..., 3] * alpha).astype(np.uint8)
        im = Image.fromarray(a, "RGBA")
    return im


def heading_to(spot):
    a, r = spot
    return math.atan2(r, a)  # clockwise from ahead: a spot to the right turns the needle that way


def disc(size, st):
    """Radar: the field round the player in a disc, heading up, rimmed in bronze."""
    from PIL import Image
    n = size * 3
    yy, xx = (np.mgrid[0:n, 0:n] + 0.5) / n * 2 - 1
    ahead, right = -yy * REACH, xx * REACH
    w = field(st, ahead, right)
    rgb = colour_of(w)
    r = np.hypot(xx, yy)
    a = np.clip((1 - r) * n / 3, 0, 1) * (0.35 + 0.6 * np.clip(np.nan_to_num(w, nan=0.5), 0, 1))  # cold ground faint, warm strong
    hatch = (~np.isfinite(w)) & (((xx + yy) * 7) % 2 < 0.7)
    rgb[hatch] = np.array([0.72, 0.62, 0.43])  # bold bronze hatching: unknown
    rim = (np.abs(r - 0.97) < 0.035)
    rgb[rim] = art.BRONZE
    rgba = np.dstack([rgb, a])
    im = Image.fromarray((np.clip(rgba, 0, 1) * 255).astype(np.uint8), "RGBA").resize((size, size), Image.LANCZOS)
    return im


def done_mark(d, cx, cy, r, colour=(170, 160, 140, 255)):
    """A closed ring with a notch cut through it: checked, and the creature not there."""
    d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=colour, width=3)
    d.line([(cx - r * 0.75, cy + r * 0.75), (cx + r * 0.75, cy - r * 0.75)], fill=colour, width=3)


def bar(d, cx, cy, ang, r0, r1, half, fill=None, outline=None):
    """An annular sector from r0 to r1 yards-free pixels round cx, cy, ang (radians clockwise from up), half
    its angular half-width."""
    pts = []
    for k in range(7):
        t = ang - half + 2 * half * k / 6
        pts.append((cx + r0 * math.sin(t), cy - r0 * math.cos(t)))
    for k in range(7):
        t = ang + half - 2 * half * k / 6
        pts.append((cx + r1 * math.sin(t), cy - r1 * math.cos(t)))
    d.polygon(pts, fill=fill, outline=outline)


def ray_warmth(st, ang):
    """The warmest ground that way, from past the ground underfoot (15 yd) to REACH; None when all unknown."""
    ray = np.linspace(15, REACH, 12)
    ws = field(st, np.cos(ang) * ray, np.sin(ang) * ray)
    known = ws[np.isfinite(ws)]
    if not len(known):
        return None
    return float(known.max())


def draw_state(img, cx, cy, concept, st):
    from PIL import Image, ImageDraw
    d = ImageDraw.Draw(img, "RGBA")
    tgt = target(st)
    head = heading_to(tgt) if tgt and tgt != (0, 0) else None
    here = st["here"]
    if concept == "Radar":
        img.paste(disc(110, st), (cx - 55, cy - 55), disc(110, st))
        if st["checked"]:
            done_mark(d, cx, cy, 9)
        if head is not None:
            a = arrow_img(40, head)
            img.paste(a, (cx - 20, cy - 20), a)
        else:
            d.ellipse([cx - 7, cy - 7, cx + 7, cy + 7], outline=(255, 230, 170, 255), width=2)
    elif concept == "Crown":
        swept = st["checked"]
        best, tallest = None, -1
        for k in range(12):
            ang = k * 2 * math.pi / 12
            w = ray_warmth(st, ang)
            notched = swept and abs(math.atan2(math.sin(ang), math.cos(ang))) < 0.6
            if w is None:
                bar(d, cx, cy, ang, 30, 44, 0.2, outline=(184, 158, 110, 255))
                continue
            length = 4 + 22 * w
            c = tuple(int(v * 255) for v in ramp(w)) + (255,)
            bar(d, cx, cy, ang, 30, 30 + length, 0.2, fill=c)
            if notched:
                bar(d, cx, cy, ang, 29, 31 + length, 0.05, fill=(20, 20, 22, 255))
            elif w > tallest:
                best, tallest = ang, w
        allunknown = all(ray_warmth(st, k * 2 * math.pi / 12) is None for k in range(12))
        if st["here"] is not None and not st["checked"] and st["spot"] == (0, 0):
            d.ellipse([cx - 9, cy - 9, cx + 9, cy + 9], outline=(255, 230, 170, 255), width=3)
        if st["checked"]:
            done_mark(d, cx, cy, 9)
        turn = best if best is not None else 0
        a = arrow_img(40, turn, alpha=0.45 if allunknown else 1)
        img.paste(a, (cx - 20, cy - 20), a)
    elif concept == "Crumbs":
        if st["checked"]:
            done_mark(d, cx, cy + 34, 10)
        if tgt and tgt != (0, 0):
            a0, r0 = tgt
            dist = math.hypot(a0, r0)
            n = max(1, min(4, int(math.ceil(dist / 15))))
            ux, uy = r0 / dist, -a0 / dist
            for k in range(n):
                t = 0.35 + 0.2 * k
                px, py = cx + ux * 60 * t, cy + uy * 60 * t
                w = field(st, np.array([a0 * t]), np.array([r0 * t]))[0]
                angle = math.atan2(ux, -uy)
                tip = (px + 9 * math.sin(angle), py - 9 * math.cos(angle))
                l = (px + 9 * math.sin(angle - 2.4), py - 9 * math.cos(angle - 2.4))
                r = (px + 9 * math.sin(angle + 2.4), py - 9 * math.cos(angle + 2.4))
                m = (px + 3 * math.sin(angle + math.pi), py - 3 * math.cos(angle + math.pi))
                if not np.isfinite(w):
                    d.line([l, tip, r], fill=(184, 158, 110, 255), width=2)
                elif w >= 0.5:
                    d.polygon([l, tip, r, m], fill=tuple(int(v * 255) for v in ramp(w)) + (255,))
                else:
                    d.line([l, tip, r], fill=tuple(int(v * 255) for v in COLD) + (255,), width=3)
        elif not st["checked"]:
            d.ellipse([cx - 12, cy + 22, cx + 12, cy + 46], outline=(255, 230, 170, 255), width=3)
        a = arrow_img(40, head if head is not None else 0)
        img.paste(a, (cx - 20, cy - 20), a)
    elif concept == "Pulse":
        w = 0.0 if here is None else (0.25 if st["checked"] else min(1, here + 0.25))
        rings = 0 if here is None or st["checked"] else 1 + int(w * 3)
        for k in range(rings):
            rr = 22 + k * 9
            c = tuple(int(v * 255) for v in ramp(w)) + (int(160 / (k + 1)),)
            d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=c, width=2)
        a = arrow_img(48, head if head is not None else 0, alpha=0.5 if here is None else 1, grey=here is None or st["checked"])
        img.paste(a, (cx - 24, cy - 24), a)
    elif concept == "Sectors":
        for k in range(16):
            ang = k * 2 * math.pi / 16
            ray = np.linspace(8, REACH, 12)
            ws = field(st, np.cos(ang) * ray, np.sin(ang) * ray)  # the warmest ground that way, within REACH
            w = np.nan if np.isnan(ws).all() else np.nanmax(ws)
            c = colour_of(np.array([w]))[0]
            start = math.degrees(ang) - 90 - 10
            hatch = not np.isfinite(w)
            col = tuple(int(v * 255) for v in c) + (120 if hatch else 230,)
            d.arc([cx - 46, cy - 46, cx + 46, cy + 46], start, start + 20, fill=col, width=10)
        a = arrow_img(48, head if head is not None else 0)
        img.paste(a, (cx - 24, cy - 24), a)
        if head is None:
            d.ellipse([cx - 8, cy - 8, cx + 8, cy + 8], outline=(255, 230, 170, 255), width=2)
    elif concept == "Ribbon":
        if tgt and tgt != (0, 0):
            a0, r0 = tgt
            for k in range(1, 7):
                t = k / 7.0
                ah, rt = a0 * t, r0 * t
                w = field(st, np.array([ah]), np.array([rt]))[0]
                c = colour_of(np.array([w]))[0]
                scale = 55.0 / max(math.hypot(a0, r0), 1)
                px, py = cx + rt * scale * 0.9, cy - ah * scale * 0.9
                rad = 3 + 2 * t
                d.ellipse([px - rad, py - rad, px + rad, py + rad], fill=tuple(int(v * 255) for v in c) + (230,))
        a = arrow_img(44, head if head is not None else 0, grey=here is None)
        img.paste(a, (cx - 22, cy - 22), a)
        if head is None:
            d.ellipse([cx - 10, cy - 10, cx + 10, cy + 10], outline=(255, 230, 170, 255), width=2)
    elif concept == "Ground":
        w = here
        n = 3
        W_, H_ = 120, 44
        yy, xx = (np.mgrid[0:H_ * n, 0:W_ * n] + 0.5)
        ex = (xx / n - W_ / 2) / (W_ / 2)
        ey = (yy / n - H_ / 2) / (H_ / 2)
        r = np.hypot(ex, ey)
        alpha = np.clip(1 - r, 0, 1) ** 0.8 * 0.85
        if w is None:
            rgb = np.broadcast_to(UNLOOKED * 1.3, r.shape + (3,)).copy()
            alpha *= (((xx / n + yy / n) / 6) % 2 < 1) * 0.8 + 0.2
        elif st["checked"]:
            rgb = np.broadcast_to(UNLOOKED, r.shape + (3,)).copy()
            alpha *= 0.4
        else:
            rgb = np.broadcast_to(ramp(w), r.shape + (3,)).copy()
        pool = Image.fromarray((np.dstack([rgb, alpha]) * 255).astype(np.uint8), "RGBA").resize((W_, H_), Image.LANCZOS)
        img.paste(pool, (cx - W_ // 2, cy + 6), pool)
        if st["checked"]:
            done_mark(d, cx, cy + 28, 10)
        a = arrow_img(46, head if head is not None else 0)
        img.paste(a, (cx - 23, cy - 30), a)


def main():
    from PIL import Image, ImageDraw, ImageFont
    slate = Image.open(os.path.join(art.ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga")).convert("RGB")
    concepts = ["Crown", "Crumbs", "Radar", "Ground"]
    cw, ch = 190, 170
    W, H = 150 + cw * len(STATES), 90 + ch * len(concepts)
    img = Image.new("RGB", (W, H))
    for ty in range(0, H, slate.height):
        for tx in range(0, W, slate.width):
            img.paste(slate, (tx, ty))
    d = ImageDraw.Draw(img)
    try:
        f, big = ImageFont.truetype("georgia.ttf", 15), ImageFont.truetype("georgiab.ttf", 17)
    except OSError:
        f = big = ImageFont.load_default()
    d.text((16, 14), "Warmth concepts, round 2: no words; done is the notched ring, unknown is hollow or hatched",
           fill=(237, 217, 173), font=big)
    for c, (name, _) in enumerate(STATES):
        d.text((150 + c * cw + 20, 52), name, fill=(237, 217, 173), font=f)
    for r, concept in enumerate(concepts):
        d.text((16, 90 + r * ch + ch // 2 - 10), concept, fill=(255, 209, 0), font=big)
        for c, (_, st) in enumerate(STATES):
            draw_state(img, 150 + c * cw + cw // 2, 90 + r * ch + ch // 2, concept, st)
    img.save(SHEET)
    print(SHEET)


if __name__ == "__main__":
    main()
