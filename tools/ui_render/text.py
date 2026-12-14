"""Real FreeType FontString shaping, WoW inline markup parser, word-wrap, and text renderer.

Supports:
- Real extracted WoW TrueType fonts via PIL.ImageFont.truetype (cached per path+size)
- WoW inline escapes:
    |cAARRGGBB ... |r          explicit hex color
    |cnCOLOR_NAME: ... |r      named Blizzard color
    |Tpath:h:w:x:y:...|t       inline texture (coins, icons, spacers, UV crops, tint)
    |A:atlas:h:w:x:y|a         inline atlas (gamepad glyphs, chevrons, icons)
    |Hdata|hlabel|h            hyperlinks (display text preserved, link target recorded)
    ||                         escaped literal pipe
- Accurate word-wrapping, SetMaxLines, SetNonSpaceWrap, SetIndentedWordWrap,
  SetJustifyH (LEFT/CENTER/RIGHT), SetJustifyV (TOP/MIDDLE/BOTTOM), SetSpacing,
  and ellipsis truncation when single-line or max-lines overflows.
- Exact GetUnboundedStringWidth, GetStringWidth, GetWrappedWidth, GetStringHeight, GetNumLines.
"""
from __future__ import annotations

from dataclasses import dataclass, field
import math
import os
import re
import struct
from typing import Any, Dict, FrozenSet, List, Optional, Tuple

from PIL import Image, ImageDraw, ImageFont

from ui_render.assets import AssetStore, FontSpec, get_store

RGBA = Tuple[float, float, float, float]

# Empirically verified WoW FontString invariants (calibrated against live WoW 1.60.1 screenshots):
# - Every FontString line box has exact height 1.0 * font_height.
# - The glyph baseline sits at (ft_ascent / (ft_ascent + ft_descent)) * font_height below box top
#   (0.800 for FRIZQT__.TTF), matching Style.Line / Style.HeadLine and live legend/row/tab alignment.
# - Explicit inline |T / |A dimensions scale linearly with logical_font_height / 12.0 (GameFontNormal=12pt).
WOW_INLINE_BASE_PT = 12.0
WOW_INLINE_DESC_FRAC = 0.14

_SYSTEM_FALLBACK_FONTS: Tuple[str, ...] = (
    r"C:\Windows\Fonts\seguisym.ttf",
    r"C:\Windows\Fonts\segoeui.ttf",
    r"C:\Windows\Fonts\arial.ttf",
)


def _read_ttf_cmap(ttf_path: str) -> FrozenSet[int]:
    """Zero-dependency TrueType/OpenType `cmap` Unicode coverage reader (formats 4 and 12)."""
    try:
        with open(ttf_path, "rb") as fh:
            data = fh.read()
    except OSError:
        return frozenset()
    if len(data) < 12:
        return frozenset()
    sfnt_ver = data[:4]
    if sfnt_ver not in (b"\x00\x01\x00\x00", b"OTTO", b"true"):
        return frozenset()
    num_tables = struct.unpack_from(">H", data, 4)[0]
    cmap_off = None
    for i in range(num_tables):
        pos = 12 + i * 16
        if pos + 16 > len(data):
            break
        tag, _chk, off, _length = struct.unpack_from(">4sIII", data, pos)
        if tag == b"cmap":
            cmap_off = off
            break
    if cmap_off is None or cmap_off + 4 > len(data):
        return frozenset()

    num_sub = struct.unpack_from(">H", data, cmap_off + 2)[0]
    fmt12_off = None
    fmt4_off = None
    for i in range(num_sub):
        rec = cmap_off + 4 + i * 8
        if rec + 8 > len(data):
            break
        plat, enc, sub_rel = struct.unpack_from(">HHI", data, rec)
        sub_off = cmap_off + sub_rel
        if sub_off + 2 > len(data):
            continue
        fmt = struct.unpack_from(">H", data, sub_off)[0]
        if fmt == 12 and (plat, enc) in ((3, 10), (0, 4)):
            fmt12_off = sub_off
        elif fmt == 4 and (plat, enc) in ((3, 1), (0, 3), (0, 0)):
            if fmt4_off is None or (plat, enc) == (3, 1):
                fmt4_off = sub_off

    chars = set()
    if fmt12_off is not None and fmt12_off + 16 <= len(data):
        n_groups = struct.unpack_from(">I", data, fmt12_off + 12)[0]
        gpos = fmt12_off + 16
        for _ in range(n_groups):
            if gpos + 12 > len(data):
                break
            s_cp, e_cp, _gid = struct.unpack_from(">III", data, gpos)
            gpos += 12
            if e_cp - s_cp <= 65536:
                chars.update(range(s_cp, e_cp + 1))
        if chars:
            return frozenset(chars)

    if fmt4_off is not None and fmt4_off + 14 <= len(data):
        seg_count_x2 = struct.unpack_from(">H", data, fmt4_off + 6)[0]
        seg_count = seg_count_x2 // 2
        end_off = fmt4_off + 14
        start_off = end_off + seg_count_x2 + 2
        delta_off = start_off + seg_count_x2
        range_off = delta_off + seg_count_x2
        if range_off + seg_count_x2 <= len(data):
            for i in range(seg_count):
                ec = struct.unpack_from(">H", data, end_off + 2 * i)[0]
                sc = struct.unpack_from(">H", data, start_off + 2 * i)[0]
                if sc == 0xFFFF and ec == 0xFFFF:
                    continue
                ro = struct.unpack_from(">H", data, range_off + 2 * i)[0]
                delta = struct.unpack_from(">h", data, delta_off + 2 * i)[0]
                if ro == 0:
                    for cp in range(sc, ec + 1):
                        if ((cp + delta) & 0xFFFF) != 0:
                            chars.add(cp)
                else:
                    base = range_off + 2 * i + ro
                    for cp in range(sc, ec + 1):
                        gidx_pos = base + 2 * (cp - sc)
                        if gidx_pos + 2 <= len(data):
                            gid = struct.unpack_from(">H", data, gidx_pos)[0]
                            if gid != 0:
                                chars.add(cp)
    return frozenset(chars)


