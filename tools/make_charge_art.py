"""The gem a held row is charged into (the player, 2026-12-06, of the word Release on the row: "that's
a dumb release cue. It should not use words... It should have some artistic visual signifier").

    python tools/make_charge_art.py     writes addon/WowCompanion/Art/ChargeSocket-<v>.tga,
                                        ChargeGem-<v>.tga and ChargeHalo-<v>.tga

A press that must be held shows on its row (Style.Charge): warm light spreads along it from the
left. Where that light is headed, centred on the row's right edge, stands a small upright lozenge:
- Socket: while the key is held, its empty setting alone, a dull bronze outline: where the light
  will arrive;
- Gem: held its time, the gem itself, four facets lit from the upper left (the navigation
  arrowhead's gold, paler: never a saturated yellow), a pale core, a dark edge;
- Halo: the gem's light on the stone round it (ADD), reaching the row's two lines.
Still once lit: no pulse, no sparkle, nothing at rest. Each texture is FRAME pixels square for a
frame SIDE units square on the row (the gem 10 by 14 of them, the same on every row height).

The game keeps a texture for the session under its path, so a change bumps VERSION.
"""
import os
import struct
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
import artout  # noqa: E402

VERSION = 1
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "addon", "WowCompanion", "Art")
FRAME, SIDE, SS = 64, 28.0, 4   # a texture's pixels, the units it covers (Style.Charge's), supersampling
HALF_W, HALF_H = 5.0, 7.0       # the lozenge's half width and half height, units
EDGE = np.array([0.12, 0.09, 0.06])
BRONZE = np.array([0.78, 0.66, 0.45])
# the facets: upper left (to the light), upper right, lower left, lower right
FACETS = (np.array([1.00, 0.95, 0.80]), np.array([0.93, 0.80, 0.46]), np.array([0.78, 0.62, 0.30]), np.array([0.50, 0.36, 0.16]))
CORE = np.array([1.0, 0.98, 0.90])
GLOW = np.array([1.0, 0.82, 0.48])


def canvas():
    n = FRAME * SS
    yy, xx = (np.mgrid[0:n, 0:n] + 0.5) / n
    return (xx - 0.5) * SIDE, (yy - 0.5) * SIDE   # units from the middle, y down


def lozenge(x, y):
    """Signed distance (units, negative inside) to the lozenge's edge."""
    k = HALF_W * HALF_H / np.hypot(HALF_W, HALF_H)
    return (np.abs(x) / HALF_W + np.abs(y) / HALF_H - 1) * k


def cover(d):
    """How much of a sample a shape of signed distance d (units) covers, an edge a sample wide."""
    w = SIDE / (FRAME * SS)
    return np.clip(0.5 - d / w, 0, 1)


def finish(rgb, a):
    img = np.dstack([rgb * a[..., None], a]).reshape(FRAME, SS, FRAME, SS, 4).mean(axis=(1, 3))
    alpha = img[..., 3:]
    colour = np.where(alpha > 1e-4, img[..., :3] / np.maximum(alpha, 1e-4), 0)
    return (np.dstack([np.clip(colour, 0, 1), np.clip(alpha, 0, 1)]) * 255 + 0.5).astype(np.uint8)


def socket():
    x, y = canvas()
    d = lozenge(x, y)
    ring = cover(np.abs(d + 0.5) - 0.5)   # a unit wide, inside the edge
    return finish(np.broadcast_to(BRONZE, x.shape + (3,)).copy(), ring * 0.7)


def gem():
    x, y = canvas()
    d = lozenge(x, y)
    rgb = np.zeros(x.shape + (3,))
    for colour, where in zip(FACETS, ((x < 0) & (y < 0), (x >= 0) & (y < 0), (x < 0) & (y >= 0), (x >= 0) & (y >= 0))):
        rgb[where] = colour
    # the facets' ridges catch the light a little; the core pale, toward the light
    ridge = np.clip(1 - np.minimum(np.abs(x), np.abs(y)) / 0.45, 0, 1)[..., None] * 0.18
    rgb = rgb + (CORE - rgb) * ridge
    core = np.exp(-((x + 0.9) ** 2 + (y + 1.6) ** 2) / 3.2)[..., None] * 0.75
    rgb = rgb + (CORE - rgb) * core
    # a dark edge, half a unit
    edge = np.clip(1 - (-d) / 0.5, 0, 1)[..., None] * 0.75
    rgb = rgb + (EDGE - rgb) * edge
    return finish(rgb, cover(d))


def halo():
    x, y = canvas()
    r = np.hypot(x / 1.0, y / 1.15)   # a little taller than wide, as the gem is
    a = 0.55 * np.exp(-(r / 5.2) ** 1.5)
    a = a * np.clip((SIDE / 2 - np.hypot(x, y)) / 3.0, 0, 1)   # gone inside the frame
    return finish(np.broadcast_to(GLOW, x.shape + (3,)).copy(), a)


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    with open(path, "wb") as f:
        f.write(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20))
        f.write(np.ascontiguousarray(rgba[..., [2, 1, 0, 3]]).tobytes())


def main():
    os.makedirs(OUT, exist_ok=True)
    artout.clear(OUT, "Charge*-*.tga")
    for name, fn in (("Socket", socket), ("Gem", gem), ("Halo", halo)):
        write_tga(os.path.join(OUT, "Charge%s-%d.tga" % (name, VERSION)), fn())
    print("ChargeSocket/Gem/Halo-%d.tga, %d px for %d units" % (VERSION, FRAME, SIDE))


if __name__ == "__main__":
    main()
