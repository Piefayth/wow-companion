"""1:1 WoW Frame-Tree Compositor -> RGBA Pillow Image.

Renders any live Lua UI tree bound via UIBridge with exact WoW visual semantics:
- Strata ordering: WORLD < BACKGROUND < LOW < MEDIUM < HIGH < DIALOG < FULLSCREEN < FULLSCREEN_DIALOG < TOOLTIP
- Frame ordering within strata: (frameLevel, creationOrder)
- Region ordering within frame: DrawLayer (BACKGROUND < BORDER < ARTWORK < OVERLAY < HIGHLIGHT) -> (drawSubLevel, creationOrder)
- Alpha inheritance (honoring SetIgnoreParentAlpha)
- Nested clipping (ScrollFrame viewports & SetClipsChildren)
- Solid textures, SetGradient (HORIZONTAL/VERTICAL with CreateColor), SetVertexColor tinting
- BLP/TGA textures & CASC atlases, SetTexCoord (4-arg crop/flip/tile & 8-arg rotated),
  SetHorizTile/SetVertTile 1:1 tiling, SetRotation, SetDesaturated/SetDesaturation,
  SetBlendMode("ADD"), MaskTexture alpha masking, optional 9-slice SetTextureSliceMargins
- CreateLine segments, Backdrop frames, StatusBar fills, EditBox text + caret
- FreeType FontString rendering with WoW inline escapes, drop shadows, and outlines
- Floating GameTooltip compositing
"""
from __future__ import annotations

import math
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
from PIL import Image, ImageDraw

from ui_render.bridge import UIBridge
from ui_render.layout import SolvedRect

STRATA_ORDER: Dict[str, int] = {
    "WORLD": 0,
    "BACKGROUND": 1,
    "LOW": 2,
    "MEDIUM": 3,
    "HIGH": 4,
    "DIALOG": 5,
    "FULLSCREEN": 6,
    "FULLSCREEN_DIALOG": 7,
    "TOOLTIP": 8,
}

LAYER_ORDER: Dict[str, int] = {
    "BACKGROUND": 0,
    "BORDER": 1,
    "ARTWORK": 2,
    "OVERLAY": 3,
    "HIGHLIGHT": 4,
}


def _lua_color(c: Any, default: Tuple[float, float, float, float] = (1.0, 1.0, 1.0, 1.0)) -> Tuple[float, float, float, float]:
    if c is None:
        return default
    # Supports both {r, g, b, a} arrays and CreateColor() objects {r=..., g=..., b=..., a=...}
    try:
        r = c["r"]
        if r is not None:
            return (float(r), float(c["g"] or 0.0), float(c["b"] or 0.0), float(c["a"] if c["a"] is not None else 1.0))
    except Exception:
        pass
    try:
        r = c[1]
        if r is not None:
            return (float(r), float(c[2] or 0.0), float(c[3] or 0.0), float(c[4] if c[4] is not None else 1.0))
    except Exception:
        pass
    return default


def _blend_rect(
    fb: np.ndarray,
    src: np.ndarray,
    x0: int,
    y0: int,
    clip: Tuple[int, int, int, int],
    additive: bool = False,
) -> None:
    """Alpha-composite or ADD-blend uint8 RGBA array `src` (sh, sw, 4) into `fb` (H, W, 4) at (x0, y0) clipped to `clip`."""
    cx0, cy0, cx1, cy1 = clip
    sh, sw = src.shape[:2]
    if sw <= 0 or sh <= 0:
        return
    dx0 = max(x0, cx0)
    dy0 = max(y0, cy0)
    dx1 = min(x0 + sw, cx1)
    dy1 = min(y0 + sh, cy1)
    if dx1 <= dx0 or dy1 <= dy0:
        return
    sx0 = dx0 - x0
    sy0 = dy0 - y0
    sx1 = sx0 + (dx1 - dx0)
    sy1 = sy0 + (dy1 - dy0)

    sub = src[sy0:sy1, sx0:sx1]
    if not additive:
        a_col = sub[..., 3]
        if int(a_col.max()) == 0:
            return
        if int(a_col.min()) == 255:
            fb[dy0:dy1, dx0:dx1] = sub
            return

    s = sub.astype(np.float32)
    sa = s[..., 3:4] * (1.0 / 255.0)
    d = fb[dy0:dy1, dx0:dx1].astype(np.float32)

    if additive:
        out_rgb = np.minimum(255.0, d[..., :3] + s[..., :3] * sa)
        out_a = np.maximum(d[..., 3:4], s[..., 3:4])
        fb[dy0:dy1, dx0:dx1, :3] = out_rgb.astype(np.uint8)
        fb[dy0:dy1, dx0:dx1, 3:4] = out_a.astype(np.uint8)
    else:
        inv_sa = 1.0 - sa
        da = d[..., 3:4] * (1.0 / 255.0)
        out_a = sa + da * inv_sa
        safe_a = np.where(out_a > 1e-6, out_a, 1.0)
        out_rgb = (s[..., :3] * sa + d[..., :3] * da * inv_sa) / safe_a
        fb[dy0:dy1, dx0:dx1, :3] = np.clip(out_rgb + 0.5, 0.0, 255.0).astype(np.uint8)
        fb[dy0:dy1, dx0:dx1, 3:4] = np.clip(out_a * 255.0 + 0.5, 0.0, 255.0).astype(np.uint8)