@dataclass
class TextRun:
    kind: str  # "text" | "texture" | "atlas" | "newline"
    text: str = ""
    color: RGBA = (1.0, 1.0, 1.0, 1.0)
    asset: str = ""
    width: float = 0.0
    height: float = 0.0
    xoff: float = 0.0
    yoff: float = 0.0
    uv: Optional[Tuple[float, float, float, float]] = None
    tint: Optional[Tuple[int, int, int]] = None
    link: Optional[str] = None


@dataclass
class MeasuredPiece:
    kind: str  # "text" | "texture" | "atlas"
    text: str = ""
    color: RGBA = (1.0, 1.0, 1.0, 1.0)
    width: float = 0.0
    height: float = 0.0
    xoff: float = 0.0
    yoff: float = 0.0
    asset: str = ""
    uv: Optional[Tuple[float, float, float, float]] = None
    tint: Optional[Tuple[int, int, int]] = None
    link: Optional[str] = None


@dataclass
class LayoutLine:
    pieces: List[MeasuredPiece] = field(default_factory=list)
    width: float = 0.0
    height: float = 0.0


@dataclass
class TextLayout:
    lines: List[LayoutLine]
    unbounded_width: float
    wrapped_width: float
    string_width: float
    string_height: float
    line_height: float
    ascent: float
    descent: float
    truncated: bool = False


