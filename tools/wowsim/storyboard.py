"""Contact sheets for UI design packets and scored loading captures."""
from __future__ import annotations

import math
import os
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw, ImageFont


@dataclass
class CaptureEntry:
    screen: str
    state: str
    slug: str
    title: str
    png_path: str
    width: int
    height: int
    wall_ms: float
    frame_count: int
    visible_fontstrings: int
    overlap_count: int
    overflow_count: int
    overlaps: List[Dict[str, Any]]
    overflows: List[Dict[str, Any]]
    lua_errors: List[str]
    wc_problems: List[str]
    non_blank_coverage: float
    pixel_std: float
    status: str  # "PASS", "WARN", "FAIL"


def _slugify(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "_", text.lower()).strip("_") or "frame"


def capture_slug(screen: str, state: str) -> str:
    return f"{_slugify(screen)}__{_slugify(state)}"


_FONT_CACHE: Dict[Tuple[int, bool], ImageFont.ImageFont] = {}


def _load_font(size: int, bold: bool = False) -> ImageFont.ImageFont:
    key = (size, bold)
    if key in _FONT_CACHE:
        return _FONT_CACHE[key]
    candidates: List[str] = []
    windir = os.environ.get("WINDIR", r"C:\Windows")
    fonts_dir = os.path.join(windir, "Fonts")
    if bold:
        candidates.extend([
            os.path.join(fonts_dir, "segoeuib.ttf"),
            os.path.join(fonts_dir, "arialbd.ttf"),
            os.path.join(fonts_dir, "calibrib.ttf"),
        ])
    else:
        candidates.extend([
            os.path.join(fonts_dir, "segoeui.ttf"),
            os.path.join(fonts_dir, "arial.ttf"),
            os.path.join(fonts_dir, "calibri.ttf"),
        ])
    for path in candidates:
        if os.path.isfile(path):
            try:
                font = ImageFont.truetype(path, size)
                _FONT_CACHE[key] = font
                return font
            except Exception:
                pass
    font = ImageFont.load_default()
    _FONT_CACHE[key] = font
    return font


def _fit_thumb(img: Image.Image, max_w: int, max_h: int) -> Image.Image:
    w, h = img.size
    if w <= 0 or h <= 0:
        return Image.new("RGB", (max_w, max_h), (24, 28, 36))
    scale = min(max_w / w, max_h / h)
    nw = max(1, int(round(w * scale)))
    nh = max(1, int(round(h * scale)))
    return img.convert("RGB").resize((nw, nh), Image.Resampling.LANCZOS)


def _draw_pill(
    draw: ImageDraw.ImageDraw,
    x: int,
    y: int,
    text: str,
    bg: Tuple[int, int, int],
    fg: Tuple[int, int, int] = (245, 248, 252),
    font: Optional[ImageFont.ImageFont] = None,
    pad_x: int = 8,
    pad_y: int = 3,
) -> int:
    f = font or _load_font(12, bold=True)
    bbox = draw.textbbox((0, 0), text, font=f)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    w = tw + pad_x * 2
    h = th + pad_y * 2
    draw.rounded_rectangle((x, y, x + w, y + h), radius=5, fill=bg)
    draw.text((x + pad_x, y + pad_y - bbox[1]), text, fill=fg, font=f)
    return w


def _pill_color(status: str) -> Tuple[int, int, int]:
    st = status.upper()
    if st == "PASS":
        return (34, 139, 78)
    if st == "WARN":
        return (186, 128, 24)
    if st == "FAIL":
        return (192, 46, 54)
    return (68, 78, 96)


def _render_contact_sheet(
    items: Sequence[Tuple[CaptureEntry, Image.Image]],
    out_path: Path,
    header_title: str,
    header_sub: str,
    cols: int = 4,
    thumb_w: int = 420,
    thumb_h: int = 290,
) -> None:
    cols = max(1, min(cols, max(1, len(items))))
    rows = max(1, math.ceil(len(items) / cols))
    margin = 20
    gap = 16
    header_h = 68
    card_head_h = 34
    card_foot_h = 26
    card_pad = 10
    card_w = thumb_w + card_pad * 2
    card_h = card_head_h + thumb_h + card_foot_h + card_pad * 2

    canvas_w = margin * 2 + cols * card_w + (cols - 1) * gap
    canvas_h = header_h + margin * 2 + rows * card_h + (rows - 1) * gap
    canvas = Image.new("RGB", (canvas_w, canvas_h), (15, 19, 27))
    draw = ImageDraw.Draw(canvas)

    # Top banner
    draw.rectangle((0, 0, canvas_w, header_h), fill=(22, 28, 40))
    draw.line((0, header_h - 1, canvas_w, header_h - 1), fill=(52, 66, 92), width=2)
    f_title = _load_font(20, bold=True)
    f_sub = _load_font(13, bold=False)
    f_card = _load_font(13, bold=True)
    f_pill = _load_font(11, bold=True)
    f_foot = _load_font(11, bold=False)

    draw.text((margin, 12), header_title, fill=(242, 232, 200), font=f_title)
    draw.text((margin, 40), header_sub, fill=(168, 180, 202), font=f_sub)

    for idx, (entry, img) in enumerate(items):
        r, c = divmod(idx, cols)
        cx = margin + c * (card_w + gap)
        cy = header_h + margin + r * (card_h + gap)
        border_col = (52, 64, 86) if entry.status == "PASS" else _pill_color(entry.status)
        draw.rounded_rectangle(
            (cx, cy, cx + card_w, cy + card_h),
            radius=8,
            fill=(24, 30, 42),
            outline=border_col,
            width=2,
        )

        # Card header: title + state pill + status pill
        tx = cx + card_pad
        ty = cy + 8
        st_w = _draw_pill(draw, cx + card_w - card_pad - 54, ty, entry.status, _pill_color(entry.status), font=f_pill)
        state_text = entry.state
        sb = draw.textbbox((0, 0), state_text, font=f_pill)
        state_pw = (sb[2] - sb[0]) + 16
        state_x = cx + card_w - card_pad - max(54, st_w) - 8 - state_pw
        _draw_pill(draw, state_x, ty, state_text, (46, 58, 82), fg=(238, 214, 152), font=f_pill)

        max_title_w = max(60, state_x - tx - 8)
        title_txt = entry.title
        while len(title_txt) > 4 and draw.textlength(title_txt, font=f_card) > max_title_w:
            title_txt = title_txt[:-2] + "…"
        draw.text((tx, ty + 2), title_txt, fill=(236, 240, 248), font=f_card)

        # Thumbnail frame
        th_x = cx + card_pad
        th_y = cy + card_head_h + 4
        draw.rectangle((th_x, th_y, th_x + thumb_w, th_y + thumb_h), fill=(10, 12, 18))
        thumb = _fit_thumb(img, thumb_w, thumb_h)
        ox = th_x + (thumb_w - thumb.width) // 2
        oy = th_y + (thumb_h - thumb.height) // 2
        canvas.paste(thumb, (ox, oy))

        # Telemetry footer
        fy = th_y + thumb_h + 7
        foot = (
            f"{entry.wall_ms:.0f}ms · {entry.visible_fontstrings} fs · "
            f"ovlp={entry.overlap_count} ovfl={entry.overflow_count} · "
            f"cov={entry.non_blank_coverage * 100:.0f}% · err={len(entry.lua_errors)}"
        )
        draw.text((tx, fy), foot, fill=(154, 168, 192), font=f_foot)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)