def _blend_solid(
    fb: np.ndarray,
    x0: int,
    y0: int,
    x1: int,
    y1: int,
    rgba: Tuple[float, float, float, float],
    clip: Tuple[int, int, int, int],
    additive: bool = False,
) -> None:
    """Fast solid color fill directly onto framebuffer."""
    r, g, b, a = rgba
    if a <= 0.001:
        return
    cx0, cy0, cx1, cy1 = clip
    dx0 = max(x0, cx0)
    dy0 = max(y0, cy0)
    dx1 = min(x1, cx1)
    dy1 = min(y1, cy1)
    if dx1 <= dx0 or dy1 <= dy0:
        return
    sr, sg, sb = r * 255.0, g * 255.0, b * 255.0
    if additive:
        d = fb[dy0:dy1, dx0:dx1, :3].astype(np.float32)
        d[..., 0] = np.minimum(255.0, d[..., 0] + sr * a)
        d[..., 1] = np.minimum(255.0, d[..., 1] + sg * a)
        d[..., 2] = np.minimum(255.0, d[..., 2] + sb * a)
        fb[dy0:dy1, dx0:dx1, :3] = d.astype(np.uint8)
        return
    if a >= 0.999:
        fb[dy0:dy1, dx0:dx1, 0] = int(round(sr))
        fb[dy0:dy1, dx0:dx1, 1] = int(round(sg))
        fb[dy0:dy1, dx0:dx1, 2] = int(round(sb))
        fb[dy0:dy1, dx0:dx1, 3] = 255
        return
    d = fb[dy0:dy1, dx0:dx1].astype(np.float32)
    inv_a = 1.0 - a
    da = d[..., 3:4] * (1.0 / 255.0)
    out_a = a + da * inv_a
    safe_a = np.where(out_a > 1e-6, out_a, 1.0)
    svec = np.array([sr * a, sg * a, sb * a], dtype=np.float32)
    out_rgb = (svec + d[..., :3] * da * inv_a) / safe_a
    fb[dy0:dy1, dx0:dx1, :3] = np.clip(out_rgb + 0.5, 0.0, 255.0).astype(np.uint8)
    fb[dy0:dy1, dx0:dx1, 3:4] = np.clip(out_a * 255.0 + 0.5, 0.0, 255.0).astype(np.uint8)


_TILED_CACHE: Dict[Tuple[int, int, int, float, float, float, float], np.ndarray] = {}


def _sample_tiled(img: Image.Image, dst_w: int, dst_h: int, u0: float, u1: float, v0: float, v1: float) -> np.ndarray:
    """Fast vectorized UV crop/flip/tile sampler returning (dst_h, dst_w, 4) uint8 RGBA."""
    if dst_w <= 0 or dst_h <= 0:
        return np.zeros((max(1, dst_h), max(1, dst_w), 4), dtype=np.uint8)
    ckey = (id(img), dst_w, dst_h, round(u0, 4), round(u1, 4), round(v0, 4), round(v1, 4))
    cached = _TILED_CACHE.get(ckey)
    if cached is not None:
        return cached

    arr = np.asarray(img, dtype=np.uint8)
    sh, sw = arr.shape[:2]
    if sw <= 0 or sh <= 0:
        return np.zeros((max(1, dst_h), max(1, dst_w), 4), dtype=np.uint8)

    # Fast path: standard full or cropped sub-image without tiling -> Pillow LANCZOS/BILINEAR for crisp edges!
    if 0.0 <= min(u0, u1) and max(u0, u1) <= 1.0001 and 0.0 <= min(v0, v1) and max(v0, v1) <= 1.0001:
        flip_x = u0 > u1
        flip_y = v0 > v1
        lu, ru = (u1, u0) if flip_x else (u0, u1)
        tv, bv = (v1, v0) if flip_y else (v0, v1)
        x0 = max(0, min(sw, int(round(lu * sw))))
        x1 = max(x0 + 1, min(sw, int(round(ru * sw)))) if sw > 0 else 0
        y0 = max(0, min(sh, int(round(tv * sh))))
        y1 = max(y0 + 1, min(sh, int(round(bv * sh)))) if sh > 0 else 0
        sub = img if (x0 == 0 and y0 == 0 and x1 == sw and y1 == sh) else img.crop((x0, y0, x1, y1))
        if flip_x:
            sub = sub.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        if flip_y:
            sub = sub.transpose(Image.Transpose.FLIP_TOP_BOTTOM)
        if sub.size != (dst_w, dst_h):
            resample = Image.Resampling.BILINEAR if (dst_w > sub.size[0] * 2 or dst_h > sub.size[1] * 2) else Image.Resampling.LANCZOS
            sub = sub.resize((dst_w, dst_h), resample)
        res = np.asarray(sub, dtype=np.uint8)
    else:
        # Repeating / tiled UV path (WoW slate, vines, rock, bars) with separable GPU-style bilinear sampling
        us = (np.linspace(u0, u1, dst_w, endpoint=False, dtype=np.float32) + (u1 - u0) / (2.0 * dst_w)) * sw - 0.5
        vs = (np.linspace(v0, v1, dst_h, endpoint=False, dtype=np.float32) + (v1 - v0) / (2.0 * dst_h)) * sh - 0.5
        wrap_u = (min(u0, u1) < -0.001 or max(u0, u1) > 1.001)
        wrap_v = (min(v0, v1) < -0.001 or max(v0, v1) > 1.001)
        x0f = np.floor(us)
        y0f = np.floor(vs)
        fx = (us - x0f)[None, :, None]
        fy = (vs - y0f)[:, None, None]
        if wrap_u:
            x0i = x0f.astype(np.int32) % sw
            x1i = (x0i + 1) % sw
        else:
            x0i = np.clip(x0f.astype(np.int32), 0, sw - 1)
            x1i = np.clip(x0i + 1, 0, sw - 1)
        if wrap_v:
            y0i = y0f.astype(np.int32) % sh
            y1i = (y0i + 1) % sh
        else:
            y0i = np.clip(y0f.astype(np.int32), 0, sh - 1)
            y1i = np.clip(y0i + 1, 0, sh - 1)
        farr = arr.astype(np.float32)
        v_lerp = farr[y0i] * (1.0 - fy) + farr[y1i] * fy
        out = v_lerp[:, x0i] * (1.0 - fx) + v_lerp[:, x1i] * fx
        res = np.clip(out + 0.5, 0.0, 255.0).astype(np.uint8)

    if len(_TILED_CACHE) > 256:
        _TILED_CACHE.clear()
    _TILED_CACHE[ckey] = res
    return res


