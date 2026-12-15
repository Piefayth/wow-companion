"""All-Screens x All-States Visual Storyboard, Visual Diffing, and Async State Filmstrip.

Built directly on real production addons booted inside `WoWSim(enable_ui=True)` + `tools/ui_render/`:
- `generate_storyboard(out_dir, ...)` renders real addon UI across Compendium, Counter,
  Mailbox, Errands, and Agent screens in both cold/empty/loading and populated/active/live states,
  runs `audit_layout()` on every capture, and emits individual PNGs + `storyboard.png` contact
  sheet + `storyboard.json` manifest.
- `diff_storyboards(before_dir, after_dir, out_dir)` computes exact pixel diffs (MAE, RMSE,
  changed pixel ratio, windowed SSIM) + layout/error regression checks and generates a visual
  side-by-side `[Before | After | Amplified Diff]` sheet (`diff_sheet.png`) + `diff.json`.
- `record_filmstrip(sim, steps, out_dir, ...)` and `run_filmstrip(scenario, out_dir, ...)` capture
  frame-by-frame PNG filmstrips + state traces (`filmstrip.png`, `filmstrip.json`) as async WoW
  events (`GET_ITEM_INFO_RECEIVED`, AH search responses, FSB2 `panel_draft` streams) arrive,
  reporting deduplicated transition counts and blank-flash detection.
"""
from __future__ import annotations

import json
import math
import os
import re
import time
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, List, Optional, Sequence, Tuple, Union

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from wowsim.client import WoWSim
from wowsim.world import AuctionListing

# Window size presets matching Window.lua
WINDOW_SIZE_PRESETS: Dict[str, Tuple[int, int, int]] = {
    "small": (1, 560, 340),
    "medium": (2, 760, 520),
    "large": (3, 980, 700),
}

# Logical display order for storyboard contact sheet & manifest
STORYBOARD_ORDER: Tuple[Tuple[str, str], ...] = (
    ("compendium:home", "populated"),
    ("compendium:item", "cold"),
    ("compendium:item", "populated"),
    ("compendium:npc", "populated"),
    ("compendium:recipe", "populated"),
    ("compendium:zone", "populated"),
    ("compendium:quest", "populated"),
    ("counter:front", "empty"),
    ("counter:front", "populated"),
    ("counter:sell", "empty"),
    ("counter:sell", "loading"),
    ("counter:sell", "populated"),
    ("counter:posts", "empty"),
    ("counter:posts", "populated"),
    ("mailbox:inbox", "empty"),
    ("mailbox:inbox", "populated"),
    ("errands:front", "empty"),
    ("errands:front", "active"),
    ("agent:chat", "transcript"),
    ("agent:panel", "live_v2"),
)

SCREEN_TITLES: Dict[str, str] = {
    "compendium:home": "Compendium — Home",
    "compendium:item": "Compendium — Item",
    "compendium:npc": "Compendium — NPC",
    "compendium:recipe": "Compendium — Recipe",
    "compendium:zone": "Compendium — Zone",
    "compendium:quest": "Compendium — Quest",
    "counter:front": "Counter — Front",
    "counter:sell": "Counter — Sell Items",
    "counter:posts": "Counter — Posts",
    "mailbox:inbox": "Mailbox — Inbox",
    "errands:front": "Errands — Front",
    "agent:chat": "Agent — Chat",
    "agent:panel": "Agent — Panel v2",
}


# ---------------------------------------------------------------------------
# Data models
# ---------------------------------------------------------------------------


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
    notes: str = ""

    @property
    def ok(self) -> bool:
        return self.status != "FAIL"


@dataclass
class StoryboardReport:
    out_dir: str
    contact_sheet: str
    manifest_path: str
    total: int
    passed: int
    warned: int
    failed: int
    boot_ms: float
    total_wall_ms: float
    screen_w: int
    screen_h: int
    mode: str
    window_size: str
    entries: List[CaptureEntry]
    ok: bool

    def to_dict(self) -> Dict[str, Any]:
        return {
            "out_dir": self.out_dir,
            "contact_sheet": self.contact_sheet,
            "manifest_path": self.manifest_path,
            "total": self.total,
            "passed": self.passed,
            "warned": self.warned,
            "failed": self.failed,
            "boot_ms": self.boot_ms,
            "total_wall_ms": self.total_wall_ms,
            "screen_w": self.screen_w,
            "screen_h": self.screen_h,
            "mode": self.mode,
            "window_size": self.window_size,
            "ok": self.ok,
            "entries": [asdict(e) for e in self.entries],
        }


@dataclass
class DiffEntry:
    screen: str
    state: str
    slug: str
    title: str
    status: str  # "identical", "changed", "regressed", "improved", "added", "removed"
    mae: float
    rmse: float
    max_abs_diff: int
    changed_pixels: int
    total_pixels: int
    changed_ratio: float
    ssim: float
    size_changed: bool
    before_status: Optional[str] = None
    after_status: Optional[str] = None
    before_overlaps: int = 0
    after_overlaps: int = 0
    before_overflows: int = 0
    after_overflows: int = 0
    before_lua_errors: int = 0
    after_lua_errors: int = 0
    before_png: Optional[str] = None
    after_png: Optional[str] = None


@dataclass
class DiffReport:
    before_dir: str
    after_dir: str
    out_dir: str
    diff_sheet: str
    manifest_path: str
    total: int
    identical: int
    changed: int
    regressed: int
    improved: int
    added: int
    removed: int
    ok: bool  # True when regressed == 0
    entries: List[DiffEntry]

    def to_dict(self) -> Dict[str, Any]:
        return {
            "before_dir": self.before_dir,
            "after_dir": self.after_dir,
            "out_dir": self.out_dir,
            "diff_sheet": self.diff_sheet,
            "manifest_path": self.manifest_path,
            "total": self.total,
            "identical": self.identical,
            "changed": self.changed,
            "regressed": self.regressed,
            "improved": self.improved,
            "added": self.added,
            "removed": self.removed,
            "ok": self.ok,
            "entries": [asdict(e) for e in self.entries],
        }


@dataclass
class FilmstripStep:
    label: str
    action: Optional[Callable[[WoWSim], None]] = None
    ticks: int = 4
    dt: float = 0.05
    probe: Optional[Callable[[WoWSim], Dict[str, Any]]] = None


@dataclass
class FilmstripFrame:
    index: int
    label: str
    slug: str
    png_path: str
    sim_time: float
    wall_ms: float
    width: int
    height: int
    frame_count: int
    visible_fontstrings: int
    overlap_count: int
    overflow_count: int
    lua_errors: List[str]
    wc_problems: List[str]
    non_blank_coverage: float
    pixel_std: float
    mae_prev: float
    ssim_prev: float
    changed_ratio_prev: float
    max_abs_diff_prev: int
    is_duplicate: bool
    is_blank_flash: bool
    status: str  # "PASS", "WARN", "FAIL"
    state_trace: Dict[str, Any] = field(default_factory=dict)


@dataclass
class FilmstripReport:
    name: str
    out_dir: str
    filmstrip_png: str
    manifest_path: str
    total_frames: int
    unique_frames: int
    duplicate_frames: int
    blank_flashes: int
    transitions: int
    total_wall_ms: float
    ok: bool
    frames: List[FilmstripFrame]

    def to_dict(self) -> Dict[str, Any]:
        return {
            "name": self.name,
            "out_dir": self.out_dir,
            "filmstrip_png": self.filmstrip_png,
            "manifest_path": self.manifest_path,
            "total_frames": self.total_frames,
            "unique_frames": self.unique_frames,
            "duplicate_frames": self.duplicate_frames,
            "blank_flashes": self.blank_flashes,
            "transitions": self.transitions,
            "total_wall_ms": self.total_wall_ms,
            "ok": self.ok,
            "frames": [asdict(f) for f in self.frames],
        }


# ---------------------------------------------------------------------------
# Image metrics & exact SSIM / pixel diffing
# ---------------------------------------------------------------------------


def _slugify(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "_", text.lower()).strip("_") or "frame"


def capture_slug(screen: str, state: str) -> str:
    return f"{_slugify(screen)}__{_slugify(state)}"


def non_blank_metrics(img: Image.Image) -> Tuple[float, float]:
    """Return `(non_blank_coverage, pixel_std)` on an RGB view of `img`."""
    arr = np.asarray(img.convert("RGB"), dtype=np.float32)
    if arr.size == 0:
        return 0.0, 0.0
    std = float(arr.std(axis=(0, 1)).mean())
    h, w, _ = arr.shape
    border = np.concatenate(
        [arr[0, :, :], arr[h - 1, :, :], arr[:, 0, :], arr[:, w - 1, :]],
        axis=0,
    )
    bg = np.median(border, axis=0)
    diff = np.abs(arr - bg).max(axis=2)
    coverage = float((diff > 10.0).mean())
    return round(coverage, 4), round(std, 2)


def _box_mean_2d(img: np.ndarray, k: int) -> np.ndarray:
    """Exact O(H*W) 2D box filter using cumulative sums (valid region of size H-k+1 x W-k+1)."""
    h, w = img.shape
    if h < k or w < k:
        return np.array([[float(img.mean())]], dtype=np.float64)
    padded = np.zeros((h + 1, w + 1), dtype=np.float64)
    padded[1:, 1:] = img
    cs = padded.cumsum(axis=0).cumsum(axis=1)
    sums = cs[k:, k:] - cs[:-k, k:] - cs[k:, :-k] + cs[:-k, :-k]
    return sums / float(k * k)


