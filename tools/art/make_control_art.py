"""The settings page's controls in the chat's language (tools/art/make_scrollbar_art.py,
whose helpers this uses): the same carved groove, bark borders, fleur-de-lis
arrows and heartwood thumb, so a slider and a choice are visibly of one
family with the scroll bar.

    python -I tools/guard.py tools/art/make_control_art.py   writes addon/WowCompanion/Art/Control-*-<VERSION>.tga

Pieces (UI units, U texture px each, as the scroll bar's):
  Slide-<Left|Right>-<state> 32x32  the scroll bar's arrow caps turned on their
                                    side: the slider's ends
  Slide-Mid 32 wide x 8 tall turned: 8x32, stretched sideways between them
  Slide-Thumb 48x32                 the heartwood thumb lying down
  Choice-<Left|Right>-<state> 40x32 the arrows joined to a slot as wide as the
                                    value's line, as the slider's to its groove
  Choice-<Left|Right>-Closed 16x32  the slot's plain round ends (a key row)
  Choice-Mid 8x32                   that slot, stretched between them
  Choice-<Left|Right>-Closed-Highlight 20x32, Choice-Mid-Highlight 8x32
                                    the key slot's glow, drawn for ADD as the
                                    arrows' is, from its rim: made on the slot
                                    joined up and cut back to its pieces, the
                                    ends' 4 wider, reaching past the slot

Turned pieces are transposed, never rotated: a transpose keeps the light
from the top left. The game keeps a texture for the session under its path,
so a change bumps VERSION (and Style.lua's CONTROL_VERSION); older files are
deleted.
"""
import os
import sys

import numpy as np
from scipy import ndimage

_ART = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, _ART)
import artout  # noqa: E402
import make_scrollbar_art as sb  # noqa: E402

VERSION = 3
OUT = sb.CORE_OUT


def T(img):
    return np.ascontiguousarray(img.transpose(1, 0, 2))


def choice_set():
    """A choice's arrows joined to its slot, as the slider's are to its groove:
    the scroll bar's caps drawn round a groove as wide as the slot (20 units,
    its borders at 5.1 and 26.9), the round end lower so it clears the fleur;
    40 tall, turned to 40 x 32. Returns the caps by state and the slot's Mid."""
    slot = sb.Groove(10)
    out = {"Mid": T(slot.middle())}
    for down, d in ((False, "Left"), (True, "Right")):
        for state, img in slot.caps(CAP, down, 32, 32 - slot.arc + 1.5).items():
            out[d + "-" + state] = T(img)
        out[d + "-Closed"] = T(slot.end(SLOT_END, down, SLOT_END - 4).final())

    # the key slot's glow: on the slot joined (an end, mids, an end), so the
    # halo runs on unbroken across the joins, then cut back to its pieces
    left, mid, right = out["Left-Closed"], out["Mid"], out["Right-Closed"]
    runs = 9
    whole = np.concatenate([left] + [mid] * runs + [right], axis=1)
    # from the bark rim alone, as the arrows' from the fleur: the slot's
    # outline less its inside
    rim = whole.copy()
    a = whole[..., 3]
    rim[..., 3] = np.clip(a - ndimage.minimum_filter(a, size=int(sb.U * sb.BORDER_HW * 4) | 1), 0, 255)
    # room beyond each end for the halo to fade (GLOW_ROOM units), so an
    # end's glow is wider than the end and reaches past it
    room = GLOW_ROOM * sb.U
    rim = np.pad(rim, ((0, 0), (room, room), (0, 0)))
    lit = sb.glow(rim)
    lw, mw = left.shape[1], mid.shape[1]
    out["Left-Closed-Highlight"] = lit[:, :room + lw]
    middle = room + lw + mw * (runs // 2)
    out["Mid-Highlight"] = lit[:, middle:middle + mw]
    out["Right-Closed-Highlight"] = lit[:, -(right.shape[1] + room):]
    return out


CAP = 40  # a choice cap's length in units
SLOT_END = 16  # a closed end's
GLOW_ROOM = 4  # a closed end's glow reaches this far past it (Choice-*-Closed-Highlight are 20x32)


def write_controls(scroll):
    out = {}
    for src, dst in (("Up", "Left"), ("Down", "Right")):
        for state in ("Normal", "Disabled", "Pushed", "Highlight"):
            out["Slide-%s-%s" % (dst, state)] = T(scroll["Scroll-%s-%s" % (src, state)])
    out["Slide-Mid"] = T(scroll["Scroll-Mid"])
    c = sb.ucanvas(32, 48)
    sb.flat_grain(c)
    sb.heart_thumb(c)
    out["Slide-Thumb"] = T(c.final())
    for k, v in choice_set().items():
        out["Choice-" + k] = v
    artout.clear(OUT, "Control-*.tga")
    for stem, rgba in out.items():
        sb.write_tga(os.path.join(OUT, "Control-%s-%d.tga" % (stem, VERSION)), np.clip(rgba, 0, 255))
    print(len(out), "textures")


if __name__ == "__main__":
    write_controls(sb.render_set())