def _apply_8arg_texcoord(img: Image.Image, coords: List[float], dst_w: int, dst_h: int) -> np.ndarray:
    """Handle WoW 8-arg SetTexCoord(ULx, ULy, LLx, LLy, URx, URy, LRx, LRy) affine/bilinear mapping."""
    ulx, uly, llx, lly, urx, ury, lrx, lry = coords[:8]
    arr = np.asarray(img, dtype=np.uint8)
    sh, sw = arr.shape[:2]
    tx = np.linspace(0.0, 1.0, dst_w, dtype=np.float32)[None, :]
    ty = np.linspace(0.0, 1.0, dst_h, dtype=np.float32)[:, None]
    u = (1 - tx) * (1 - ty) * ulx + tx * (1 - ty) * urx + (1 - tx) * ty * llx + tx * ty * lrx
    v = (1 - tx) * (1 - ty) * uly + tx * (1 - ty) * ury + (1 - tx) * ty * lly + tx * ty * lry
    xi = np.clip(np.floor(np.mod(u, 1.0) * sw).astype(np.int32), 0, sw - 1)
    yi = np.clip(np.floor(np.mod(v, 1.0) * sh).astype(np.int32), 0, sh - 1)
    return arr[yi, xi]


def _render_9slice(img: Image.Image, dst_w: int, dst_h: int, margins: Tuple[int, int, int, int]) -> np.ndarray:
    """Render an RGBA image into (dst_h, dst_w) using 9-slice pixel margins (left, top, right, bottom)."""
    ml, mt, mr, mb = margins
    sw, sh = img.size
    ml = max(0, min(ml, sw // 2, dst_w // 2))
    mr = max(0, min(mr, sw - ml, dst_w - ml))
    mt = max(0, min(mt, sh // 2, dst_h // 2))
    mb = max(0, min(mb, sh - mt, dst_h - mt))
    out = Image.new("RGBA", (dst_w, dst_h), (0, 0, 0, 0))
    sx = (0, ml, sw - mr, sw)
    sy = (0, mt, sh - mb, sh)
    dx = (0, ml, dst_w - mr, dst_w)
    dy = (0, mt, dst_h - mb, dst_h)
    for row in range(3):
        for col in range(3):
            rw, rh = dx[col + 1] - dx[col], dy[row + 1] - dy[row]
            cw, ch = sx[col + 1] - sx[col], sy[row + 1] - sy[row]
            if rw <= 0 or rh <= 0 or cw <= 0 or ch <= 0:
                continue
            piece = img.crop((sx[col], sy[row], sx[col + 1], sy[row + 1]))
            if piece.size != (rw, rh):
                piece = piece.resize((rw, rh), Image.Resampling.BILINEAR)
            out.paste(piece, (dx[col], dy[row]))
    return np.asarray(out, dtype=np.uint8)


class Compositor:
    """Renders a UIBridge's live Lua UI tree into a crisp 1:1 RGBA PIL Image."""

    def __init__(self, bridge: UIBridge, background: Tuple[int, int, int, int] = (14, 15, 18, 255)):
        self.bridge = bridge
        self.background = background

    def render(
        self,
        background: Optional[Tuple[int, int, int, int]] = None,
        crop_to_frame: Any = None,
        crop_pad: int = 0,
    ) -> Image.Image:
        """Solve layout if dirty and composite all visible frames/regions in exact WoW draw order."""
        self.bridge.ensure_layout()
        sw = int(round(self.bridge.solver.screen_w))
        sh = int(round(self.bridge.solver.screen_h))
        bg = background if background is not None else self.background

        fb = np.empty((sh, sw, 4), dtype=np.uint8)
        fb[..., 0] = bg[0]
        fb[..., 1] = bg[1]
        fb[..., 2] = bg[2]
        fb[..., 3] = bg[3]

        g = self.bridge.lua.globals()
        frames_tbl = g.FRAMES
        n_frames = len(frames_tbl)

        # Group visible frames & collect their draw lists
        # Each frame has strata_rank, level, creation_order
        draw_frames: List[Tuple[int, int, int, int, Any, SolvedRect]] = []
        frame_regions: Dict[int, List[Tuple[int, int, int, int, Any, SolvedRect]]] = {}

        # First collect regions grouped by parent frame id
        for nid in range(1, n_frames + 1):
            f = frames_tbl[nid]
            r = self.bridge.solved.get(nid)
            if not r or not r.visible or r.eff_alpha <= 0.001:
                continue
            kind = str(f.kind or "Frame")
            if kind in ("AnimationGroup", "Animation", "Font", "MaskTexture"):
                continue
            if kind in ("Texture", "FontString", "Line"):
                pid = int(g.MADEAT(f.parent) or 0) if f.parent is not None else 0
                layer_name = str(f.drawLayer or ("OVERLAY" if kind == "FontString" else "ARTWORK")).upper()
                layer_rank = LAYER_ORDER.get(layer_name, 2)
                sub = int(f.drawSubLevel or 0)
                frame_regions.setdefault(pid, []).append((layer_rank, sub, nid, nid, f, r))
            else:
                if kind == "GameTooltip":
                    continue  # Composited last on TOOLTIP strata
                strata = str(f.GetFrameStrata(f) or "MEDIUM").upper()
                srank = STRATA_ORDER.get(strata, 3)
                level = int(f.GetFrameLevel(f) or 1)
                draw_frames.append((srank, level, nid, nid, f, r))

        draw_frames.sort(key=lambda t: (t[0], t[1], t[2]))

        # Pillow Image wrapper used for text/line drawing synced cleanly with `fb`
        # We composite textures into `fb` directly, and flush text/lines through a PIL view when needed
        for _srank, _level, _ord, fid, frame, frect in draw_frames:
            fclip = self._screen_clip(frect.clip_rect, sw, sh)
            if fclip[2] <= fclip[0] or fclip[3] <= fclip[1]:
                continue

            # 1. Backdrop (if SetBackdrop was called on this frame)
            if frame.backdrop is not None:
                self._draw_backdrop(fb, frame, frect, fclip, sw, sh)

            # 2. Frame's own regions in exact DrawLayer / drawSubLevel / creation order
            regs = frame_regions.get(fid)
            if regs:
                regs.sort(key=lambda t: (t[0], t[1], t[2]))
                for layer_rank, _sub, _rord, rid, reg, rrect in regs:
                    # Honor button state textures & HIGHLIGHT layer visibility rule
                    if layer_rank == 4:
                        try:
                            if not (frame.IsMouseOver(frame) or frame.IsHighlightLocked(frame)):
                                continue
                        except Exception:
                            continue
                    role = reg._btnRole
                    if role == "pushed" and str(frame.buttonState or "NORMAL").upper() != "PUSHED":
                        continue
                    if role == "disabled" and frame.enabled is not False:
                        continue
                    if role == "normal" and frame.enabled is False and (frame.disabled or frame.disabledAtlas):
                        continue
                    rclip = self._screen_clip(rrect.clip_rect, sw, sh)
                    if rclip[2] <= rclip[0] or rclip[3] <= rclip[1]:
                        continue
                    rkind = str(reg.kind)
                    if rkind == "Texture":
                        self._draw_texture(fb, reg, rrect, rclip, sh, status_bar_parent=(frame if str(frame.kind) == "StatusBar" and frame._sbTex == reg else None))
                    elif rkind == "Line":
                        self._draw_line(fb, reg, rrect, rclip, sh)
                    elif rkind == "FontString":
                        self._draw_fontstring(fb, reg, rrect, rclip, sh)

            # 3. EditBox text & focus caret (when EditBox has text or keyboard focus)
            if str(frame.kind) == "EditBox":
                self._draw_editbox(fb, frame, frect, fclip, sh)

        # 4. Floating GameTooltip (TOOLTIP strata, always on top)
        gt = g.GameTooltip
        if gt is not None and gt.IsShown(gt):
            self._draw_tooltip(fb, gt, sw, sh)

        img = Image.fromarray(fb, "RGBA")
        if crop_to_frame is not None:
            nid = int(g.MADEAT(crop_to_frame) or 0)
            r = self.bridge.solved.get(nid)
            if r is not None:
                sc = max(1.0, r.eff_scale)
                pad_px = int(round(crop_pad * sc))
                x0, y0, x1, y1 = r.to_screen_box(sh)
                # Include nearby visible attached chrome (top tab strip, L1/R1 bumpers, FrameGlow)
                wx0, wy0, wx1, wy1 = x0, y0, x1, y1
                reach = 56.0 * sc
                for _sr, _lv, _ord, fid, f, fr in draw_frames:
                    if fid == nid or fid == self.bridge.root_id:
                        continue
                    fx0, fy0, fx1, fy1 = fr.to_screen_box(sh)
                    if fx1 > fx0 and fy1 > fy0 and (fx1 - fx0) < sw * 0.98 and (fy1 - fy0) < sh * 0.98:
                        if fx0 >= wx0 - reach and fx1 <= wx1 + reach and fy0 >= wy0 - reach and fy1 <= wy1 + reach:
                            x0 = min(x0, fx0)
                            y0 = min(y0, fy0)
                            x1 = max(x1, fx1)
                            y1 = max(y1, fy1)
                cx0 = max(0, int(math.floor(x0)) - pad_px)
                cy0 = max(0, int(math.floor(y0)) - pad_px)
                cx1 = min(sw, int(math.ceil(x1)) + pad_px)
                cy1 = min(sh, int(math.ceil(y1)) + pad_px)
                if cx1 > cx0 and cy1 > cy0:
                    img = img.crop((cx0, cy0, cx1, cy1))
        return img

    def _screen_clip(self, clip_wow: Optional[Tuple[float, float, float, float]], sw: int, sh: int) -> Tuple[int, int, int, int]:
        if clip_wow is None:
            return (0, 0, sw, sh)
        l, b, r, t = clip_wow
        x0 = max(0, min(sw, int(math.floor(l))))
        y0 = max(0, min(sh, int(math.floor(sh - t))))
        x1 = max(x0, min(sw, int(math.ceil(r))))
        y1 = max(y0, min(sh, int(math.ceil(sh - b))))
        return (x0, y0, x1, y1)

    def _draw_texture(
        self,
        fb: np.ndarray,
        reg: Any,
        rect: SolvedRect,
        clip: Tuple[int, int, int, int],
        sh: int,
        status_bar_parent: Any = None,
    ) -> None:
        sx0, sy0, sx1, sy1 = rect.to_screen_box(sh)
        # StatusBar fill clipping by current value / [min, max]
        if status_bar_parent is not None:
            lo = float(status_bar_parent.minVal or 0.0)
            hi = float(status_bar_parent.maxVal if status_bar_parent.maxVal is not None else 1.0)
            val = float(status_bar_parent.value or 0.0)
            frac = 0.0 if hi <= lo else max(0.0, min(1.0, (val - lo) / (hi - lo)))
            if frac <= 0.0:
                return
            sx1 = sx0 + (sx1 - sx0) * frac

        x0 = int(round(sx0))
        y0 = int(round(sy0))
        x1 = int(round(sx1))
        y1 = int(round(sy1))
        dw = x1 - x0
        dh = y1 - y0
        # Guarantee 1-physical-pixel hairlines (Style.Pixel()) never vanish due to subpixel rounding
        if dw == 0 and (sx1 - sx0) > 0.25:
            x1 = x0 + 1
            dw = 1
        if dh == 0 and (sy1 - sy0) > 0.25:
            y1 = y0 + 1
            dh = 1
        if dw <= 0 or dh <= 0:
            return

        additive = str(reg.blend or "BLEND").upper() == "ADD"
        eff_a = rect.eff_alpha
        atlas = reg.atlas
        tex = reg.texture

        # Case 1: Solid / pure-gradient color texture (no image texture or WHITE8X8)
        is_white_tex = isinstance(tex, str) and tex.replace("/", "\\").lower().endswith("white8x8")
        if not atlas and (not tex or is_white_tex):
            if reg.gradient is not None:
                arr = self._make_gradient(reg.gradient, dw, dh, eff_a)
                arr = self._apply_masks(arr, reg, x0, y0, sh)
                _blend_rect(fb, arr, x0, y0, clip, additive=additive)
                return
            if reg.colour is not None or is_white_tex:
                r, g, b, a = _lua_color(reg.colour) if reg.colour is not None else (1.0, 1.0, 1.0, 1.0)
                if reg.vertexColor is not None:
                    vr, vg, vb, va = _lua_color(reg.vertexColor)
                    r, g, b, a = r * vr, g * vg, b * vb, a * va
                if reg.masks is not None and len(reg.masks) > 0:
                    arr = np.empty((dh, dw, 4), dtype=np.uint8)
                    arr[..., 0] = int(round(r * 255))
                    arr[..., 1] = int(round(g * 255))
                    arr[..., 2] = int(round(b * 255))
                    arr[..., 3] = int(round(a * eff_a * 255))
                    arr = self._apply_masks(arr, reg, x0, y0, sh)
                    _blend_rect(fb, arr, x0, y0, clip, additive=additive)
                else:
                    _blend_solid(fb, x0, y0, x1, y1, (r, g, b, a * eff_a), clip, additive=additive)
            return

        # Case 2: Image texture or Atlas (also supports SetGradient multiplication & MaskTexture alpha masking)
        img: Optional[Image.Image] = None
        if atlas:
            img, _info = self.bridge.assets.load_atlas_image(str(atlas))
        elif tex is not None:
            img = self.bridge.assets.load_texture_image(tex)
        if img is None:
            return

        # Determine sampling mode: 9-slice, 8-arg TexCoord, 4-arg TexCoord, or HorizTile/VertTile
        slice_margins = reg.sliceMargins
        coords = reg.coords
        if slice_margins is not None:
            sc = rect.eff_scale
            ml = int(round(float(slice_margins[1]) * sc))
            mt = int(round(float(slice_margins[2]) * sc))
            mr = int(round(float(slice_margins[3]) * sc))
            mb = int(round(float(slice_margins[4]) * sc))
            arr = _render_9slice(img, dw, dh, (ml, mt, mr, mb))
        elif coords is not None and len(coords) == 8:
            cvals = [float(coords[i]) for i in range(1, 9)]
            arr = _apply_8arg_texcoord(img, cvals, dw, dh)
        else:
            if coords is not None and len(coords) >= 4:
                u0, u1, v0, v1 = float(coords[1]), float(coords[2]), float(coords[3]), float(coords[4])
            else:
                u0, u1, v0, v1 = 0.0, 1.0, 0.0, 1.0
                iw, ih = img.size
                if reg.horizTile and iw > 0:
                    u1 = dw / float(iw)
                if reg.vertTile and ih > 0:
                    v1 = dh / float(ih)
            arr = _sample_tiled(img, dw, dh, u0, u1, v0, v1)

        # Rotation (WoW angle in radians, CCW)
        rot = reg.rotation
        if rot and abs(float(rot)) > 1e-4:
            pil_tmp = Image.fromarray(arr, "RGBA")
            deg = math.degrees(float(rot))
            pil_rot = pil_tmp.rotate(deg, resample=Image.Resampling.BICUBIC, expand=True)
            rx, ry = pil_rot.size
            x0 -= (rx - dw) // 2
            y0 -= (ry - dh) // 2
            dw, dh = rx, ry
            arr = np.asarray(pil_rot, dtype=np.uint8)

        # Desaturation, SetGradient, VertexColor, Effective Alpha & MaskTextures
        desat = float(reg.desaturation) if reg.desaturation is not None else (1.0 if reg.desat else 0.0)
        vc = _lua_color(reg.vertexColor) if reg.vertexColor is not None else (1.0, 1.0, 1.0, 1.0)
        has_grad = reg.gradient is not None
        needs_mod = desat > 0.001 or vc != (1.0, 1.0, 1.0, 1.0) or eff_a < 0.999 or has_grad
        if needs_mod:
            farr = arr.astype(np.float32)
            if desat > 0.001:
                lum = farr[..., 0] * 0.299 + farr[..., 1] * 0.587 + farr[..., 2] * 0.114
                for ch in range(3):
                    farr[..., ch] = farr[..., ch] * (1.0 - desat) + lum * desat
            if has_grad:
                garr = self._make_gradient(reg.gradient, dw, dh, 1.0).astype(np.float32) * (1.0 / 255.0)
                farr *= garr
            farr[..., 0] *= vc[0]
            farr[..., 1] *= vc[1]
            farr[..., 2] *= vc[2]
            farr[..., 3] *= vc[3] * eff_a
            arr = np.clip(farr + 0.5, 0.0, 255.0).astype(np.uint8)

        arr = self._apply_masks(arr, reg, x0, y0, sh)
        _blend_rect(fb, arr, x0, y0, clip, additive=additive)

    def _apply_masks(self, arr: np.ndarray, reg: Any, x0: int, y0: int, sh: int) -> np.ndarray:
        masks = reg.masks
        if masks is None or len(masks) == 0:
            return arr
        g = self.bridge.lua.globals()
        dh, dw = arr.shape[:2]
        out = arr.copy()
        for idx in range(1, len(masks) + 1):
            m = masks[idx]
            if m is None:
                continue
            mid = int(g.MADEAT(m) or 0)
            mr = self.bridge.solved.get(mid)
            if mr is None or not mr.visible:
                continue
            mx0, my0, mx1, my1 = mr.to_screen_box(sh)
            mw, mh = max(1, int(round(mx1 - mx0))), max(1, int(round(my1 - my0)))
            mimg = None
            if m.atlas:
                mimg, _ = self.bridge.assets.load_atlas_image(str(m.atlas))
            elif m.texture is not None:
                mimg = self.bridge.assets.load_texture_image(m.texture)
            if mimg is None:
                continue
            marr = _sample_tiled(mimg, mw, mh, 0.0, 1.0, 0.0, 1.0)[..., 3].astype(np.float32) * (1.0 / 255.0)
            # Align mask alpha onto texture rect (x0..x0+dw, y0..y0+dh)
            imx0, imy0 = int(round(mx0)), int(round(my0))
            ix0, iy0 = max(x0, imx0), max(y0, imy0)
            ix1, iy1 = min(x0 + dw, imx0 + mw), min(y0 + dh, imy0 + mh)
            alpha_field = np.zeros((dh, dw), dtype=np.float32)
            if ix1 > ix0 and iy1 > iy0:
                alpha_field[iy0 - y0:iy1 - y0, ix0 - x0:ix1 - x0] = marr[iy0 - imy0:iy1 - imy0, ix0 - imx0:ix1 - imx0]
            out[..., 3] = np.clip(out[..., 3].astype(np.float32) * alpha_field + 0.5, 0.0, 255.0).astype(np.uint8)
        return out

    def _make_gradient(self, grad: Any, dw: int, dh: int, eff_a: float) -> np.ndarray:
        orient = str(grad[1] or "HORIZONTAL").upper()
        c1 = _lua_color(grad[2])
        c2 = _lua_color(grad[3])
        if orient == "VERTICAL":
            # WoW VERTICAL gradient: minColor at bottom, maxColor at top
            t = np.linspace(1.0, 0.0, dh, dtype=np.float32)[:, None, None]
        else:
            t = np.linspace(0.0, 1.0, dw, dtype=np.float32)[None, :, None]
        v1 = np.array([c1[0] * 255.0, c1[1] * 255.0, c1[2] * 255.0, c1[3] * eff_a * 255.0], dtype=np.float32)
        v2 = np.array([c2[0] * 255.0, c2[1] * 255.0, c2[2] * 255.0, c2[3] * eff_a * 255.0], dtype=np.float32)
        ramp = v1 * (1.0 - t) + v2 * t
        return np.clip(np.broadcast_to(ramp, (dh, dw, 4)) + 0.5, 0.0, 255.0).astype(np.uint8)

    def _draw_backdrop(
        self,
        fb: np.ndarray,
        frame: Any,
        rect: SolvedRect,
        clip: Tuple[int, int, int, int],
        sw: int,
        sh: int,
    ) -> None:
        bd = frame.backdrop
        sc = rect.eff_scale
        sx0, sy0, sx1, sy1 = rect.to_screen_box(sh)
        insets = bd["insets"]
        il = float(insets["left"] or 0) * sc if insets else 0.0
        ir = float(insets["right"] or 0) * sc if insets else 0.0
        it = float(insets["top"] or 0) * sc if insets else 0.0
        ib = float(insets["bottom"] or 0) * sc if insets else 0.0
        bx0, by0, bx1, by1 = int(round(sx0 + il)), int(round(sy0 + it)), int(round(sx1 - ir)), int(round(sy1 - ib))

        bg_file = bd["bgFile"]
        bg_col = _lua_color(frame.backdropColor, (0.08, 0.08, 0.11, 0.92))
        if bg_file and bx1 > bx0 and by1 > by0:
            img = self.bridge.assets.load_texture_image(bg_file)
            if img is not None:
                bw, bh = bx1 - bx0, by1 - by0
                tile = bool(bd["tile"])
                tile_sz = float(bd["tileSize"] or img.size[0] or 16) * sc
                if tile and tile_sz > 0:
                    arr = _sample_tiled(img, bw, bh, 0.0, bw / tile_sz, 0.0, bh / tile_sz)
                else:
                    arr = _sample_tiled(img, bw, bh, 0.0, 1.0, 0.0, 1.0)
                farr = arr.astype(np.float32)
                farr[..., 0] *= bg_col[0]
                farr[..., 1] *= bg_col[1]
                farr[..., 2] *= bg_col[2]
                farr[..., 3] *= bg_col[3] * rect.eff_alpha
                _blend_rect(fb, np.clip(farr + 0.5, 0, 255).astype(np.uint8), bx0, by0, clip)
            else:
                _blend_solid(fb, bx0, by0, bx1, by1, (bg_col[0], bg_col[1], bg_col[2], bg_col[3] * rect.eff_alpha), clip)

        edge_file = bd["edgeFile"]
        if edge_file:
            bcol = _lua_color(frame.backdropBorderColor, (0.65, 0.55, 0.35, 1.0))
            edge_sz = max(1, int(round(float(bd["edgeSize"] or 12) * sc)))
            t = max(1, min(int(round(3 * max(1.0, sc))), edge_sz // 5))
            c = (bcol[0], bcol[1], bcol[2], bcol[3] * rect.eff_alpha)
            ex0, ey0, ex1, ey1 = int(round(sx0)), int(round(sy0)), int(round(sx1)), int(round(sy1))
            _blend_solid(fb, ex0, ey0, ex1, ey0 + t, c, clip)
            _blend_solid(fb, ex0, ey1 - t, ex1, ey1, c, clip)
            _blend_solid(fb, ex0, ey0, ex0 + t, ey1, c, clip)
            _blend_solid(fb, ex1 - t, ey0, ex1, ey1, c, clip)

    def _draw_line(
        self,
        fb: np.ndarray,
        reg: Any,
        rect: SolvedRect,
        clip: Tuple[int, int, int, int],
        sh: int,
    ) -> None:
        sp = reg.startPoint
        ep = reg.endPoint
        if sp is None or ep is None:
            return
        g = self.bridge.lua.globals()

        def resolve_pt(pt_tbl: Any) -> Tuple[float, float]:
            pt = str(pt_tbl[1] or "CENTER").upper()
            rel = pt_tbl[2]
            ox = float(pt_tbl[3] or 0.0)
            oy = float(pt_tbl[4] or 0.0)
            rel_r = rect
            if rel is not None:
                rid = int(g.MADEAT(rel) or 0)
                rel_r = self.bridge.solved.get(rid, rect)
            elif reg.parent is not None:
                pid = int(g.MADEAT(reg.parent) or 0)
                rel_r = self.bridge.solved.get(pid, rect)
            wx, wy = rel_r.anchor_xy(pt)
            wx += ox * rect.eff_scale
            wy += oy * rect.eff_scale
            return (wx, sh - wy)

        x0, y0 = resolve_pt(sp)
        x1, y1 = resolve_pt(ep)
        thick = max(1, int(round(float(reg.thickness or 1.0) * rect.eff_scale)))
        c = _lua_color(reg.vertexColor or reg.colour, (1.0, 1.0, 1.0, 1.0))
        a = c[3] * rect.eff_alpha
        if a <= 0.001:
            return
        cx0, cy0, cx1, cy1 = clip
        pad = thick + 2
        bx0 = max(cx0, int(math.floor(min(x0, x1))) - pad)
        by0 = max(cy0, int(math.floor(min(y0, y1))) - pad)
        bx1 = min(cx1, int(math.ceil(max(x0, x1))) + pad)
        by1 = min(cy1, int(math.ceil(max(y0, y1))) + pad)
        if bx1 <= bx0 or by1 <= by0:
            return
        overlay = Image.new("RGBA", (bx1 - bx0, by1 - by0), (0, 0, 0, 0))
        draw = ImageDraw.Draw(overlay)
        fill = (int(round(c[0] * 255)), int(round(c[1] * 255)), int(round(c[2] * 255)), int(round(a * 255)))
        draw.line([(x0 - bx0, y0 - by0), (x1 - bx0, y1 - by0)], fill=fill, width=thick)
        _blend_rect(fb, np.asarray(overlay, dtype=np.uint8), bx0, by0, clip, additive=(str(reg.blend or "").upper() == "ADD"))

    def _draw_fontstring(
        self,
        fb: np.ndarray,
        reg: Any,
        rect: SolvedRect,
        clip: Tuple[int, int, int, int],
        sh: int,
    ) -> None:
        txt = reg.text
        if not txt:
            return
        fpath, fheight, fflags, spacing, fcolor, sh_off, sh_col = self.bridge._resolve_lua_font(reg)
        sc = rect.eff_scale
        sx0, sy0, sx1, sy1 = rect.to_screen_box(sh)
        layout = rect.text_layout
        # Re-layout with exact resolved color (layout solver used FontObject default color)
        has_w = (reg._ew is not None and float(reg._ew) > 0) or reg.allPoints or (reg.points is not None and len(reg.points) >= 2)
        wrap_w = max(0.0, sx1 - sx0) if has_w else 0.0
        layout = self.bridge.fonts.layout_text(
            str(txt), fpath, fheight * sc, default_color=fcolor,
            max_width=wrap_w,
            word_wrap=(reg.wraps is not False),
            max_lines=int(reg.maxLines or 0),
            non_space_wrap=bool(reg.nonSpaceWrap),
            indented_word_wrap=bool(reg.indentedWordWrap),
            line_spacing=spacing * sc,
            markup_scale=sc,
        )
        if not layout.lines:
            return

        res = self.bridge.fonts.render_layout_rgba(
            layout,
            box=(sx0, sy0, sx1, sy1),
            canvas_size=(fb.shape[1], fb.shape[0]),
            font_path=fpath, height=fheight * sc, flags=fflags,
            alpha=rect.eff_alpha, justify_h=str(reg.justifyH or "LEFT"),
            justify_v=str(reg.justifyV or "MIDDLE"),
            line_spacing=spacing * sc,
            shadow_offset=(sh_off[0] * sc, sh_off[1] * sc),
            shadow_color=sh_col,
            clip_rect=clip,
            stroke_scale=sc,
        )
        if res is not None:
            overlay, ox0, oy0 = res
            _blend_rect(fb, np.asarray(overlay, dtype=np.uint8), ox0, oy0, clip)

    def _draw_editbox(
        self,
        fb: np.ndarray,
        frame: Any,
        rect: SolvedRect,
        clip: Tuple[int, int, int, int],
        sh: int,
    ) -> None:
        txt = str(frame.text or "")
        focused = bool(frame.HasFocus(frame))
        if not txt and not focused:
            return
        sc = rect.eff_scale
        sx0, sy0, sx1, sy1 = rect.to_screen_box(sh)
        insets = frame.textInsets
        il = (float(insets[1] or 0) if insets else 4.0) * sc
        ir = (float(insets[2] or 0) if insets else 4.0) * sc
        it = (float(insets[3] or 0) if insets else 2.0) * sc
        ib = (float(insets[4] or 0) if insets else 2.0) * sc
        bx0, by0, bx1, by1 = sx0 + il, sy0 + it, sx1 - ir, sy1 - ib
        if bx1 <= bx0 or by1 <= by0:
            return

        fpath, fheight, fflags, spacing, fcolor, sh_off, sh_col = self.bridge._resolve_lua_font(frame)
        layout = self.bridge.fonts.layout_text(
            txt, fpath, fheight * sc, default_color=fcolor,
            max_width=0.0, word_wrap=False, line_spacing=spacing * sc,
            markup_scale=sc,
        )
        cx0, cy0, cx1, cy1 = clip
        ic = (max(cx0, int(bx0)), max(cy0, int(by0)), min(cx1, int(bx1)), min(cy1, int(by1)))
        if ic[2] <= ic[0] or ic[3] <= ic[1]:
            return
        if txt and layout.lines:
            res = self.bridge.fonts.render_layout_rgba(
                layout,
                box=(bx0, by0, bx1, by1),
                canvas_size=(fb.shape[1], fb.shape[0]),
                font_path=fpath, height=fheight * sc, flags=fflags,
                alpha=rect.eff_alpha, justify_h="LEFT", justify_v="MIDDLE",
                shadow_offset=(sh_off[0] * sc, sh_off[1] * sc), shadow_color=sh_col,
                clip_rect=ic,
                stroke_scale=sc,
            )
            if res is not None:
                overlay, ox0, oy0 = res
                _blend_rect(fb, np.asarray(overlay, dtype=np.uint8), ox0, oy0, ic)
        if focused:
            caret_x = int(round(bx0 + layout.unbounded_width + max(1.0, sc)))
            caret_w = max(2, int(round(2.0 * sc)))
            caret_h = max(10, int(round(fheight * sc)))
            caret_y0 = int(round((by0 + by1 - caret_h) * 0.5))
            _blend_solid(fb, caret_x, caret_y0, caret_x + caret_w, caret_y0 + caret_h, (1.0, 0.9, 0.55, 0.95), ic)

    def _draw_tooltip(self, fb: np.ndarray, gt: Any, sw: int, sh: int) -> None:
        lines_tbl = gt.lines
        entries: List[Tuple[str, Optional[str], Tuple[float, float, float, float], Tuple[float, float, float, float]]] = []
        if lines_tbl is not None:
            for i in range(1, len(lines_tbl) + 1):
                ln = lines_tbl[i]
                left = str(ln.left or "")
                right = str(ln.right) if ln.right is not None else None
                lc = (float(ln.lr or 1.0), float(ln.lg or (0.82 if i == 1 else 1.0)), float(ln.lb or (0.0 if i == 1 else 1.0)), 1.0)
                rc = (float(ln.rr or 1.0), float(ln.rg or 1.0), float(ln.rb or 1.0), 1.0)
                entries.append((left, right, lc, rc))
        if not entries and gt.link:
            entries.append((str(gt.link), None, (1.0, 0.82, 0.0, 1.0), (1.0, 1.0, 1.0, 1.0)))
        if not entries:
            return

        ts = max(0.5, self.bridge.solver.ui_scale * self.bridge.solver.pixel_ratio)
        pad = int(round(10 * ts))
        max_w = 340.0 * ts
        fpath = r"Fonts\FRIZQT__.TTF"
        row_layouts = []
        content_w = 0.0
        content_h = 0.0
        for idx, (ltxt, rtxt, lc, rc) in enumerate(entries):
            fh = (14.0 if idx == 0 else 12.0) * ts
            ll = self.bridge.fonts.layout_text(ltxt, fpath, fh, default_color=lc, max_width=max_w, word_wrap=True, markup_scale=ts)
            rl = self.bridge.fonts.layout_text(rtxt, fpath, fh, default_color=rc, max_width=max_w, word_wrap=False, markup_scale=ts) if rtxt else None
            rw = ll.wrapped_width + ((rl.unbounded_width + 16.0 * ts) if rl else 0.0)
            rh = max(ll.string_height, rl.string_height if rl else 0.0, fh + 2.0 * ts)
            content_w = max(content_w, rw)
            content_h += rh + (3.0 * ts if idx > 0 else 0.0)
            row_layouts.append((ll, rl, fh, rh))

        tw = int(math.ceil(content_w)) + pad * 2
        th = int(math.ceil(content_h)) + pad * 2

        # Anchor relative to owner (default ANCHOR_RIGHT / ANCHOR_TOPRIGHT)
        g = self.bridge.lua.globals()
        tx, ty = int(round(40 * ts)), int(round(40 * ts))
        if gt.owner is not None:
            oid = int(g.MADEAT(gt.owner) or 0)
            orec = self.bridge.solved.get(oid)
            if orec is not None:
                ox0, oy0, ox1, oy1 = orec.to_screen_box(sh)
                anchor = str(gt.ownerAnchor or "ANCHOR_RIGHT").upper()
                gap = int(round(6 * ts))
                if "LEFT" in anchor:
                    tx = int(ox0) - tw - gap
                elif "TOPRIGHT" in anchor:
                    tx = int(ox1) - tw
                    ty = int(oy0) - th - gap
                elif "TOP" in anchor:
                    tx = int((ox0 + ox1 - tw) * 0.5)
                    ty = int(oy0) - th - gap
                else:
                    tx = int(ox1) + int(round(8 * ts))
                    ty = int(oy0)
        tx = max(6, min(sw - tw - 6, tx))
        ty = max(6, min(sh - th - 6, ty))
        full_clip = (0, 0, sw, sh)
        _blend_solid(fb, tx, ty, tx + tw, ty + th, (0.05, 0.06, 0.09, 0.94), full_clip)
        bcol = (0.76, 0.62, 0.30, 0.95)
        bw_px = max(1, int(round(2 * ts)))
        _blend_solid(fb, tx, ty, tx + tw, ty + bw_px, bcol, full_clip)
        _blend_solid(fb, tx, ty + th - bw_px, tx + tw, ty + th, bcol, full_clip)
        _blend_solid(fb, tx, ty, tx + bw_px, ty + th, bcol, full_clip)
        _blend_solid(fb, tx + tw - bw_px, ty, tx + tw, ty + th, bcol, full_clip)

        scratch = Image.new("RGBA", (tw, th), (0, 0, 0, 0))
        cy = float(pad)
        for idx, (ll, rl, fh, rh) in enumerate(row_layouts):
            if idx > 0:
                cy += 3.0 * ts
            self.bridge.fonts.render_layout(
                scratch, ll, box=(pad, cy, tw - pad, cy + rh),
                font_path=fpath, height=fh, justify_h="LEFT", justify_v="TOP",
                shadow_offset=(1.0 * ts, -1.0 * ts), shadow_color=(0.0, 0.0, 0.0, 1.0),
                stroke_scale=ts,
            )
            if rl is not None:
                self.bridge.fonts.render_layout(
                    scratch, rl, box=(pad, cy, tw - pad, cy + rh),
                    font_path=fpath, height=fh, justify_h="RIGHT", justify_v="TOP",
                    shadow_offset=(1.0 * ts, -1.0 * ts), shadow_color=(0.0, 0.0, 0.0, 1.0),
                    stroke_scale=ts,
                )
            cy += rh
        _blend_rect(fb, np.asarray(scratch, dtype=np.uint8), tx, ty, full_clip)