class FontEngine:
    """FreeType font cache + WoW markup parser + FontString layout & rasterizer."""

    def __init__(self, assets: Optional[AssetStore] = None):
        self.assets = assets or get_store()
        self._ft_cache: Dict[Tuple[str, int], ImageFont.FreeTypeFont] = {}
        self._measure_cache: Dict[Tuple[str, int, str], float] = {}
        self._cap_cache: Dict[Tuple[str, int], float] = {}
        self._base_frac_cache: Dict[str, float] = {}
        self._cmap_cache: Dict[str, FrozenSet[int]] = {}
        self._fallback_ttfs: Optional[List[str]] = None
        self._layout_cache: Dict[Tuple[Any, ...], TextLayout] = {}

    def _get_ft_by_path(self, ttf_path: str, px: int) -> ImageFont.FreeTypeFont:
        key = (ttf_path, px)
        ft = self._ft_cache.get(key)
        if ft is None:
            ft = ImageFont.truetype(ttf_path, px)
            self._ft_cache[key] = ft
        return ft

    def _get_ttf_cmap(self, ttf_path: str) -> FrozenSet[int]:
        cmap = self._cmap_cache.get(ttf_path)
        if cmap is None:
            cmap = _read_ttf_cmap(ttf_path)
            self._cmap_cache[ttf_path] = cmap
        return cmap

    def _get_fallback_ttfs(self) -> List[str]:
        if self._fallback_ttfs is not None:
            return self._fallback_ttfs
        seen = set()
        chain: List[str] = []

        def add_path(p: Optional[str]) -> None:
            if not p or not os.path.isfile(p):
                return
            norm = os.path.normcase(os.path.abspath(p))
            if norm not in seen:
                seen.add(norm)
                chain.append(p)

        for wow_font in (
            r"Fonts\FRIZQT__.TTF",
            r"Fonts\ARIALN.TTF",
            r"Fonts\MORPHEUS.TTF",
            r"Fonts\skurri.ttf",
        ):
            try:
                add_path(self.assets.resolve_font_file(wow_font))
            except Exception:
                pass
        font_dir = getattr(self.assets, "fonts_dir", None)
        if font_dir and os.path.isdir(font_dir):
            for fn in sorted(os.listdir(font_dir)):
                if fn.lower().endswith((".ttf", ".otf")):
                    add_path(os.path.join(font_dir, fn))
        for sys_ttf in _SYSTEM_FALLBACK_FONTS:
            add_path(sys_ttf)
        self._fallback_ttfs = chain
        return chain

    def _split_fallback_runs(self, text: str, primary_ttf: str) -> List[Tuple[str, str]]:
        """Split text into contiguous (substr, ttf_path) runs so missing glyphs cleanly fall back without .notdef boxes."""
        if not text or text.isascii():
            return [(text, primary_ttf)]
        primary_cmap = self._get_ttf_cmap(primary_ttf)
        if not primary_cmap:
            return [(text, primary_ttf)]
        # Fast scan: if every non-ASCII character is in primary_cmap, zero extra work
        needs_fb = False
        for ch in text:
            cp = ord(ch)
            if cp >= 128 and cp not in primary_cmap:
                needs_fb = True
                break
        if not needs_fb:
            return [(text, primary_ttf)]

        fb_chain = self._get_fallback_ttfs()
        runs: List[Tuple[str, str]] = []
        cur_ttf = primary_ttf
        buf: List[str] = []
        for ch in text:
            cp = ord(ch)
            if cp < 128 or cp in primary_cmap:
                want = primary_ttf
            else:
                want = primary_ttf
                for fb_ttf in fb_chain:
                    if cp in self._get_ttf_cmap(fb_ttf):
                        want = fb_ttf
                        break
            if want != cur_ttf and buf:
                runs.append(("".join(buf), cur_ttf))
                buf = [ch]
                cur_ttf = want
            else:
                if not buf:
                    cur_ttf = want
                buf.append(ch)
        if buf:
            runs.append(("".join(buf), cur_ttf))
        return runs

    def get_ft_font(self, wow_font_path: str, height: float, pixel_scale: float = 1.0) -> Tuple[ImageFont.FreeTypeFont, str, int]:
        ttf = self.assets.resolve_font_file(wow_font_path)
        px = max(6, int(round((height or 12.0) * pixel_scale)))
        return self._get_ft_by_path(ttf, px), ttf, px

    def baseline_frac(self, wow_font_path: str) -> float:
        """Return TrueType baseline fraction ascent/(ascent+descent) for the font (0.800 for FRIZQT__.TTF)."""
        ttf = self.assets.resolve_font_file(wow_font_path)
        frac = self._base_frac_cache.get(ttf)
        if frac is None:
            # Sample at large 100px size to avoid small-size integer metric rounding jitter
            ft = self._get_ft_by_path(ttf, 100)
            asc, desc = ft.getmetrics()
            total = max(1, asc + desc)
            frac = float(asc) / float(total)
            self._base_frac_cache[ttf] = frac
        return frac

    def font_metrics(self, wow_font_path: str, height: float) -> Tuple[float, float, float]:
        """Return exact WoW (ascent, descent, line_height) in caller units for the given font + height."""
        line_h = float(height or 12.0)
        ascent = line_h * self.baseline_frac(wow_font_path)
        descent = line_h - ascent
        return (ascent, descent, line_h)

    def cap_height(self, wow_font_path: str, height: float, pixel_scale: float = 1.0) -> float:
        """Return uppercase cap height (distance from baseline to top of 'H') in caller units."""
        ft, ttf, px = self.get_ft_font(wow_font_path, height, pixel_scale=pixel_scale)
        key = (ttf, px)
        raw = self._cap_cache.get(key)
        if raw is None:
            try:
                bbox = ft.getbbox("H", anchor="ls")
                raw = float(max(1, -bbox[1])) if bbox else float(px) * 0.69
            except Exception:
                raw = float(px) * 0.69
            self._cap_cache[key] = raw
        return raw / pixel_scale

    def measure_plain(self, text: str, wow_font_path: str, height: float, pixel_scale: float = 1.0) -> float:
        if not text:
            return 0.0
        ft, ttf, px = self.get_ft_font(wow_font_path, height, pixel_scale=pixel_scale)
        key = (ttf, px, text)
        raw_w = self._measure_cache.get(key)
        if raw_w is None:
            runs = self._split_fallback_runs(text, ttf)
            total = 0.0
            for sub, sub_ttf in runs:
                sub_ft = ft if sub_ttf == ttf else self._get_ft_by_path(sub_ttf, px)
                try:
                    total += float(sub_ft.getlength(sub))
                except Exception:
                    bbox = sub_ft.getbbox(sub)
                    total += float(bbox[2] - bbox[0]) if bbox else 0.0
            raw_w = total
            if len(self._measure_cache) > 16384:
                self._measure_cache.clear()
            self._measure_cache[key] = raw_w
        return raw_w / pixel_scale

    def parse_markup(
        self,
        text: str,
        default_color: RGBA = (1.0, 1.0, 1.0, 1.0),
        font_height: float = 12.0,
        markup_scale: float = 1.0,
    ) -> List[TextRun]:
        """Parse WoW inline escapes into flat styled runs."""
        if not text:
            return []
        # In WoW's FontString engine, explicit inline |T / |A sizes scale linearly with font_height / 12.0
        # (relative to 12pt GameFontNormal), while h=0 uses font_height directly.
        logical_font_h = float(font_height or 12.0) / max(1e-4, float(markup_scale))
        inline_scale = float(markup_scale) * (logical_font_h / WOW_INLINE_BASE_PT)
        s = str(text)
        n = len(s)
        i = 0
        runs: List[TextRun] = []
        color_stack: List[RGBA] = [default_color]
        link_stack: List[Optional[str]] = [None]
        buf: List[str] = []

        def flush_buf() -> None:
            if buf:
                chunk = "".join(buf)
                buf.clear()
                # Split explicit newlines
                parts = chunk.split("\n")
                for idx, part in enumerate(parts):
                    if part:
                        runs.append(TextRun(kind="text", text=part, color=color_stack[-1], link=link_stack[-1]))
                    if idx < len(parts) - 1:
                        runs.append(TextRun(kind="newline"))

        while i < n:
            ch = s[i]
            if ch != "|":
                buf.append(ch)
                i += 1
                continue

            if i + 1 >= n:
                buf.append("|")
                break

            code = s[i + 1]
            # Escaped pipe ||
            if code == "|":
                buf.append("|")
                i += 2
                continue

            # Color reset |r
            if code == "r":
                flush_buf()
                if len(color_stack) > 1:
                    color_stack.pop()
                i += 2
                continue

            # Named color |cnNAME:
            if code == "c" and i + 2 < n and s[i + 2] == "n":
                colon = s.find(":", i + 3)
                if colon != -1 and colon - (i + 3) <= 64:
                    cname = s[i + 3:colon]
                    c = self.assets.named_colors.get(cname, default_color)
                    flush_buf()
                    color_stack.append(c)
                    i = colon + 1
                    continue

            # Explicit ARGB hex color |cAARRGGBB
            if code == "c" and i + 10 <= n:
                hx = s[i + 2:i + 10]
                if all(c in "0123456789abcdefABCDEF" for c in hx):
                    flush_buf()
                    a = int(hx[0:2], 16) / 255.0
                    r = int(hx[2:4], 16) / 255.0
                    g = int(hx[4:6], 16) / 255.0
                    b = int(hx[6:8], 16) / 255.0
                    # WoW often uses |c00RRGGBB or |cffRRGGBB; in WoW FontString |c ignores alpha 00 when opaque
                    if a == 0.0:
                        a = default_color[3]
                    color_stack.append((r, g, b, a * default_color[3]))
                    i += 10
                    continue

            # Inline texture |Tpath:h:w:x:y:texW:texH:l:r:t:b:vr:vg:vb|t
            if code == "T":
                end = s.find("|t", i + 2)
                if end != -1:
                    flush_buf()
                    body = s[i + 2:end]
                    parts = body.split(":")
                    tex_path = parts[0] if parts else ""
                    h = _safe_float(parts[1], 0.0) if len(parts) > 1 else 0.0
                    w = _safe_float(parts[2], 0.0) if len(parts) > 2 else 0.0
                    xoff = (_safe_float(parts[3], 0.0) if len(parts) > 3 else 0.0) * inline_scale
                    yoff = (_safe_float(parts[4], 0.0) if len(parts) > 4 else 0.0) * inline_scale
                    if h <= 0:
                        h = font_height
                    else:
                        h *= inline_scale
                    if w <= 0:
                        w = h
                    else:
                        w *= inline_scale
                    uv = None
                    if len(parts) >= 11:
                        tw = _safe_float(parts[5], 0.0)
                        th = _safe_float(parts[6], 0.0)
                        if tw > 0 and th > 0:
                            l = _safe_float(parts[7], 0.0) / tw
                            r = _safe_float(parts[8], tw) / tw
                            t = _safe_float(parts[9], 0.0) / th
                            b = _safe_float(parts[10], th) / th
                            uv = (l, t, r, b)
                    tint = None
                    if len(parts) >= 14:
                        tint = (
                            int(max(0, min(255, _safe_float(parts[11], 255)))),
                            int(max(0, min(255, _safe_float(parts[12], 255)))),
                            int(max(0, min(255, _safe_float(parts[13], 255)))),
                        )
                    runs.append(TextRun(
                        kind="texture", asset=tex_path, width=w, height=h,
                        xoff=xoff, yoff=yoff, uv=uv, tint=tint,
                        color=color_stack[-1], link=link_stack[-1],
                    ))
                    i = end + 2
                    continue

            # Inline atlas |A:name:h:w:x:y|a or |Aname:h:w:x:y|a
            if code == "A":
                end = s.find("|a", i + 2)
                if end != -1:
                    flush_buf()
                    body = s[i + 2:end]
                    if body.startswith(":"):
                        body = body[1:]
                    parts = body.split(":")
                    atlas_name = parts[0] if parts else ""
                    h = _safe_float(parts[1], 0.0) if len(parts) > 1 else 0.0
                    w = _safe_float(parts[2], 0.0) if len(parts) > 2 else 0.0
                    xoff = (_safe_float(parts[3], 0.0) if len(parts) > 3 else 0.0) * inline_scale
                    yoff = (_safe_float(parts[4], 0.0) if len(parts) > 4 else 0.0) * inline_scale
                    info = self.assets.get_atlas_info(atlas_name)
                    if h <= 0 and w <= 0:
                        if info:
                            h = float(info.override_height or info.height or 0.0) * inline_scale or font_height
                            w = float(info.override_width or info.width or 0.0) * inline_scale or h
                        else:
                            h = w = font_height
                    elif h <= 0:
                        w *= inline_scale
                        if info and (info.override_width or info.width):
                            aw = float(info.override_width or info.width)
                            ah = float(info.override_height or info.height or aw)
                            h = w * (ah / aw)
                        else:
                            h = w
                    elif w <= 0:
                        h *= inline_scale
                        if info and (info.override_height or info.height):
                            aw = float(info.override_width or info.width or 1)
                            ah = float(info.override_height or info.height)
                            w = h * (aw / ah)
                        else:
                            w = h
                    else:
                        h *= inline_scale
                        w *= inline_scale
                    runs.append(TextRun(
                        kind="atlas", asset=atlas_name, width=w, height=h,
                        xoff=xoff, yoff=yoff, color=color_stack[-1], link=link_stack[-1],
                    ))
                    i = end + 2
                    continue

            # Hyperlink open |Hdata|h ... |h
            if code == "H":
                h_end = s.find("|h", i + 2)
                if h_end != -1:
                    flush_buf()
                    link_stack.append(s[i + 2:h_end])
                    i = h_end + 2
                    continue

            # Hyperlink close |h
            if code == "h":
                flush_buf()
                if len(link_stack) > 1:
                    link_stack.pop()
                i += 2
                continue

            # Unknown escape: keep literally
            buf.append(ch)
            i += 1

        flush_buf()
        return runs

    def _tokenize_run(
        self,
        run: TextRun,
        font_path: str,
        height: float,
        non_space_wrap: bool,
        pixel_scale: float = 1.0,
    ) -> List[MeasuredPiece]:
        if run.kind in ("texture", "atlas"):
            # WoW inline textures advance by width + xoff
            return [MeasuredPiece(
                kind=run.kind,
                asset=run.asset,
                width=max(0.0, run.width + run.xoff),
                height=run.height,
                xoff=run.xoff,
                yoff=run.yoff,
                uv=run.uv,
                tint=run.tint,
                color=run.color,
                link=run.link,
            )]
        # Always prefer word boundaries (spaces); non_space_wrap only allows breaking a single
        # token mid-word when that token itself exceeds max_width (handled in layout_text).
        tokens = re.findall(r"\s+|\S+", run.text)
        out: List[MeasuredPiece] = []
        for tok in tokens:
            w = self.measure_plain(tok, font_path, height, pixel_scale=pixel_scale)
            out.append(MeasuredPiece(
                kind="text", text=tok, color=run.color, width=w, height=height, link=run.link,
            ))
        return out

    def _truncate_line(
        self,
        line: LayoutLine,
        max_width: float,
        font_path: str,
        height: float,
        pixel_scale: float = 1.0,
    ) -> LayoutLine:
        if line.width <= max_width or max_width <= 0:
            return line
        ell_w = self.measure_plain("...", font_path, height, pixel_scale=pixel_scale)
        budget = max(0.0, max_width - ell_w)
        kept: List[MeasuredPiece] = []
        used = 0.0
        last_color: RGBA = (1.0, 1.0, 1.0, 1.0)
        for p in line.pieces:
            last_color = p.color
            if used + p.width <= budget:
                kept.append(p)
                used += p.width
            else:
                if p.kind == "text":
                    rem = budget - used
                    if rem > 0 and p.text:
                        # Binary search prefix fitting remaining budget
                        lo, hi = 0, len(p.text)
                        while lo < hi:
                            mid = (lo + hi + 1) // 2
                            if self.measure_plain(p.text[:mid], font_path, height, pixel_scale=pixel_scale) <= rem:
                                lo = mid
                            else:
                                hi = mid - 1
                        if lo > 0:
                            sub = p.text[:lo].rstrip()
                            if sub:
                                sw = self.measure_plain(sub, font_path, height, pixel_scale=pixel_scale)
                                kept.append(MeasuredPiece(kind="text", text=sub, color=p.color, width=sw, height=height, link=p.link))
                                used += sw
                break
        # Trim trailing whitespace before ellipsis
        while kept and kept[-1].kind == "text" and kept[-1].text.strip() == "":
            used -= kept[-1].width
            kept.pop()
        if ell_w <= max_width:
            kept.append(MeasuredPiece(kind="text", text="...", color=last_color, width=ell_w, height=height))
            used += ell_w
        return LayoutLine(pieces=kept, width=used, height=line.height)

    def layout_text(
        self,
        text: str,
        font_path: str,
        height: float,
        default_color: RGBA = (1.0, 1.0, 1.0, 1.0),
        max_width: float = 0.0,
        word_wrap: bool = True,
        max_lines: int = 0,
        non_space_wrap: bool = False,
        indented_word_wrap: bool = False,
        line_spacing: float = 0.0,
        pixel_scale: float = 1.0,
        markup_scale: float = 1.0,
    ) -> TextLayout:
        ascent, descent, line_h = self.font_metrics(font_path, height)
        if not text:
            return TextLayout(
                lines=[], unbounded_width=0.0, wrapped_width=0.0,
                string_width=0.0, string_height=0.0, line_height=line_h,
                ascent=ascent, descent=descent, truncated=False,
            )

        ckey = (
            text, font_path, round(height, 2),
            round(default_color[0], 3), round(default_color[1], 3), round(default_color[2], 3), round(default_color[3], 3),
            round(max_width, 1), word_wrap, max_lines, non_space_wrap, indented_word_wrap, round(line_spacing, 2),
            round(pixel_scale, 3), round(markup_scale, 3),
        )
        cached = self._layout_cache.get(ckey)
        if cached is not None:
            return cached

        runs = self.parse_markup(text, default_color=default_color, font_height=height, markup_scale=markup_scale)
        if not runs:
            return TextLayout(
                lines=[], unbounded_width=0.0, wrapped_width=0.0,
                string_width=0.0, string_height=0.0, line_height=line_h,
                ascent=ascent, descent=descent, truncated=False,
            )

        # Split runs into explicit paragraphs (separated by \n)
        paragraphs: List[List[TextRun]] = [[]]
        for r in runs:
            if r.kind == "newline":
                paragraphs.append([])
            else:
                paragraphs[-1].append(r)

        # 1. Measure unbounded width (widest explicit line with no wrapping)
        unbounded_w = 0.0
        para_tokens: List[List[MeasuredPiece]] = []
        for para in paragraphs:
            toks: List[MeasuredPiece] = []
            pw = 0.0
            for r in para:
                if r.kind == "text":
                    pw += self.measure_plain(r.text, font_path, height, pixel_scale=pixel_scale)
                else:
                    pw += max(0.0, r.width + r.xoff)
                toks.extend(self._tokenize_run(r, font_path, height, non_space_wrap, pixel_scale=pixel_scale))
            if pw > unbounded_w:
                unbounded_w = pw
            para_tokens.append(toks)

        # 2. Wrap lines if max_width > 0 and word_wrap is True
        lines: List[LayoutLine] = []
        indent_w = self.measure_plain("  ", font_path, height, pixel_scale=pixel_scale) if indented_word_wrap else 0.0
        truncated = False

        for toks in para_tokens:
            if not toks:
                lines.append(LayoutLine(pieces=[], width=0.0, height=line_h))
                continue

            if not word_wrap or max_width <= 0:
                total_w = sum(t.width for t in toks)
                max_h = max([line_h] + [t.height for t in toks])
                line = LayoutLine(pieces=toks, width=total_w, height=max_h)
                if max_width > 0 and total_w > max_width:
                    line = self._truncate_line(line, max_width, font_path, height, pixel_scale=pixel_scale)
                    truncated = True
                lines.append(line)
                continue

            cur_pieces: List[MeasuredPiece] = []
            cur_w = 0.0
            cur_h = line_h
            is_cont = False

            wrap_tol = 0.5 * max(1.0, markup_scale)
            for tok in toks:
                is_ws = tok.kind == "text" and tok.text.strip() == ""
                if not cur_pieces and is_ws and is_cont:
                    continue
                if cur_pieces and cur_w + tok.width > max_width + wrap_tol:
                    if is_ws:
                        # Drop trailing space on wrap
                        continue
                    lines.append(LayoutLine(pieces=cur_pieces, width=cur_w, height=cur_h))
                    cur_pieces = []
                    cur_w = indent_w
                    cur_h = line_h
                    is_cont = True
                    if indent_w > 0:
                        cur_pieces.append(MeasuredPiece(kind="text", text="  ", color=tok.color, width=indent_w, height=height))

                # Handle a single token wider than max_width: only break mid-word when non_space_wrap is enabled!
                if non_space_wrap and tok.kind == "text" and tok.width > max_width + wrap_tol and not cur_pieces:
                    rem = tok.text
                    while rem:
                        lo, hi = 1, len(rem)
                        while lo < hi:
                            mid = (lo + hi + 1) // 2
                            if self.measure_plain(rem[:mid], font_path, height, pixel_scale=pixel_scale) <= max_width:
                                lo = mid
                            else:
                                hi = mid - 1
                        part = rem[:lo]
                        pw = self.measure_plain(part, font_path, height, pixel_scale=pixel_scale)
                        rem = rem[lo:]
                        if rem:
                            lines.append(LayoutLine(
                                pieces=[MeasuredPiece(kind="text", text=part, color=tok.color, width=pw, height=height, link=tok.link)],
                                width=pw, height=line_h,
                            ))
                            is_cont = True
                        else:
                            cur_pieces = [MeasuredPiece(kind="text", text=part, color=tok.color, width=pw, height=height, link=tok.link)]
                            cur_w = pw
                            cur_h = line_h
                    continue

                cur_pieces.append(tok)
                cur_w += tok.width
                if tok.height > cur_h:
                    cur_h = tok.height

            if cur_pieces or not lines:
                # Trim trailing whitespace width on wrapped line
                while cur_pieces and cur_pieces[-1].kind == "text" and cur_pieces[-1].text.strip() == "":
                    cur_w -= cur_pieces[-1].width
                    cur_pieces.pop()
                lines.append(LayoutLine(pieces=cur_pieces, width=max(0.0, cur_w), height=cur_h))

        # 3. Enforce max_lines with ellipsis
        if max_lines > 0 and len(lines) > max_lines:
            lines = lines[:max_lines]
            truncated = True
            if max_width > 0:
                last = lines[-1]
                # Ensure ellipsis appears even if line fit max_width
                ell_w = self.measure_plain("...", font_path, height, pixel_scale=pixel_scale)
                if last.width + ell_w <= max_width:
                    lc = last.pieces[-1].color if last.pieces else default_color
                    last.pieces.append(MeasuredPiece(kind="text", text="...", color=lc, width=ell_w, height=height))
                    last.width += ell_w
                else:
                    lines[-1] = self._truncate_line(last, max_width, font_path, height, pixel_scale=pixel_scale)

        wrapped_w = max((ln.width for ln in lines), default=0.0)
        string_w = min(unbounded_w, max_width) if max_width > 0 else unbounded_w
        if max_width > 0 and word_wrap:
            string_w = wrapped_w
        total_h = sum(ln.height for ln in lines) + max(0, len(lines) - 1) * max(0.0, line_spacing)

        res = TextLayout(
            lines=lines,
            unbounded_width=unbounded_w,
            wrapped_width=wrapped_w,
            string_width=string_w,
            string_height=total_h,
            line_height=line_h,
            ascent=ascent,
            descent=descent,
            truncated=truncated,
        )
        if len(self._layout_cache) > 8192:
            self._layout_cache.clear()
        self._layout_cache[ckey] = res
        return res

    def render_layout_rgba(
        self,
        layout: TextLayout,
        box: Tuple[float, float, float, float],  # (x0, y0, x1, y1) in top-down screen pixels
        canvas_size: Tuple[int, int],
        font_path: str,
        height: float,
        flags: str = "",
        alpha: float = 1.0,
        justify_h: str = "LEFT",
        justify_v: str = "MIDDLE",
        line_spacing: float = 0.0,
        shadow_offset: Tuple[float, float] = (0.0, 0.0),
        shadow_color: RGBA = (0.0, 0.0, 0.0, 0.0),
        clip_rect: Optional[Tuple[int, int, int, int]] = None,
        stroke_scale: float = 1.0,
    ) -> Optional[Tuple[Image.Image, int, int]]:
        """Rasterize a measured TextLayout into a tight RGBA Pillow Image + (ox0, oy0) screen origin.

        Uses separate shadow and foreground layers combined with Image.alpha_composite so foreground
        glyph edges blend cleanly over drop shadows instead of overwriting shadow alpha.
        """
        if not layout.lines or alpha <= 0.001:
            return None
        bx0, by0, bx1, by1 = box
        bw = max(0.0, bx1 - bx0)
        bh = max(0.0, by1 - by0)

        cw, ch = canvas_size
        if clip_rect is not None:
            cx0, cy0, cx1, cy1 = clip_rect
        else:
            cx0, cy0, cx1, cy1 = 0, 0, cw, ch
        cx0 = max(0, min(cw, int(cx0)))
        cy0 = max(0, min(ch, int(cy0)))
        cx1 = max(cx0, min(cw, int(cx1)))
        cy1 = max(cy0, min(ch, int(cy1)))
        if cx1 <= cx0 or cy1 <= cy0:
            return None

        jv = (justify_v or "MIDDLE").upper()
        if jv == "TOP":
            cur_y = by0
        elif jv == "BOTTOM":
            cur_y = by1 - layout.string_height
        else:
            cur_y = by0 + (bh - layout.string_height) * 0.5

        ft, primary_ttf, px = self.get_ft_font(font_path, height)
        cap_h = self.cap_height(font_path, height)
        flags_u = (flags or "").upper()
        if "THICKOUTLINE" in flags_u:
            stroke_w = max(2, int(round(2.0 * stroke_scale)))
        elif "OUTLINE" in flags_u:
            stroke_w = max(1, int(round(1.0 * stroke_scale)))
        else:
            stroke_w = 0
        is_mono = "MONOCHROME" in flags_u

        sx, sy = shadow_offset
        has_shadow = (abs(sx) > 1e-4 or abs(sy) > 1e-4) and shadow_color[3] > 0.01
        sh_dx = float(round(sx))
        sh_dy = float(round(-sy))
        if has_shadow and sh_dx == 0.0 and abs(sx) >= 0.4:
            sh_dx = 1.0 if sx > 0 else -1.0
        if has_shadow and sh_dy == 0.0 and abs(sy) >= 0.4:
            sh_dy = -1.0 if sy > 0 else 1.0

        jh = (justify_h or "LEFT").upper()
        if jh == "CENTER":
            min_x = bx0 + (bw - layout.wrapped_width) * 0.5
            max_x = min_x + layout.wrapped_width
        elif jh == "RIGHT":
            max_x = bx1
            min_x = bx1 - layout.wrapped_width
        else:
            min_x = bx0
            max_x = bx0 + layout.wrapped_width
        pad_x = 4 + stroke_w + int(math.ceil(abs(sh_dx)))
        pad_y = max(6, int(math.ceil(layout.line_height * 0.35))) + stroke_w + int(math.ceil(abs(sh_dy)))
        ox0 = max(cx0, int(math.floor(min_x)) - pad_x)
        oy0 = max(cy0, int(math.floor(cur_y)) - pad_y)
        ox1 = min(cx1, int(math.ceil(max_x)) + pad_x)
        oy1 = min(cy1, int(math.ceil(cur_y + layout.string_height)) + pad_y)
        if ox1 <= ox0 or oy1 <= oy0:
            return None

        # 2x supersampled analytical BOX downsampling removes FreeType grid-fitting stem unevenness
        ss = 2 if (not is_mono and px <= 36) else 1
        ow, oh = ox1 - ox0, oy1 - oy0
        fg_layer = Image.new("RGBA", (ow * ss, oh * ss), (0, 0, 0, 0))
        fg_draw = ImageDraw.Draw(fg_layer)
        fg_draw.fontmode = "1" if is_mono else "L"
        sh_layer = Image.new("RGBA", (ow * ss, oh * ss), (0, 0, 0, 0)) if has_shadow else None
        sh_draw = ImageDraw.Draw(sh_layer) if sh_layer is not None else None
        if sh_draw is not None:
            sh_draw.fontmode = "1" if is_mono else "L"
        ft_draw = ft if ss == 1 else self._get_ft_by_path(primary_ttf, px * ss)
        ss_stroke = stroke_w * ss
        icon_draws: List[Tuple[Image.Image, int, int]] = []

        for ln in layout.lines:
            if jh == "CENTER":
                cur_x = bx0 + (bw - ln.width) * 0.5
            elif jh == "RIGHT":
                cur_x = bx1 - ln.width
            else:
                cur_x = bx0

            text_top = cur_y + (ln.height - layout.line_height) * 0.5
            baseline_y = text_top + layout.ascent

            for p in ln.pieces:
                if p.kind == "text":
                    if p.text:
                        lx = cur_x - ox0
                        ly = baseline_y - oy0
                        r, g, b, pa = p.color
                        fa = max(0, min(255, int(round(pa * alpha * 255))))
                        fill = (int(round(r * 255)), int(round(g * 255)), int(round(b * 255)), fa)
                        sfill = None
                        if sh_draw is not None:
                            sr, sg, sb, sa = shadow_color
                            sfill = (
                                int(round(sr * 255)), int(round(sg * 255)), int(round(sb * 255)),
                                max(0, min(255, int(round(sa * pa * alpha * 255)))),
                            )
                        runs = self._split_fallback_runs(p.text, primary_ttf)
                        run_x = lx
                        for sub, sub_ttf in runs:
                            sub_ft = ft_draw if sub_ttf == primary_ttf else self._get_ft_by_path(sub_ttf, px * ss)
                            if sh_draw is not None and sfill is not None:
                                sh_draw.text(((run_x + sh_dx) * ss, (ly + sh_dy) * ss), sub, font=sub_ft, fill=sfill, anchor="ls")
                            if ss_stroke > 0:
                                fg_draw.text(
                                    (run_x * ss, ly * ss), sub, font=sub_ft, fill=fill,
                                    stroke_width=ss_stroke, stroke_fill=(0, 0, 0, fa), anchor="ls",
                                )
                            else:
                                fg_draw.text((run_x * ss, ly * ss), sub, font=sub_ft, fill=fill, anchor="ls")
                            if len(runs) > 1:
                                try:
                                    run_x += float(sub_ft.getlength(sub)) / ss
                                except Exception:
                                    bb = sub_ft.getbbox(sub)
                                    run_x += (float(bb[2] - bb[0]) / ss) if bb else 0.0
                    cur_x += p.width
                else:
                    iw = max(1, int(round(p.width - p.xoff)))
                    ih = max(1, int(round(p.height)))
                    if p.kind == "atlas":
                        img, _ = self.assets.load_atlas_image(p.asset)
                    else:
                        img = self.assets.load_texture_image(p.asset)
                    if img is not None:
                        if p.uv is not None:
                            sw, sh = img.size
                            l, t, r, b = p.uv
                            img = img.crop((int(l * sw), int(t * sh), int(r * sw), int(b * sh)))
                        if img.size != (iw, ih):
                            img = img.resize((iw, ih), Image.Resampling.LANCZOS)
                        if p.tint is not None or alpha < 0.999:
                            img = _tint_image(img, p.tint, alpha)
                        ix = int(round(cur_x + p.xoff - ox0))
                        if ih > layout.line_height * 1.15:
                            iy = int(round(cur_y + (ln.height - ih) * 0.5 - p.yoff - oy0))
                        else:
                            icon_box_top = baseline_y - cap_h
                            icon_box_h = cap_h + WOW_INLINE_DESC_FRAC * layout.line_height
                            iy = int(round(icon_box_top + (icon_box_h - ih) * 0.5 - p.yoff - oy0))
                        icon_draws.append((img, ix, iy))
                    cur_x += p.width

            cur_y += ln.height + max(0.0, line_spacing)

        # Properly alpha-composite foreground over shadow before downsampling (never overwrite shadow alpha)
        text_layer = Image.alpha_composite(sh_layer, fg_layer) if sh_layer is not None else fg_layer
        overlay = text_layer.resize((ow, oh), Image.Resampling.BOX) if ss > 1 else text_layer
        for img, ix, iy in icon_draws:
            overlay.alpha_composite(img, (ix, iy))
        return overlay, ox0, oy0

    def render_layout(
        self,
        canvas: Image.Image,
        layout: TextLayout,
        box: Tuple[float, float, float, float],
        font_path: str,
        height: float,
        flags: str = "",
        alpha: float = 1.0,
        justify_h: str = "LEFT",
        justify_v: str = "MIDDLE",
        line_spacing: float = 0.0,
        shadow_offset: Tuple[float, float] = (0.0, 0.0),
        shadow_color: RGBA = (0.0, 0.0, 0.0, 0.0),
        clip_rect: Optional[Tuple[int, int, int, int]] = None,
        stroke_scale: float = 1.0,
    ) -> None:
        """Render a measured TextLayout onto an RGBA Pillow canvas (top-down pixel coords)."""
        res = self.render_layout_rgba(
            layout, box, canvas.size, font_path, height,
            flags=flags, alpha=alpha, justify_h=justify_h, justify_v=justify_v,
            line_spacing=line_spacing, shadow_offset=shadow_offset,
            shadow_color=shadow_color, clip_rect=clip_rect, stroke_scale=stroke_scale,
        )
        if res is not None:
            overlay, ox0, oy0 = res
            canvas.alpha_composite(overlay, (ox0, oy0))


def _safe_float(s: str, default: float) -> float:
    try:
        return float(s) if s != "" else default
    except ValueError:
        return default


def _tint_image(img: Image.Image, tint: Optional[Tuple[int, int, int]], alpha: float) -> Image.Image:
    import numpy as np
    arr = np.array(img, dtype=np.float32)
    if tint is not None:
        arr[..., 0] *= tint[0] / 255.0
        arr[..., 1] *= tint[1] / 255.0
        arr[..., 2] *= tint[2] / 255.0
    if alpha < 0.999:
        arr[..., 3] *= alpha
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")