def compute_ssim(arr_a: np.ndarray, arr_b: np.ndarray, window: int = 7) -> float:
    """Compute exact Wang et al. (2004) windowed luminance SSIM in [0, 1] using numpy."""
    ya = (0.299 * arr_a[:, :, 0] + 0.587 * arr_a[:, :, 1] + 0.114 * arr_a[:, :, 2]).astype(np.float64)
    yb = (0.299 * arr_b[:, :, 0] + 0.587 * arr_b[:, :, 1] + 0.114 * arr_b[:, :, 2]).astype(np.float64)
    if np.array_equal(ya, yb):
        return 1.0
    k = min(window, ya.shape[0], ya.shape[1])
    mu_a = _box_mean_2d(ya, k)
    mu_b = _box_mean_2d(yb, k)
    mu_a2 = mu_a * mu_a
    mu_b2 = mu_b * mu_b
    mu_ab = mu_a * mu_b
    sig_a2 = np.maximum(0.0, _box_mean_2d(ya * ya, k) - mu_a2)
    sig_b2 = np.maximum(0.0, _box_mean_2d(yb * yb, k) - mu_b2)
    sig_ab = _box_mean_2d(ya * yb, k) - mu_ab
    c1 = (0.01 * 255.0) ** 2
    c2 = (0.03 * 255.0) ** 2
    num = (2.0 * mu_ab + c1) * (2.0 * sig_ab + c2)
    den = (mu_a2 + mu_b2 + c1) * (sig_a2 + sig_b2 + c2)
    ssim_map = num / np.maximum(den, 1e-12)
    return float(max(0.0, min(1.0, ssim_map.mean())))


def _align_rgb(img_a: Image.Image, img_b: Image.Image) -> Tuple[np.ndarray, np.ndarray, bool]:
    a = np.asarray(img_a.convert("RGB"), dtype=np.int16)
    b = np.asarray(img_b.convert("RGB"), dtype=np.int16)
    if a.shape == b.shape:
        return a, b, False
    h = max(a.shape[0], b.shape[0])
    w = max(a.shape[1], b.shape[1])
    pa = np.zeros((h, w, 3), dtype=np.int16)
    pb = np.zeros((h, w, 3), dtype=np.int16)
    pa[: a.shape[0], : a.shape[1], :] = a
    pb[: b.shape[0], : b.shape[1], :] = b
    return pa, pb, True


def compare_images(img_a: Image.Image, img_b: Image.Image) -> Dict[str, Any]:
    """Compare two PIL images and return exact MAE, RMSE, changed ratio, max diff, and SSIM."""
    a, b, size_changed = _align_rgb(img_a, img_b)
    abs_diff = np.abs(a - b)
    max_channel_diff = abs_diff.max(axis=2)
    total_pixels = int(max_channel_diff.size)
    changed_pixels = int((max_channel_diff > 0).sum())
    mae = float(abs_diff.mean())
    rmse = float(math.sqrt(float(((a - b) ** 2).mean())))
    max_abs_diff = int(abs_diff.max()) if abs_diff.size else 0
    changed_ratio = float(changed_pixels / total_pixels) if total_pixels else 0.0
    ssim = compute_ssim(a.astype(np.float32), b.astype(np.float32))
    return {
        "mae": round(mae, 4),
        "rmse": round(rmse, 4),
        "max_abs_diff": max_abs_diff,
        "changed_pixels": changed_pixels,
        "total_pixels": total_pixels,
        "changed_ratio": round(changed_ratio, 6),
        "ssim": round(ssim, 6),
        "size_changed": size_changed,
        "_arr_a": a,
        "_arr_b": b,
    }


def make_diff_heatmap(arr_a: np.ndarray, arr_b: np.ndarray) -> Image.Image:
    """Create a clear visual diff image: dimmed reference with 4x amplified red/gold diff overlay."""
    diff = np.abs(arr_a - arr_b).max(axis=2).astype(np.float32)
    gray = (0.299 * arr_b[:, :, 0] + 0.587 * arr_b[:, :, 1] + 0.114 * arr_b[:, :, 2]) * 0.30
    out = np.stack([gray, gray, gray], axis=2)
    mask = diff > 0
    if mask.any():
        boost = np.clip(diff * 4.0, 64.0, 255.0)
        out[mask, 0] = boost[mask]
        out[mask, 1] = np.clip(boost[mask] * 0.38, 0.0, 220.0)
        out[mask, 2] = 28.0
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), mode="RGB")


# ---------------------------------------------------------------------------
# Pillow Contact Sheet / Filmstrip / Diff Sheet Composer
# ---------------------------------------------------------------------------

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
    if st in ("PASS", "IMPROVED"):
        return (34, 139, 78)
    if st in ("WARN", "DUP"):
        return (186, 128, 24)
    if st in ("FAIL", "REGRESSED", "BLANK", "REMOVED"):
        return (192, 46, 54)
    if st in ("CHANGED", "ADDED"):
        return (46, 118, 198)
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


