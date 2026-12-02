"""The conversation tabs (docs/looks.md, conversation tabs round 5): no rim of
any kind round a tab, each tab one texture (the game slices it by
SetTextureSliceMargins, so no two pieces meet), light and shade on the
window's own stone rather than stone of their own (so no stone is tiled
twice beside itself).

    python tools/make_convtab_art.py   writes addon/WowCompanion_Agent/Art/ConvTab-<name>-<v>.tga
                                       and target/convtabs.png (each look's strip on the
                                       window's slate at 4K's 2.7 px a unit)

- Slab: a tab's shape, white, its top corners round, its foot square; its
  alpha strongest along the top and fading down it, so the light falls from
  above with no line drawn. The look tints it and picks its blend.
- Shadow: the slab's shape blurred, black, for what a raised tab casts.
- Pool: a soft round light, stretched to the name it lies behind.

ConvLooks.lua's SLICE holds each texture's margins in texels; the game keeps a
texture for the session under its path, so a change bumps VERSION (and
ConvLooks.lua's ART).
"""
import os

import numpy as np
from PIL import Image
from scipy import ndimage

import artout
from make_scrollbar_art import write_tga

VERSION = 2
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Art")
SLATE = os.path.join(ROOT, "addon", "WowCompanion", "Art", "Slate-6.tga")
SS = 4  # supersampling
N = 32  # every texture's side, texels: a texel a UI unit (the game draws a slice margin's texels as units)
CORNER = 4  # the slab's top corners' radius, texels (ConvLooks.lua's SLICE: its margins)
SHADOW_PAD, SHADOW_BLUR = 6, 2.0  # the shadow's room round the slab and its softness, texels


def slab_alpha(w, h, corner):
    """1 inside a w x h shape with round top corners, antialiased."""
    ys, xs = np.mgrid[0:h * SS, 0:w * SS]
    x, y, r = (xs + 0.5) / SS, (ys + 0.5) / SS, corner
    cx = np.clip(x, r, w - r)
    inside = (y >= r) | ((x - cx) ** 2 + (y - r) ** 2 <= r * r)
    return inside.reshape(h, SS, w, SS).mean(axis=(1, 3))


def slab():
    a = slab_alpha(N, N, CORNER)
    y = (np.arange(N) + 0.5) / N
    light = 0.55 + 0.45 * np.exp(-y * 4)  # strongest at the top, no edge line
    rgba = np.zeros((N, N, 4))
    rgba[..., :3] = 255
    rgba[..., 3] = 255 * a * light[:, None]
    return rgba


def shadow():
    inner = N - 2 * SHADOW_PAD
    a = np.zeros((N, N))
    a[SHADOW_PAD:, SHADOW_PAD:N - SHADOW_PAD] = slab_alpha(inner, N - SHADOW_PAD, CORNER)
    a = ndimage.gaussian_filter(a, SHADOW_BLUR)
    rgba = np.zeros((N, N, 4))
    rgba[..., 3] = 255 * np.clip(a / a.max(), 0, 1)
    return rgba


def pool():
    ys, xs = np.mgrid[0:N, 0:N]
    d = np.hypot((xs + 0.5) / N * 2 - 1, (ys + 0.5) / N * 2 - 1)
    a = np.clip(1 - d, 0, 1) ** 2
    rgba = np.zeros((N, N, 4))
    rgba[..., :3] = 255
    rgba[..., 3] = 255 * a
    return rgba


ART = {"Slab": slab, "Shadow": shadow, "Pool": pool}


# --- the check: each look's strip as ConvLooks.lua lays it, on the slate -------
PX = 2.7  # 4K pixels a unit
LOOKS = {  # name: (open, resting, hover) as (texture, tint rgb, alpha, blend, top, lift)
    "J1 Light and shade": [("Slab", (1, 1, 1), 0.16, "add", 0), ("Slab", (0, 0, 0), 0.45, "blend", 5)],
    "J2 Raised": [("Slab", (1, 1, 1), 0.20, "add", 0), ("Slab", (0, 0, 0), 0.35, "blend", 8)],
    "J4 Pool": [("Pool", (1, 0.92, 0.75), 0.35, "add", 0), None],
}


def check(art):
    slate = np.asarray(Image.open(SLATE).convert("RGB"), float)
    W, H, n = 520, 28, 6
    w = int(W * PX)
    rows = []
    for name, (op, rest) in LOOKS.items():
        h = int((H + 30) * PX)
        bg = np.tile(slate, (h // slate.shape[0] + 1, w // slate.shape[1] + 1, 1))[:h, :w] * 0.72
        well = int(H * PX)
        bg[well:] = np.tile(slate, (h // slate.shape[0] + 1, w // slate.shape[1] + 1, 1))[:h - well, :w]
        cw = (W - 56 - (n - 1) * 4) / n
        for i in range(n):
            spec = op if i == 2 else rest
            if not spec:
                continue
            tex, tint, alpha, blend, top = spec
            x0 = int((28 + i * (cw + 4)) * PX)
            x1 = int((28 + i * (cw + 4) + cw) * PX)
            y0 = int(top * PX)
            if name.startswith("J2"):
                sh = slice_draw(art["Shadow"], x1 - x0 + 2 * int(6 * PX), well - y0 + int(3 * PX), 10)
                paste(bg, sh, (0, 0, 0), 0.6 if i == 2 else 0.3, "blend", x0 - int(6 * PX), y0 - int(3 * PX) + (int(2 * PX) if i == 2 else 0))
            if tex == "Pool":
                img = np.asarray(Image.fromarray(art[tex].astype(np.uint8), "RGBA").resize((x1 - x0, well - y0), Image.BILINEAR), float)
            else:
                img = slice_draw(art[tex], x1 - x0, well - y0, 6)
            paste(bg, img, tint, alpha, blend, x0, y0)
        rows.append(np.clip(bg, 0, 255).astype(np.uint8))
    sheet = np.concatenate([np.pad(r, ((6, 6), (0, 0), (0, 0)), constant_values=40) for r in rows])
    path = os.path.join(ROOT, "target", "convtabs.png")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    Image.fromarray(sheet).save(path)
    return path


def slice_draw(img, w, h, m):
    """img drawn w x h px with m-texel margins kept, each texel a unit (PX px),
    the rest stretched (the game's slicing)."""
    def axis(n, size):
        out = np.empty(size)
        e = int(round(m * PX))
        a, b = min(e, size // 2), size - min(e, size // 2)
        out[:a] = (np.arange(a) + 0.5) / PX
        out[b:] = n - m + (np.arange(size - b) + 0.5) / PX
        out[a:b] = m + (np.arange(b - a) + 0.5) / max(b - a, 1) * (n - 2 * m)
        return np.clip(out, 0, n - 1)
    ys, xs = axis(img.shape[0], h), axis(img.shape[1], w)
    return ndimage.map_coordinates(img, [np.repeat(ys, w)[None].repeat(1, 0).reshape(h, w)[..., None].repeat(4, -1),
                                         np.tile(xs, h).reshape(h, w)[..., None].repeat(4, -1),
                                         np.broadcast_to(np.arange(4), (h, w, 4))], order=1)


def paste(bg, img, tint, alpha, blend, x, y):
    h, w = img.shape[:2]
    y0, x0 = max(0, y), max(0, x)
    y1, x1 = min(bg.shape[0], y + h), min(bg.shape[1], x + w)
    part = img[y0 - y:y1 - y, x0 - x:x1 - x]
    a = part[..., 3:] / 255 * alpha
    col = part[..., :3] * np.array(tint)
    if blend == "add":
        bg[y0:y1, x0:x1] += col * a
    else:
        bg[y0:y1, x0:x1] = bg[y0:y1, x0:x1] * (1 - a) + col * a


def main():
    art = {name: make() for name, make in ART.items()}
    artout.clear(OUT, "ConvTab-*.tga")
    for name, img in art.items():
        write_tga(os.path.join(OUT, "ConvTab-%s-%d.tga" % (name, VERSION)), np.clip(img, 0, 255))
    print(len(art), "textures;", check(art))


if __name__ == "__main__":
    main()