def _render_filmstrip_sheet(
    items: Sequence[Tuple[FilmstripFrame, Image.Image]],
    out_path: Path,
    name: str,
    header_sub: str,
    cols: Optional[int] = None,
    thumb_w: int = 380,
    thumb_h: int = 265,
) -> None:
    n = max(1, len(items))
    if cols is None:
        cols = n if n <= 5 else min(5, math.ceil(n / 2))
    cols = max(1, min(cols, n))
    rows = max(1, math.ceil(n / cols))

    margin = 20
    gap = 16
    header_h = 66
    card_head_h = 34
    card_foot_h = 28
    card_pad = 10
    card_w = thumb_w + card_pad * 2
    card_h = card_head_h + thumb_h + card_foot_h + card_pad * 2

    canvas_w = margin * 2 + cols * card_w + (cols - 1) * gap
    canvas_h = header_h + margin * 2 + rows * card_h + (rows - 1) * gap
    canvas = Image.new("RGB", (canvas_w, canvas_h), (15, 19, 27))
    draw = ImageDraw.Draw(canvas)

    draw.rectangle((0, 0, canvas_w, header_h), fill=(22, 28, 40))
    draw.line((0, header_h - 1, canvas_w, header_h - 1), fill=(52, 66, 92), width=2)
    f_title = _load_font(20, bold=True)
    f_sub = _load_font(13, bold=False)
    f_card = _load_font(13, bold=True)
    f_pill = _load_font(11, bold=True)
    f_foot = _load_font(11, bold=False)

    draw.text((margin, 12), f"WoWSim Async Filmstrip — {name}", fill=(242, 232, 200), font=f_title)
    draw.text((margin, 40), header_sub, fill=(168, 180, 202), font=f_sub)

    for idx, (frame, img) in enumerate(items):
        r, c = divmod(idx, cols)
        cx = margin + c * (card_w + gap)
        cy = header_h + margin + r * (card_h + gap)
        badge = "BLANK" if frame.is_blank_flash else frame.status
        border_col = (52, 64, 86) if badge == "PASS" else _pill_color(badge)
        draw.rounded_rectangle(
            (cx, cy, cx + card_w, cy + card_h),
            radius=8,
            fill=(24, 30, 42),
            outline=border_col,
            width=2,
        )

        tx = cx + card_pad
        ty = cy + 8
        badge_w = _draw_pill(draw, cx + card_w - card_pad - 54, ty, badge, _pill_color(badge), font=f_pill)
        if frame.index > 0:
            delta_txt = "DUP" if frame.is_duplicate else f"Δ{frame.changed_ratio_prev * 100:.1f}%"
            delta_col = _pill_color("DUP") if frame.is_duplicate else _pill_color("CHANGED")
            db = draw.textbbox((0, 0), delta_txt, font=f_pill)
            dw = (db[2] - db[0]) + 16
            dx = cx + card_w - card_pad - max(54, badge_w) - 8 - dw
            _draw_pill(draw, dx, ty, delta_txt, delta_col, font=f_pill)
        else:
            dx = cx + card_w - card_pad - max(54, badge_w) - 8

        title_txt = f"#{frame.index:02d} {frame.label}"
        max_tw = max(60, dx - tx - 8)
        while len(title_txt) > 5 and draw.textlength(title_txt, font=f_card) > max_tw:
            title_txt = title_txt[:-2] + "…"
        draw.text((tx, ty + 2), title_txt, fill=(236, 240, 248), font=f_card)

        th_x = cx + card_pad
        th_y = cy + card_head_h + 4
        draw.rectangle((th_x, th_y, th_x + thumb_w, th_y + thumb_h), fill=(10, 12, 18))
        thumb = _fit_thumb(img, thumb_w, thumb_h)
        canvas.paste(thumb, (th_x + (thumb_w - thumb.width) // 2, th_y + (thumb_h - thumb.height) // 2))

        fy = th_y + thumb_h + 7
        foot = (
            f"t={frame.sim_time:.2f}s · {frame.wall_ms:.0f}ms · "
            f"ssim={frame.ssim_prev:.3f} · ovlp={frame.overlap_count} · cov={frame.non_blank_coverage * 100:.0f}%"
        )
        draw.text((tx, fy), foot, fill=(154, 168, 192), font=f_foot)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)


def _render_diff_sheet(
    rows: Sequence[Tuple[DiffEntry, Optional[Image.Image], Optional[Image.Image], Optional[Image.Image]]],
    out_path: Path,
    header_sub: str,
    thumb_w: int = 360,
    thumb_h: int = 245,
) -> None:
    margin = 20
    gap = 14
    header_h = 66
    f_title = _load_font(20, bold=True)
    f_sub = _load_font(13, bold=False)
    f_card = _load_font(13, bold=True)
    f_pill = _load_font(11, bold=True)
    f_col = _load_font(11, bold=True)

    if not rows:
        canvas_w, canvas_h = 920, 160
        canvas = Image.new("RGB", (canvas_w, canvas_h), (15, 19, 27))
        draw = ImageDraw.Draw(canvas)
        draw.rectangle((0, 0, canvas_w, header_h), fill=(22, 28, 40))
        draw.text((margin, 12), "WoWSim Storyboard Visual Diff", fill=(242, 232, 200), font=f_title)
        draw.text((margin, 40), header_sub, fill=(168, 180, 202), font=f_sub)
        draw.text((margin, header_h + 36), "All matched (screen, state) captures are pixel-identical.", fill=(120, 220, 156), font=_load_font(15, bold=True))
        out_path.parent.mkdir(parents=True, exist_ok=True)
        canvas.save(out_path)
        return

    card_head_h = 34
    col_lbl_h = 20
    card_pad = 10
    row_w = card_pad * 2 + thumb_w * 3 + gap * 2
    row_h = card_head_h + col_lbl_h + thumb_h + card_pad * 2
    canvas_w = margin * 2 + row_w
    canvas_h = header_h + margin * 2 + len(rows) * row_h + (len(rows) - 1) * gap

    canvas = Image.new("RGB", (canvas_w, canvas_h), (15, 19, 27))
    draw = ImageDraw.Draw(canvas)
    draw.rectangle((0, 0, canvas_w, header_h), fill=(22, 28, 40))
    draw.line((0, header_h - 1, canvas_w, header_h - 1), fill=(52, 66, 92), width=2)
    draw.text((margin, 12), "WoWSim Storyboard Visual Diff", fill=(242, 232, 200), font=f_title)
    draw.text((margin, 40), header_sub, fill=(168, 180, 202), font=f_sub)

    for idx, (entry, img_before, img_after, img_diff) in enumerate(rows):
        ry = header_h + margin + idx * (row_h + gap)
        border_col = _pill_color(entry.status)
        draw.rounded_rectangle(
            (margin, ry, margin + row_w, ry + row_h),
            radius=8,
            fill=(24, 30, 42),
            outline=border_col,
            width=2,
        )
        tx = margin + card_pad
        ty = ry + 8
        _draw_pill(draw, margin + row_w - card_pad - 86, ty, entry.status.upper(), border_col, font=f_pill)
        metrics_txt = (
            f"{entry.title} [{entry.state}]  —  "
            f"SSIM={entry.ssim:.4f} · MAE={entry.mae:.2f} · "
            f"changed={entry.changed_ratio * 100:.2f}% ({entry.changed_pixels}px)"
        )
        draw.text((tx, ty + 2), metrics_txt, fill=(236, 240, 248), font=f_card)

        labels = ("BEFORE", "AFTER", "PIXEL DIFF (4x)")
        imgs = (img_before, img_after, img_diff)
        col_y = ry + card_head_h + 2
        img_y = col_y + col_lbl_h
        for ci, (lbl, im) in enumerate(zip(labels, imgs)):
            cx = margin + card_pad + ci * (thumb_w + gap)
            draw.text((cx + 2, col_y + 2), lbl, fill=(168, 182, 206), font=f_col)
            draw.rectangle((cx, img_y, cx + thumb_w, img_y + thumb_h), fill=(10, 12, 18))
            if im is not None:
                th = _fit_thumb(im, thumb_w, thumb_h)
                canvas.paste(th, (cx + (thumb_w - th.width) // 2, img_y + (thumb_h - th.height) // 2))
            else:
                draw.text((cx + 14, img_y + thumb_h // 2 - 8), "(missing)", fill=(130, 140, 160), font=f_sub)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)


# ---------------------------------------------------------------------------
# Real Production Addon Seeding & Navigation Helpers (zero UI mocks!)
# ---------------------------------------------------------------------------


_STORYBOARD_POPULATE_LUA = r"""
-- Seed authentic Horde Market history, Harvest journal observations, and Chat log
-- strictly in production SavedVariables schemas so every addon runs its real code paths.
local now = GetServerTime()

-- 1. WowCompanionMarketDB (exact Market.lua schema)
WowCompanionMarketDB = WowCompanionMarketDB or {}
local itemPrices = {
	[8170]  = { base = 1435,   spread = 420,   vol = 1800 },
	[14047] = { base = 1190,   spread = 240,   vol = 2200 },
	[13468] = { base = 885000, spread = 95000, vol = 18 },
	[13452] = { base = 48000,  spread = 6500,  vol = 120 },
	[13444] = { base = 24500,  spread = 3200,  vol = 240 },
	[10620] = { base = 4200,   spread = 600,   vol = 600 },
	[12363] = { base = 485000, spread = 45000, vol = 24 },
	[15417] = { base = 85000,  spread = 12000, vol = 45 },
}
local times, histItems, latestItems = {}, {}, {}
for s = 32, 0, -1 do
	times[#times + 1] = now - s * 14400 - 1800
end
for id, spec in pairs(itemPrices) do
	local recs = {}
	for idx, st in ipairs(times) do
		local wave = math.sin(idx * 0.43 + id * 0.1) * spec.spread + math.cos(idx * 0.19) * (spec.spread * 0.35)
		local low = math.max(100, math.floor(spec.base + wave))
		local stock = math.max(5, math.floor(spec.vol * (0.7 + 0.4 * math.abs(math.cos(idx * 0.3 + id)))))
		local gone = math.max(1, math.floor(stock * (0.12 + 0.25 * math.abs(math.sin(idx * 0.65 + id)))))
		local eligible = math.max(gone, math.floor(stock * 0.6))
		recs[#recs + 1] = ("%d,%d,%d:%d,%d,%d,%d"):format(st, low, low, gone, eligible, stock, 14400)
	end
	histItems[id] = table.concat(recs, ";")
	local p = spec.base
	latestItems[id] = ("20,%d,3;20,%d,3;10,%d,2"):format(p * 20, math.floor(p * 1.06) * 20, math.floor(p * 1.12) * 10)
end
WowCompanionMarketDB.history = { Horde = { times = times, items = histItems } }
WowCompanionMarketDB.scans = { { house = "Horde", taken = times[#times], bands = 4, items = latestItems } }
WowCompanionMarketDB.where = { Horde = { map = 1454, x = 55, y = 63 } }
if WC and WC.Send then pcall(WC.Send, "MARKET_SCAN", WowCompanionMarketDB.scans[1]) end

-- 2. HarvestDB journal records (Orgrimmar 1454 + Silithus 1451)
HarvestCharacterDB = HarvestCharacterDB or { id = "Thrall-Dreamscythe" }
HarvestDB = HarvestDB or { on = true, seq = 1, chunks = {}, install = "wowsim-storyboard", manifest = {} }
local recs = {
	{ kind = "session", schema = (Harvest and Harvest.SCHEMA) or 31, time = now - 1440,
		character = "Thrall-Dreamscythe", faction = "Horde", class = 7, race = 2, level = 60,
		instance = "none", start = "login",
		nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1",
		nameplateShowEnemyMinus = "1", nameplateShowAll = "1",
		nameplateShowOffscreen = "1", nameplateMaxDistance = "45" },
	{ kind = "unit", t = 10, via = "target", npc = 3313, level = 50, reaction = 5, map = 1454, x = 500, y = 620, ctype = 7 },
	{ kind = "vendor", t = 12, npc = 3313, map = 1454, x = 500, y = 620, hid = 0, reaction = 5, repair = false,
		rows = { { item = 13444, price = 1200, stack = 1, stock = -1, usable = true }, { item = 8170, price = 500, stack = 1, stock = -1, usable = true } } },
	{ kind = "unit", t = 14, via = "target", npc = 3315, level = 50, reaction = 5, map = 1454, x = 540, y = 660, ctype = 7 },
	{ kind = "vendor", t = 15, npc = 3315, map = 1454, x = 540, y = 660, hid = 0, reaction = 5, repair = true,
		rows = { { item = 8170, price = 500, stack = 1, stock = -1, usable = true } } },
	{ kind = "unit", t = 16, via = "target", npc = 8719, level = 55, reaction = 5, map = 1454, x = 550, y = 630, ctype = 7 },
	{ kind = "interaction", t = 16, what = "auction", src = "npc", id = 8719, map = 1454, x = 550, y = 630 },
	{ kind = "interaction", t = 17, what = "mail", src = "object", id = 142094, map = 1454, x = 510, y = 660 },
	{ kind = "unit", t = 18, via = "target", npc = 3310, level = 55, reaction = 5, map = 1454, x = 450, y = 640, ctype = 7 },
	{ kind = "interaction", t = 18, what = "taxi", src = "npc", id = 3310, map = 1454, x = 450, y = 640 },
	{ kind = "unit", t = 19, via = "target", npc = 6929, level = 50, reaction = 5, map = 1454, x = 540, y = 680, ctype = 7 },
	{ kind = "interaction", t = 19, what = "inn", src = "npc", id = 6929, map = 1454, x = 540, y = 680 },
	{ kind = "unit", t = 20, via = "target", npc = 3365, level = 55, reaction = 5, map = 1454, x = 620, y = 450, ctype = 7 },
	{ kind = "trainer", t = 20, npc = 3365, map = 1454, x = 620, y = 450, filtered = false, hid = 0, reaction = 5, type = "TRADESKILL",
		rows = { { spell = 10662, cost = 5000, level = 40, state = "available", item = 8345 } } },
	{ kind = "unit", t = 22, via = "target", npc = 3342, level = 50, reaction = 5, map = 1454, x = 480, y = 530, ctype = 7 },
	{ kind = "vendor", t = 22, npc = 3342, map = 1454, x = 480, y = 530, hid = 0, reaction = 5, repair = false,
		rows = { { item = 13468, price = 2500, stack = 1, stock = -1, usable = true } } },
	{ kind = "unit", t = 30, via = "target", npc = 11737, level = 58, reaction = 2, map = 1451, x = 440, y = 520, ctype = 1 },
	{ kind = "kill", t = 35, k = 1, npc = 11737, group = 0, map = 1451, x = 440, y = 520 },
	{ kind = "loot", t = 36, window = "corpse", src = "npc", id = 11737, k = 1, group = 0, map = 1451, x = 440, y = 520,
		copper = 425, items = { [8170] = 2, [14047] = 1, [13468] = 1 } },
	{ kind = "loot", t = 40, window = "skin", src = "npc", id = 11737, k = 1, group = 0, map = 1451, x = 440, y = 520,
		copper = 0, items = { [8170] = 1 } },
	{ kind = "offer", t = 45, src = "npc", id = 3313, window = "quest", hid = 0,
		rows = { { quest = 8318, state = "available" } } },
	{ kind = "recipes", t = 50, line = 165, rank = 300, filtered = false,
		rows = { { spell = 10662, ready = 1 } } },
}
local stepT = 60
for gx = 460, 600, 35 do
	for gy = 560, 680, 35 do
		stepT = stepT + 2
		recs[#recs + 1] = { kind = "at", t = stepT, map = 1454, x = gx, y = gy }
	end
end
if Harvest and Harvest.Model and Harvest.Model.Line then
	local lines = {}
	for _, r in ipairs(recs) do
		local ok, line = pcall(Harvest.Model.Line, r, r.t or 0)
		if ok and type(line) == "string" and line ~= "" then
			lines[#lines + 1] = line
		end
	end
	if #lines > 0 then
		HarvestDB.chunks = { table.concat(lines, "\n") }
		HarvestDB.seq = 1
	end
end
if HarvestChecklist and HarvestChecklist.Read then
	pcall(HarvestChecklist.Read)
end

-- 3. Seed realistic Agent chat transcript
WowCompanionAgentDB = WowCompanionAgentDB or {}
WowCompanionAgentDB.context = { [""] = { tokens = 38400, window = 200000 } }
WowCompanionAgentDB.log = {
	{ who = "you", at = now - 240, text = "Check Black Lotus and Rugged Leather prices on Horde AH and prep my raid supplies." },
	{ who = "claude", at = now - 210, engine = "Claude Opus", text = "Black Lotus is 88g 50s on Horde AH (18 listed) and Rugged Leather is 14s 35c (1,800 listed)." },
	{ who = "claude", at = now - 210, continued = true, text = "Best next steps in Orgrimmar:" },
	{ who = "claude", at = now - 210, continued = true, text = "- Post your bag stacks from Counter > Sell." },
	{ who = "claude", at = now - 210, continued = true, text = "- Collect your pending auction payouts from the Mailbox." },
	{ who = "you", at = now - 90, text = "Show me the live Raid Prep panel with summary, facts, plan, and comparison table." },
	{ who = "claude", at = now - 75, engine = "Claude Opus", text = "Opened your live Orgrimmar Prep panel on the right pane." },
}
"""


_MARKET_ONLY_SEED_LUA = r"""
local now = GetServerTime()
WowCompanionMarketDB = WowCompanionMarketDB or {}
local itemPrices = {
	[8170]  = { base = 1435,   spread = 420,   vol = 1800 },
	[14047] = { base = 1190,   spread = 240,   vol = 2200 },
	[13468] = { base = 885000, spread = 95000, vol = 18 },
	[12363] = { base = 485000, spread = 45000, vol = 24 },
	[15417] = { base = 85000,  spread = 12000, vol = 45 },
}
local times, histItems, latestItems = {}, {}, {}
for s = 20, 0, -1 do
	times[#times + 1] = now - s * 14400 - 1800
end
for id, spec in pairs(itemPrices) do
	local recs = {}
	for idx, st in ipairs(times) do
		local low = math.max(100, math.floor(spec.base + math.sin(idx * 0.4) * spec.spread))
		recs[#recs + 1] = ("%d,%d,%d:%d,%d,%d,%d"):format(st, low, low, 10, 40, spec.vol, 14400)
	end
	histItems[id] = table.concat(recs, ";")
	local p = spec.base
	latestItems[id] = ("20,%d,3;10,%d,3"):format(p * 20, math.floor(p * 1.08) * 10)
end
WowCompanionMarketDB.history = { Horde = { times = times, items = histItems } }
WowCompanionMarketDB.scans = { { house = "Horde", taken = times[#times], bands = 4, items = latestItems } }
WowCompanionMarketDB.where = { Horde = { map = 1454, x = 55, y = 63 } }
if WC and WC.Send then pcall(WC.Send, "MARKET_SCAN", WowCompanionMarketDB.scans[1]) end
"""


def _configure_window(sim: WoWSim, window_size: str = "medium") -> None:
    idx, w, h = WINDOW_SIZE_PRESETS.get(window_size.lower(), WINDOW_SIZE_PRESETS["medium"])
    sim.open_companion("Compendium")
    sim.lua.execute(
        f"""
        local w = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
        if w then
            WowCompanionAgentDB = WowCompanionAgentDB or {{}}
            WowCompanionAgentDB.windowSize = {idx}
            w:SetSize({w}, {h})
            w:ClearAllPoints()
            w:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
            if WC.Window and WC.Window.LayoutRoom then pcall(WC.Window.LayoutRoom, w) end
            if WC.Window and WC.Window.RefreshTabs then pcall(WC.Window.RefreshTabs, w) end
            TRIGGER(w, "OnSizeChanged", {w}, {h})
        end
        """,
        name="@sb_window_size.lua",
    )
    sim.tick(0.05, frames=4)


def _pick_real_recipe_id(sim: WoWSim) -> int:
    """Return a real recipe spell ID present in `HarvestChecklist.Recipes`."""
    rid = sim.lua.eval(
        r"""(function()
            local R = HarvestChecklist and HarvestChecklist.Recipes
            if type(R) ~= "table" then return nil end
            if R[10662] then return 10662 end
            if R[2152] then return 2152 end
            local best = nil
            for id in pairs(R) do
                if type(id) == "number" and (not best or id < best) then best = id end
            end
            return best
        end)()"""
    )
    return int(rid) if rid is not None else 10662


def _pump_harvest_read(sim: WoWSim, max_frames: int = 120) -> None:
    """Pump HarvestChecklist.Read() inside Lua (zero redundant full-tree Python layout solves)."""
    sim.lua.execute(
        f"""
        for _ = 1, {int(max_frames)} do
            TICK(1/60, true)
            if WC and WC.Motion and WC.Motion.Step then WC.Motion.Step(1/60) end
            if HarvestChecklist and HarvestChecklist.LoadLog and HarvestChecklist.LoadLog.read
                and HarvestChecklist.LoadLog.read.ended then
                break
            end
        end
        """,
        name="@sb_pump_harvest.lua",
    )


def _open_screen(sim: WoWSim, screen: str, recipe_id: int = 10662) -> None:
    """Navigate the live WoWSim companion window to a real production addon screen."""
    sim.lua.execute("if GameTooltip then GameTooltip:Hide() end", name="@sb_clear_tip.lua")

    if screen == "compendium:home":
        sim.lua.execute(
            r"""
            if WC.Panel and WC.Panel.Close then pcall(WC.Panel.Close, "") end
            WC.Companion.ShowTab("Compendium")
            local P = HarvestChecklist.BookPlaces
            WC.Companion.Open("compendium", P.home())
            """,
            name="@sb_comp_home.lua",
        )
    elif screen == "compendium:item":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Compendium")
            WC.Companion.Open("thing", "item:13468")
            """,
            name="@sb_comp_item.lua",
        )
    elif screen == "compendium:npc":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Compendium")
            WC.Companion.Open("thing", "npc:11737")
            """,
            name="@sb_comp_npc.lua",
        )
    elif screen == "compendium:recipe":
        sim.lua.execute(
            f"""
            WC.Companion.ShowTab("Compendium")
            WC.Companion.Open("thing", "recipe:{int(recipe_id)}")
            """,
            name="@sb_comp_recipe.lua",
        )
    elif screen == "compendium:zone":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Compendium")
            local P = HarvestChecklist.BookPlaces
            WC.Companion.Open("compendium", P.list("zone", 1454, "Orgrimmar"))
            """,
            name="@sb_comp_zone.lua",
        )
    elif screen == "compendium:quest":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Compendium")
            WC.Companion.Open("thing", "quest:8318")
            """,
            name="@sb_comp_quest.lua",
        )
    elif screen == "counter:front":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Counter")
            WC.Companion.Open("counter", { kind = "front" })
            """,
            name="@sb_counter_front.lua",
        )
    elif screen == "counter:sell":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Counter")
            WC.Companion.Open("counter", { kind = "sell" })
            """,
            name="@sb_counter_sell.lua",
        )
    elif screen == "counter:posts":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Counter")
            WC.Companion.Open("counter", { kind = "posts" })
            """,
            name="@sb_counter_posts.lua",
        )
    elif screen == "mailbox:inbox":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Counter")
            WC.Companion.Open("counter", { kind = "inbox" })
            """,
            name="@sb_mailbox_inbox.lua",
        )
    elif screen == "errands:front":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Errands")
            WC.Companion.Open("errands", { kind = "front" })
            """,
            name="@sb_errands_front.lua",
        )
    elif screen == "agent:chat":
        sim.lua.execute(
            r"""
            if WC.Panel and WC.Panel.Close then pcall(WC.Panel.Close, "") end
            WC.Companion.ShowTab("Chat")
            if WC.Transcript and WC.Transcript.Redraw then pcall(WC.Transcript.Redraw) end
            """,
            name="@sb_agent_chat.lua",
        )
    elif screen == "agent:panel":
        sim.lua.execute(
            r"""
            WC.Companion.ShowTab("Chat")
            if WC.Transcript and WC.Transcript.Redraw then pcall(WC.Transcript.Redraw) end
            local w = WC.Companion and WC.Companion.window and WC.Companion.window()
            if w and WC.Window and WC.Window.LayoutRoom then pcall(WC.Window.LayoutRoom, w) end
            """,
            name="@sb_agent_panel.lua",
        )
    else:
        raise ValueError(f"Unknown storyboard screen: {screen!r}")

    if not sim.mouse_mode:
        sim.lua.execute(
            r"""
            local w = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
            if w and w:IsShown() and GamepadMode and GamepadMode.FrameControlsManager then
                GamepadMode.FrameControlsManager:SetFocus(w)
            end
            """,
            name="@sb_focus_lit.lua",
        )
    sim.tick(0.05, frames=14, sync_layout=False)


def _panel_v2_spec() -> Dict[str, Any]:
    """Rich Panel v2 spec exercising summary, facts, plan, and table sections."""
    return {
        "title": "Orgrimmar Raid Prep",
        "lead": "Live market & errands snapshot over FSB2",
        "sections": [
            {
                "kind": "summary",
                "label": "Overview",
                "items": [
                    {"label": "Bag Value", "value": "342g 15s", "tone": "good"},
                    {"label": "Inbox Gold", "value": "7g 75s", "tone": "gold"},
                    {"label": "Ready", "value": "3/4", "sub": "Steps"},
                ],
            },
            {
                "kind": "facts",
                "label": "Horde Auction House",
                "rows": [
                    {"label": "Black Lotus", "kind": "money", "copper": 885000},
                    {"label": "Rugged Leather", "kind": "money", "copper": 1435},
                    {"label": "Active Posts", "kind": "count", "n": 2},
                ],
            },
            {
                "kind": "plan",
                "label": "Checklist",
                "steps": [
                    {"id": "scan", "label": "Scan Horde AH prices", "state": "done"},
                    {"id": "post", "label": "Post Black Lotus & Devilsaur Leather", "state": "running"},
                    {"id": "mail", "label": "Collect auction payouts from Mailbox", "state": "queued"},
                ],
            },
            {
                "kind": "table",
                "label": "Bag Stock",
                "columns": [
                    {"title": "Item", "align": "left"},
                    {"title": "Qty", "align": "right"},
                    {"title": "AH Floor", "align": "right"},
                ],
                "rows": [
                    {"id": "lotus", "cells": ["Black Lotus", "3", "88g 50s"]},
                    {"id": "leather", "cells": ["Rugged Leather", "20", "14s 35c"]},
                    {"id": "crystal", "cells": ["Arcane Crystal", "2", "48g 50s"]},
                ],
            },
        ],
    }


def _capture_one(
    sim: WoWSim,
    screen: str,
    state: str,
    frames_dir: Path,
    crop_window: bool = True,
    pad: int = 16,
    notes: str = "",
) -> Tuple[CaptureEntry, Image.Image]:
    t0 = time.perf_counter()
    err_start = len(sim.lua_errors)
    prob_start = len(sim.wc_problems)

    slug = capture_slug(screen, state)
    png_file = frames_dir / f"{slug}.png"
    img = sim.render_ui(png_file, crop_window=crop_window, pad=pad)
    audit = sim.audit_layout()

    wall_ms = round((time.perf_counter() - t0) * 1000.0, 1)
    frame_count = int(sim.lua.eval("#FRAMES"))
    coverage, pstd = non_blank_metrics(img)

    new_errors = sim.lua_errors[err_start:]
    new_problems = sim.wc_problems[prob_start:]
    ovlp = int(audit.get("overlap_count", 0))
    ovfl = int(audit.get("overflow_count", 0))
    vfs = int(audit.get("visible_fontstrings", 0))

    if new_errors or new_problems or ovlp > 0 or ovfl > 0 or pstd <= 1.0 or coverage <= 0.01:
        status = "FAIL"
    elif vfs == 0:
        status = "WARN"
    else:
        status = "PASS"

    entry = CaptureEntry(
        screen=screen,
        state=state,
        slug=slug,
        title=SCREEN_TITLES.get(screen, screen),
        png_path=f"frames/{slug}.png",
        width=img.width,
        height=img.height,
        wall_ms=wall_ms,
        frame_count=frame_count,
        visible_fontstrings=vfs,
        overlap_count=ovlp,
        overflow_count=ovfl,
        overlaps=list(audit.get("overlaps", [])),
        overflows=list(audit.get("overflows", [])),
        lua_errors=list(new_errors),
        wc_problems=list(new_problems),
        non_blank_coverage=coverage,
        pixel_std=pstd,
        status=status,
        notes=notes,
    )
    return entry, img


def _matches_filter(screen: str, state: str, filters: Optional[Sequence[str]]) -> bool:
    if not filters:
        return True
    full = f"{screen}:{state}".lower()
    sc = screen.lower()
    fam = sc.split(":", 1)[0]
    for raw in filters:
        f = raw.strip().lower()
        if not f:
            continue
        if f in (full, sc, fam) or f == f"{sc}/{state}".lower():
            return True
    return False


# ---------------------------------------------------------------------------
# 1. All-Screens x All-States Storyboard Generator
# ---------------------------------------------------------------------------


def generate_storyboard(
    out_dir: Union[str, Path],
    screens: Optional[Sequence[str]] = None,
    mode: str = "controller",
    window_size: str = "medium",
    screen_w: int = 1280,
    screen_h: int = 800,
    cols: int = 4,
    crop_window: bool = True,
    mutate_hook: Optional[Callable[[WoWSim, str], None]] = None,
) -> StoryboardReport:
    """Boot real addons in `WoWSim(enable_ui=True)` and capture all `(screen, state)` pairs.

    Args:
        out_dir: Destination directory for `frames/*.png`, `storyboard.png`, and `storyboard.json`.
        screens: Optional filter list (e.g. `["compendium", "counter:sell"]` or `["agent:panel:live_v2"]`).
        mode: `"controller"` or `"mouse"`.
        window_size: `"small"`, `"medium"`, or `"large"`.
        mutate_hook: Optional `(sim, phase)` hook invoked at `"phase1_cold"` and `"phase2_populated"`
            (useful for deterministic A/B visual diff verification).
    """
    t_start = time.perf_counter()
    out_path = Path(out_dir)
    frames_dir = out_path / "frames"
    frames_dir.mkdir(parents=True, exist_ok=True)

    wanted = {pair for pair in STORYBOARD_ORDER if _matches_filter(pair[0], pair[1], screens)}
    if not wanted:
        raise ValueError(f"No storyboard (screen, state) entries matched filter {screens!r}")

    sim = WoWSim(
        screen_w=screen_w,
        screen_h=screen_h,
        mouse_mode=(mode.strip().lower() == "mouse"),
        enable_ui=True,
    )
    sim.link.connect(pump=False)
    boot_rep = sim.boot()
    sim.link.connect(pump=True)
    _configure_window(sim, window_size=window_size)
    boot_ms = round((time.perf_counter() - t_start) * 1000.0, 1)

    captured: Dict[Tuple[str, str], Tuple[CaptureEntry, Image.Image]] = {}

    def want(sc: str, st: str) -> bool:
        return (sc, st) in wanted

    def take(sc: str, st: str, notes: str = "", recipe_id: int = 10662) -> None:
        if not want(sc, st):
            return
        _open_screen(sim, sc, recipe_id=recipe_id)
        captured[(sc, st)] = _capture_one(sim, sc, st, frames_dir, crop_window=crop_window, notes=notes)

    # ---- Phase 1: Genuine Empty / Cold / Loading states before world population ----
    if mutate_hook is not None:
        mutate_hook(sim, "phase1_cold")

    # Errands empty (no errands added yet)
    take("errands:front", "empty", notes="No active errands")

    # Mailbox empty (open mailbox with 0 letters)
    if want("mailbox:inbox", "empty"):
        sim.open_mailbox()
        sim.tick(0.05, frames=3)
        take("mailbox:inbox", "empty", notes="Mailbox open, 0 letters")
        sim.close_mailbox()

    # Counter front empty (away from AH, 0 listings)
    take("counter:front", "empty", notes="Away from AH, no listings")

    # Counter posts empty & Sell empty (at AH with 0 listings and only Hearthstone in bag)
    if want("counter:posts", "empty") or want("counter:sell", "empty"):
        sim.open_ah()
        sim.tick(0.05, frames=3)
        take("counter:posts", "empty", notes="At AH, 0 active posts")
        take("counter:sell", "empty", notes="No sellable bag items")
        sim.close_ah()

    # Cold/loading states with genuinely uncached items (cached=False -> GetItemInfo returns nil)
    if want("compendium:item", "cold") or want("counter:sell", "loading"):
        sim.register_item(13468, "Black Lotus", quality=2, ilvl=60, vendor_price=2500, icon=134207, cached=False)
        sim.register_item(15417, "Devilsaur Leather", quality=2, ilvl=55, vendor_price=1500, icon=134252, cached=False)
        sim.register_item(12363, "Arcane Crystal", quality=2, ilvl=58, vendor_price=2500, icon=134109, cached=False)
        take("compendium:item", "cold", notes="Uncached item 13468 before GET_ITEM_INFO_RECEIVED")

        if want("counter:sell", "loading"):
            sim.add_bag_item(13468, count=3)
            sim.add_bag_item(15417, count=8)
            sim.add_bag_item(12363, count=2)
            sim.world.ah_search_defer = True
            sim.open_ah()
            sim.tick(0.05, frames=4)
            take("counter:sell", "loading", notes="Bag items uncached/unpriced while AH searches pending")
            sim.close_ah()
            sim.world.ah_search_defer = False

    # ---- Phase 2: Populated / Active / Live states via real WorldState + LinkBridge ----
    need_phase2 = any(st not in ("empty", "cold", "loading") for (_, st) in wanted)
    if need_phase2:
        # Register & cache rich Classic items
        sim.register_item(8170, "Rugged Leather", quality=1, ilvl=50, vendor_price=500, icon=134256, cached=True)
        sim.register_item(14047, "Runecloth", quality=1, ilvl=50, vendor_price=400, icon=132903, cached=True)
        sim.register_item(13468, "Black Lotus", quality=2, ilvl=60, vendor_price=2500, icon=134207, cached=False)
        sim.register_item(15417, "Devilsaur Leather", quality=2, ilvl=55, vendor_price=1500, icon=134252, cached=False)
        sim.register_item(12363, "Arcane Crystal", quality=2, ilvl=58, vendor_price=2500, icon=134109, cached=False)
        sim.register_item(13452, "Elixir of the Mongoose", quality=1, ilvl=58, vendor_price=1250, icon=134812, cached=True)
        sim.register_item(13444, "Major Mana Potion", quality=1, ilvl=55, vendor_price=1200, icon=134856, cached=True)
        sim.deliver_item_info(13468)
        sim.deliver_item_info(15417)
        sim.deliver_item_info(12363)

        # Ensure rich bag contents without duplicating slots already added in phase 1
        existing_ids = {bs.item_id for bag in sim.world.bags.values() for bs in bag.values()}
        for iid, cnt in ((8170, 20), (14047, 20), (13468, 3), (15417, 8), (12363, 2)):
            if iid not in existing_ids:
                sim.add_bag_item(iid, count=cnt)

        sim.set_money(482_1540)
        sim.move_to(1454, 0.52, 0.64, facing=0.9, zone="Orgrimmar", subzone="Valley of Strength")

        # Seed Market DB + Harvest DB + Agent chat transcript
        sim.lua.execute(_STORYBOARD_POPULATE_LUA, name="@sb_populate.lua")
        _pump_harvest_read(sim)

        # Active quest 8318 with partial objective progress
        sim.accept_quest(8318, "Secret Communication", objectives=[("Encrypted Twilight Texts", 10)], level=60)
        sim.update_quest_objective(8318, 0, 6)

        # Real AH competitor + owned listings
        sim.open_ah()
        sim.seed_ah_listings([
            AuctionListing(1001, 13468, 1, 840000, 885000, seller="HerbMaster"),
            AuctionListing(1002, 13468, 1, 860000, 910000, seller="LotusKing"),
            AuctionListing(1003, 8170, 20, 26000, 28700, seller="Skinner"),
            AuctionListing(1004, 15417, 2, 160000, 170000, seller="CraterFarm"),
            AuctionListing(1005, 12363, 1, 460000, 485000, seller="ThoriumMiner"),
            AuctionListing(1006, 14047, 20, 22000, 23800, seller="ClothVendor"),
            AuctionListing(2001, 8170, 20, 27000, 29000, seller=sim.world.player_name, is_owner=True),
            AuctionListing(2002, 14047, 20, 22000, 24000, seller=sim.world.player_name, is_owner=True),
        ])
        sim.deliver_ah_searches()
        sim.fire_event("OWNED_AUCTIONS_UPDATED")
        sim.tick(0.05, frames=6, sync_layout=False)

        # Real Mailbox letters
        sim.open_mailbox()
        sim.receive_mail("Auction House", "Auction successful: Rugged Leather (20)", money=27550)
        sim.receive_mail("Auction House", "Auction won: Black Lotus", items=[(13468, 1)])
        sim.receive_mail("Thrag", "Raid consumables for BWL", money=50000, items=[(13452, 5)])
        sim.tick(0.05, frames=4)

        # Real Errands plan
        sim.lua.execute(
            r"""
            if WC.Errands and WC.Errands.Add then
                local now = GetServerTime()
                pcall(WC.Errands.Add, {
                    plan = "Orgrimmar Prep", step = 1,
                    text = "Scan Horde AH & post Rugged Leather",
                    place = { map = 1454, x = 55, y = 63, name = "Auctioneer Thathung" },
                    done = { scanned = { house = "Horde", after = now + 60 } },
                })
                pcall(WC.Errands.Add, {
                    plan = "Orgrimmar Prep", step = 2,
                    text = "Collect sales from Valley of Strength Mailbox",
                    place = { map = 1454, x = 51, y = 66, name = "Orgrimmar Mailbox" },
                    done = { have = { item = 13468, count = 5 } },
                })
                pcall(WC.Errands.Add, {
                    plan = "Orgrimmar Prep", step = 3,
                    text = "Gather Rugged Leather for raid kits",
                    place = { map = 1451, x = 44, y = 52, name = "Stonelash Flayer" },
                    done = { have = { item = 8170, count = 40 } },
                })
                if WC.Errands.SetTracker then pcall(WC.Errands.SetTracker, false) end
            end
            """,
            name="@sb_errands.lua",
        )
        sim.tick(0.05, frames=4)

        if mutate_hook is not None:
            mutate_hook(sim, "phase2_populated")

        recipe_id = _pick_real_recipe_id(sim)

        # Compendium populated captures
        take("compendium:home", "populated", notes="Orgrimmar home + walked grid + nearby services")
        take("compendium:item", "populated", notes="Cached Black Lotus + market history + Harvest sources")
        take("compendium:npc", "populated", notes="Stonelash Flayer (Silithus) drops & kills")
        take("compendium:recipe", "populated", notes=f"Recipe spell:{recipe_id}", recipe_id=recipe_id)
        take("compendium:zone", "populated", notes="Orgrimmar zone directory")
        take("compendium:quest", "populated", notes="Active quest 8318 (6/10 objectives)")

        # Counter & Mailbox populated captures
        take("counter:front", "populated", notes="At Horde AH with active gold & listings")
        take("counter:sell", "populated", notes="Cached bag items with resolved Horde AH prices")
        take("counter:posts", "populated", notes="2 active owned auctions")
        take("mailbox:inbox", "populated", notes="3 letters with gold & item attachments")

        # Errands active capture
        take("errands:front", "active", notes="3-step Orgrimmar Prep plan")

        # Agent Chat transcript capture (panel closed)
        take("agent:chat", "transcript", notes="Real WowCompanionAgentDB.log turns")

        # Agent live Panel v2 capture (streamed over real FSB2 kind=2!)
        if want("agent:panel", "live_v2"):
            _open_screen(sim, "agent:chat")
            sim.link.connect(pump=True)
            sim.link.stream_panel(slot="", spec=_panel_v2_spec(), lead=0, attempt=0)
            sim.tick(0.05, frames=12, sync_layout=False)
            take("agent:panel", "live_v2", notes="FSB2 kind=2 live Panel v2 (summary/facts/plan/table)")

    # Assemble entries in canonical logical order
    ordered_pairs: List[Tuple[CaptureEntry, Image.Image]] = [
        captured[pair] for pair in STORYBOARD_ORDER if pair in captured
    ]
    entries = [e for e, _ in ordered_pairs]
    passed = sum(1 for e in entries if e.status == "PASS")
    warned = sum(1 for e in entries if e.status == "WARN")
    failed = sum(1 for e in entries if e.status == "FAIL")
    if boot_rep.lua_errors or boot_rep.wc_problems:
        failed += 1

    total_wall_ms = round((time.perf_counter() - t_start) * 1000.0, 1)
    sheet_path = out_path / "storyboard.png"
    manifest_path = out_path / "storyboard.json"

    header_sub = (
        f"{len(entries)} captures  |  PASS {passed} · WARN {warned} · FAIL {failed}  |  "
        f"mode={mode} · size={window_size} ({screen_w}x{screen_h})  |  "
        f"boot {boot_ms:.0f}ms · total {total_wall_ms:.0f}ms"
    )
    _render_contact_sheet(
        ordered_pairs,
        sheet_path,
        header_title="WoWSim All-Screens x All-States Storyboard",
        header_sub=header_sub,
        cols=cols,
    )

    report = StoryboardReport(
        out_dir=str(out_path),
        contact_sheet=str(sheet_path),
        manifest_path=str(manifest_path),
        total=len(entries),
        passed=passed,
        warned=warned,
        failed=failed,
        boot_ms=boot_ms,
        total_wall_ms=total_wall_ms,
        screen_w=screen_w,
        screen_h=screen_h,
        mode=mode,
        window_size=window_size,
        entries=entries,
        ok=(failed == 0),
    )
    manifest_path.write_text(json.dumps(report.to_dict(), indent=2), encoding="utf-8")
    return report


# ---------------------------------------------------------------------------
# 2. Storyboard Visual Diffing
# ---------------------------------------------------------------------------


def diff_storyboards(
    before_dir: Union[str, Path],
    after_dir: Union[str, Path],
    out_dir: Union[str, Path],
    include_identical_in_sheet: bool = False,
) -> DiffReport:
    """Compare two storyboard directories pixel-by-pixel + layout audit and build `diff_sheet.png`."""
    b_dir = Path(before_dir)
    a_dir = Path(after_dir)
    o_dir = Path(out_dir)
    o_dir.mkdir(parents=True, exist_ok=True)

    b_manifest = json.loads((b_dir / "storyboard.json").read_text(encoding="utf-8"))
    a_manifest = json.loads((a_dir / "storyboard.json").read_text(encoding="utf-8"))

    b_map: Dict[Tuple[str, str], Dict[str, Any]] = {
        (e["screen"], e["state"]): e for e in b_manifest.get("entries", [])
    }
    a_map: Dict[Tuple[str, str], Dict[str, Any]] = {
        (e["screen"], e["state"]): e for e in a_manifest.get("entries", [])
    }

    # Preserve canonical ordering then any extra keys
    all_keys: List[Tuple[str, str]] = []
    seen = set()
    for pair in STORYBOARD_ORDER:
        if pair in b_map or pair in a_map:
            all_keys.append(pair)
            seen.add(pair)
    for pair in list(b_map.keys()) + list(a_map.keys()):
        if pair not in seen:
            all_keys.append(pair)
            seen.add(pair)

    entries: List[DiffEntry] = []
    sheet_rows: List[Tuple[DiffEntry, Optional[Image.Image], Optional[Image.Image], Optional[Image.Image]]] = []

    for screen, state in all_keys:
        be = b_map.get((screen, state))
        ae = a_map.get((screen, state))
        slug = capture_slug(screen, state)
        title = (ae or be or {}).get("title") or SCREEN_TITLES.get(screen, screen)

        if be is None and ae is not None:
            a_png = a_dir / ae["png_path"]
            img_a = Image.open(a_png).convert("RGB") if a_png.is_file() else None
            de = DiffEntry(
                screen=screen, state=state, slug=slug, title=title, status="added",
                mae=255.0, rmse=255.0, max_abs_diff=255, changed_pixels=0, total_pixels=0,
                changed_ratio=1.0, ssim=0.0, size_changed=True,
                after_status=ae.get("status"),
                after_overlaps=int(ae.get("overlap_count", 0)),
                after_overflows=int(ae.get("overflow_count", 0)),
                after_lua_errors=len(ae.get("lua_errors", [])),
                after_png=str(a_png),
            )
            entries.append(de)
            sheet_rows.append((de, None, img_a, None))
            continue

        if ae is None and be is not None:
            b_png = b_dir / be["png_path"]
            img_b = Image.open(b_png).convert("RGB") if b_png.is_file() else None
            de = DiffEntry(
                screen=screen, state=state, slug=slug, title=title, status="removed",
                mae=255.0, rmse=255.0, max_abs_diff=255, changed_pixels=0, total_pixels=0,
                changed_ratio=1.0, ssim=0.0, size_changed=True,
                before_status=be.get("status"),
                before_overlaps=int(be.get("overlap_count", 0)),
                before_overflows=int(be.get("overflow_count", 0)),
                before_lua_errors=len(be.get("lua_errors", [])),
                before_png=str(b_png),
            )
            entries.append(de)
            sheet_rows.append((de, img_b, None, None))
            continue

        assert be is not None and ae is not None
        b_png = b_dir / be["png_path"]
        a_png = a_dir / ae["png_path"]
        img_b = Image.open(b_png).convert("RGB")
        img_a = Image.open(a_png).convert("RGB")
        cmp = compare_images(img_b, img_a)

        b_st = str(be.get("status", "PASS"))
        a_st = str(ae.get("status", "PASS"))
        b_ovlp, a_ovlp = int(be.get("overlap_count", 0)), int(ae.get("overlap_count", 0))
        b_ovfl, a_ovfl = int(be.get("overflow_count", 0)), int(ae.get("overflow_count", 0))
        b_errs, a_errs = len(be.get("lua_errors", [])), len(ae.get("lua_errors", []))

        regressed = (
            (b_st != "FAIL" and a_st == "FAIL")
            or (a_ovlp > b_ovlp)
            or (a_ovfl > b_ovfl)
            or (a_errs > b_errs)
        )
        improved = (
            not regressed
            and (
                (b_st == "FAIL" and a_st != "FAIL")
                or (a_ovlp < b_ovlp)
                or (a_ovfl < b_ovfl)
                or (a_errs < b_errs)
            )
        )
        if regressed:
            status = "regressed"
        elif improved:
            status = "improved"
        elif cmp["max_abs_diff"] == 0 and not cmp["size_changed"]:
            status = "identical"
        else:
            status = "changed"

        de = DiffEntry(
            screen=screen,
            state=state,
            slug=slug,
            title=title,
            status=status,
            mae=cmp["mae"],
            rmse=cmp["rmse"],
            max_abs_diff=cmp["max_abs_diff"],
            changed_pixels=cmp["changed_pixels"],
            total_pixels=cmp["total_pixels"],
            changed_ratio=cmp["changed_ratio"],
            ssim=cmp["ssim"],
            size_changed=cmp["size_changed"],
            before_status=b_st,
            after_status=a_st,
            before_overlaps=b_ovlp,
            after_overlaps=a_ovlp,
            before_overflows=b_ovfl,
            after_overflows=a_ovfl,
            before_lua_errors=b_errs,
            after_lua_errors=a_errs,
            before_png=str(b_png),
            after_png=str(a_png),
        )
        entries.append(de)
        if status != "identical" or include_identical_in_sheet:
            heat = make_diff_heatmap(cmp["_arr_a"], cmp["_arr_b"])
            sheet_rows.append((de, img_b, img_a, heat))

    identical = sum(1 for e in entries if e.status == "identical")
    changed = sum(1 for e in entries if e.status == "changed")
    regressed = sum(1 for e in entries if e.status == "regressed")
    improved = sum(1 for e in entries if e.status == "improved")
    added = sum(1 for e in entries if e.status == "added")
    removed = sum(1 for e in entries if e.status == "removed")

    sheet_path = o_dir / "diff_sheet.png"
    manifest_path = o_dir / "diff.json"
    header_sub = (
        f"Total {len(entries)}  |  Identical {identical} · Changed {changed} · "
        f"Regressed {regressed} · Improved {improved} · Added {added} · Removed {removed}"
    )
    _render_diff_sheet(sheet_rows, sheet_path, header_sub=header_sub)

    report = DiffReport(
        before_dir=str(b_dir),
        after_dir=str(a_dir),
        out_dir=str(o_dir),
        diff_sheet=str(sheet_path),
        manifest_path=str(manifest_path),
        total=len(entries),
        identical=identical,
        changed=changed,
        regressed=regressed,
        improved=improved,
        added=added,
        removed=removed,
        ok=(regressed == 0),
        entries=entries,
    )
    manifest_path.write_text(json.dumps(report.to_dict(), indent=2), encoding="utf-8")
    return report


# ---------------------------------------------------------------------------
# 3. Async State Filmstrip Recorder + Built-in Scenarios
# ---------------------------------------------------------------------------


def record_filmstrip(
    sim: WoWSim,
    steps: Sequence[Union[FilmstripStep, Tuple[str, Optional[Callable[[WoWSim], None]]]]],
    out_dir: Union[str, Path],
    name: str = "filmstrip",
    crop_window: bool = True,
    pad: int = 16,
    cols: Optional[int] = None,
) -> FilmstripReport:
    """Record a frame-by-frame PNG filmstrip and state trace JSON as async events fire on `sim`."""
    t_start = time.perf_counter()
    o_dir = Path(out_dir)
    frames_dir = o_dir / "frames"
    frames_dir.mkdir(parents=True, exist_ok=True)

    frames: List[FilmstripFrame] = []
    sheet_items: List[Tuple[FilmstripFrame, Image.Image]] = []
    prev_img: Optional[Image.Image] = None

    for idx, raw_step in enumerate(steps):
        if isinstance(raw_step, FilmstripStep):
            step = raw_step
        else:
            step = FilmstripStep(label=raw_step[0], action=raw_step[1])

        t0 = time.perf_counter()
        err_start = len(sim.lua_errors)
        prob_start = len(sim.wc_problems)

        if step.action is not None:
            step.action(sim)
        if step.ticks > 0:
            sim.tick(step.dt, frames=step.ticks)

        slug = f"{idx:02d}_{_slugify(step.label)}"
        png_file = frames_dir / f"{slug}.png"
        img = sim.render_ui(png_file, crop_window=crop_window, pad=pad)
        audit = sim.audit_layout()

        wall_ms = round((time.perf_counter() - t0) * 1000.0, 1)
        sim_time = round(float(sim.lua.eval("GetTime()")), 3)
        frame_count = int(sim.lua.eval("#FRAMES"))
        coverage, pstd = non_blank_metrics(img)
        new_errors = sim.lua_errors[err_start:]
        new_problems = sim.wc_problems[prob_start:]
        ovlp = int(audit.get("overlap_count", 0))
        ovfl = int(audit.get("overflow_count", 0))
        vfs = int(audit.get("visible_fontstrings", 0))

        if prev_img is not None:
            cmp = compare_images(prev_img, img)
            mae_prev = cmp["mae"]
            ssim_prev = cmp["ssim"]
            changed_ratio_prev = cmp["changed_ratio"]
            max_abs_diff_prev = cmp["max_abs_diff"]
            is_dup = (max_abs_diff_prev == 0 and not cmp["size_changed"])
        else:
            mae_prev = 0.0
            ssim_prev = 1.0
            changed_ratio_prev = 0.0
            max_abs_diff_prev = 0
            is_dup = False

        is_blank = (pstd <= 1.0 or coverage <= 0.01)
        if new_errors or new_problems or ovlp > 0 or ovfl > 0 or is_blank:
            status = "FAIL"
        elif vfs == 0:
            status = "WARN"
        else:
            status = "PASS"

        trace = step.probe(sim) if step.probe is not None else {}
        ff = FilmstripFrame(
            index=idx,
            label=step.label,
            slug=slug,
            png_path=f"frames/{slug}.png",
            sim_time=sim_time,
            wall_ms=wall_ms,
            width=img.width,
            height=img.height,
            frame_count=frame_count,
            visible_fontstrings=vfs,
            overlap_count=ovlp,
            overflow_count=ovfl,
            lua_errors=list(new_errors),
            wc_problems=list(new_problems),
            non_blank_coverage=coverage,
            pixel_std=pstd,
            mae_prev=mae_prev,
            ssim_prev=ssim_prev,
            changed_ratio_prev=changed_ratio_prev,
            max_abs_diff_prev=max_abs_diff_prev,
            is_duplicate=is_dup,
            is_blank_flash=is_blank,
            status=status,
            state_trace=trace,
        )
        frames.append(ff)
        sheet_items.append((ff, img))
        prev_img = img

    total_wall_ms = round((time.perf_counter() - t_start) * 1000.0, 1)
    duplicate_frames = sum(1 for f in frames if f.is_duplicate)
    unique_frames = len(frames) - duplicate_frames
    blank_flashes = sum(1 for f in frames if f.is_blank_flash)
    transitions = sum(1 for f in frames[1:] if not f.is_duplicate)
    ok = all(f.status != "FAIL" for f in frames) and blank_flashes == 0

    strip_png = o_dir / "filmstrip.png"
    manifest_path = o_dir / "filmstrip.json"
    header_sub = (
        f"{len(frames)} frames ({unique_frames} unique, {duplicate_frames} dup, "
        f"{transitions} visual transitions, {blank_flashes} blank flashes)  |  "
        f"total {total_wall_ms:.0f}ms"
    )
    _render_filmstrip_sheet(sheet_items, strip_png, name=name, header_sub=header_sub, cols=cols)

    report = FilmstripReport(
        name=name,
        out_dir=str(o_dir),
        filmstrip_png=str(strip_png),
        manifest_path=str(manifest_path),
        total_frames=len(frames),
        unique_frames=unique_frames,
        duplicate_frames=duplicate_frames,
        blank_flashes=blank_flashes,
        transitions=transitions,
        total_wall_ms=total_wall_ms,
        ok=ok,
        frames=frames,
    )
    manifest_path.write_text(json.dumps(report.to_dict(), indent=2), encoding="utf-8")
    return report


def _filmstrip_sell_items_async(
    out_dir: Union[str, Path],
    mode: str = "controller",
    window_size: str = "medium",
) -> FilmstripReport:
    """Async filmstrip: Counter Sell opens while bag items are uncached -> wave 1 & 2 item info -> prices resolve."""
    sim = WoWSim(mouse_mode=(mode.strip().lower() == "mouse"), enable_ui=True)
    sim.boot()
    _configure_window(sim, window_size=window_size)

    # Register three uncached bag items (GetItemInfo returns nil until GET_ITEM_INFO_RECEIVED)
    sim.register_item(13468, "Black Lotus", quality=2, ilvl=60, vendor_price=2500, icon=134207, cached=False)
    sim.register_item(15417, "Devilsaur Leather", quality=2, ilvl=55, vendor_price=1500, icon=134252, cached=False)
    sim.register_item(12363, "Arcane Crystal", quality=2, ilvl=58, vendor_price=2500, icon=134109, cached=False)
    sim.add_bag_item(13468, count=3)
    sim.add_bag_item(15417, count=8)
    sim.add_bag_item(12363, count=2)
    sim.set_money(250_0000)

    def probe_sell(s: WoWSim) -> Dict[str, Any]:
        cached_ids = [iid for iid in (13468, 15417, 12363) if s.world.items[iid].cached]
        plan_info = s.lua.eval(
            r"""(function()
                local plan = WC.AuctionPlan and WC.AuctionPlan() or {}
                local ready, pending = 0, 0
                for _, e in ipairs(plan) do
                    if e.post then ready = ready + 1 else pending = pending + 1 end
                end
                return { total = #plan, ready = ready, pending = pending }
            end)()"""
        )
        return {
            "cached_ids": cached_ids,
            "plan_total": int(plan_info["total"]),
            "plan_ready": int(plan_info["ready"]),
            "plan_pending": int(plan_info["pending"]),
        }

    def step_open_uncached(s: WoWSim) -> None:
        s.world.ah_search_defer = True
        s.open_ah()
        _open_screen(s, "counter:sell")

    def step_wave1(s: WoWSim) -> None:
        s.deliver_item_info(13468)
        s.lua.execute('if WC.Send then WC.Send("AUCTION_PLAN_CHANGED") end')

    def step_wave2(s: WoWSim) -> None:
        s.deliver_item_info(15417)
        s.deliver_item_info(12363)
        s.lua.execute('if WC.Send then WC.Send("AUCTION_PLAN_CHANGED") end')

    def step_resolve_prices(s: WoWSim) -> None:
        s.lua.execute(_MARKET_ONLY_SEED_LUA, name="@fs_market_seed.lua")
        s.seed_ah_listings([
            AuctionListing(1001, 13468, 1, 840000, 885000, seller="HerbMaster"),
            AuctionListing(1002, 15417, 2, 160000, 170000, seller="CraterFarm"),
            AuctionListing(1003, 12363, 1, 460000, 485000, seller="ThoriumMiner"),
        ])
        s.world.ah_search_defer = False
        s.deliver_ah_searches()
        s.lua.execute('WC.Companion.Open("counter", { kind = "sell" })')

    steps = [
        FilmstripStep("open_uncached", step_open_uncached, ticks=5, probe=probe_sell),
        FilmstripStep("wave1_lotus_cached", step_wave1, ticks=5, probe=probe_sell),
        FilmstripStep("wave2_all_cached", step_wave2, ticks=5, probe=probe_sell),
        FilmstripStep("prices_resolved", step_resolve_prices, ticks=14, probe=probe_sell),
    ]
    return record_filmstrip(sim, steps, out_dir=out_dir, name="sell_items_async")


def _filmstrip_agent_panel_stream(
    out_dir: Union[str, Path],
    mode: str = "controller",
    window_size: str = "medium",
) -> FilmstripReport:
    """Async filmstrip: Agent Chat -> FSB2 `panel_draft` live updates streaming revisions 1 -> 2 -> 3."""
    sim = WoWSim(mouse_mode=(mode.strip().lower() == "mouse"), enable_ui=True)
    sim.link.connect(pump=False)
    sim.boot()
    sim.link.connect(pump=True)
    _configure_window(sim, window_size=window_size)
    sim.lua.execute(_STORYBOARD_POPULATE_LUA, name="@fs_agent_seed.lua")
    _pump_harvest_read(sim)

    def probe_panel(s: WoWSim) -> Dict[str, Any]:
        return {
            "panel_open": bool(s.lua.eval('WC.Panel and WC.Panel.IsOpen("")')),
            "panel_title": s.lua.eval('WC.Panel and WC.Panel.Title("")'),
            "stream_next_seq": s.link.stream_next_seq,
        }

    def step_chat_only(s: WoWSim) -> None:
        _open_screen(s, "agent:chat")

    def step_draft_v1(s: WoWSim) -> None:
        s.link.stream_panel(
            slot="",
            spec={
                "title": "Orgrimmar Raid Prep",
                "lead": "Drafting plan (1/3)...",
                "sections": [
                    {
                        "kind": "summary",
                        "label": "Overview",
                        "items": [
                            {"label": "Status", "value": "Scanning", "tone": "gold"},
                            {"label": "Steps", "value": "0/3"},
                        ],
                    },
                    {
                        "kind": "plan",
                        "label": "Checklist",
                        "steps": [
                            {"id": "scan", "label": "Scan Horde AH prices", "state": "running"},
                            {"id": "post", "label": "Post Black Lotus", "state": "queued"},
                            {"id": "mail", "label": "Collect Mailbox gold", "state": "queued"},
                        ],
                    },
                ],
            },
            lead=0,
            attempt=0,
        )

    def step_draft_v2(s: WoWSim) -> None:
        s.link.stream_panel(
            slot="",
            spec={
                "title": "Orgrimmar Raid Prep",
                "lead": "Live AH facts loaded (2/3)",
                "sections": [
                    {
                        "kind": "summary",
                        "label": "Overview",
                        "items": [
                            {"label": "Bag Value", "value": "342g 15s", "tone": "good"},
                            {"label": "Steps", "value": "1/3"},
                        ],
                    },
                    {
                        "kind": "facts",
                        "label": "Horde Auction House",
                        "rows": [
                            {"label": "Black Lotus", "kind": "money", "copper": 885000},
                            {"label": "Rugged Leather", "kind": "money", "copper": 1435},
                        ],
                    },
                    {
                        "kind": "plan",
                        "label": "Checklist",
                        "steps": [
                            {"id": "scan", "label": "Scan Horde AH prices", "state": "done"},
                            {"id": "post", "label": "Post Black Lotus", "state": "running"},
                            {"id": "mail", "label": "Collect Mailbox gold", "state": "queued"},
                        ],
                    },
                ],
            },
            lead=0,
            attempt=0,
        )

    def step_draft_v3(s: WoWSim) -> None:
        s.link.stream_panel(slot="", spec=_panel_v2_spec(), lead=0, attempt=0)

    steps = [
        FilmstripStep("chat_only", step_chat_only, ticks=5, probe=probe_panel),
        FilmstripStep("panel_draft_v1", step_draft_v1, ticks=10, probe=probe_panel),
        FilmstripStep("panel_draft_v2", step_draft_v2, ticks=10, probe=probe_panel),
        FilmstripStep("panel_draft_v3", step_draft_v3, ticks=10, probe=probe_panel),
    ]
    return record_filmstrip(sim, steps, out_dir=out_dir, name="agent_panel_stream")


FILMSTRIP_SCENARIOS: Dict[str, Callable[..., FilmstripReport]] = {
    "sell_items_async": _filmstrip_sell_items_async,
    "agent_panel_stream": _filmstrip_agent_panel_stream,
}


def run_filmstrip(
    scenario: str,
    out_dir: Union[str, Path],
    mode: str = "controller",
    window_size: str = "medium",
) -> FilmstripReport:
    """Run a built-in async state filmstrip scenario by name."""
    if scenario not in FILMSTRIP_SCENARIOS:
        raise KeyError(
            f"Unknown filmstrip scenario {scenario!r}; available: {', '.join(FILMSTRIP_SCENARIOS)}"
        )
    return FILMSTRIP_SCENARIOS[scenario](out_dir=out_dir, mode=mode, window_size=window_size)
