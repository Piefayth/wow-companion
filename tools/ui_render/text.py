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
import re
from typing import Any, Dict, List, Optional, Tuple

from PIL import Image, ImageDraw, ImageFont

from ui_render.assets import AssetStore, FontSpec, get_store

RGBA = Tuple[float, float, float, float]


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
        self._metrics_cache: Dict[Tuple[str, int], Tuple[float, float, float]] = {}
        self._layout_cache: Dict[Tuple[Any, ...], TextLayout] = {}

    def get_ft_font(self, wow_font_path: str, height: float) -> Tuple[ImageFont.FreeTypeFont, str, int]:
        ttf = self.assets.resolve_font_file(wow_font_path)
        px = max(6, int(round(height or 12.0)))
        key = (ttf, px)
        ft = self._ft_cache.get(key)
        if ft is None:
            ft = ImageFont.truetype(ttf, px)
            self._ft_cache[key] = ft
        return ft, ttf, px

    def font_metrics(self, wow_font_path: str, height: float) -> Tuple[float, float, float]:
        """Return (ascent, descent, line_height) in pixels for the given WoW font + height."""
        ft, ttf, px = self.get_ft_font(wow_font_path, height)
        key = (ttf, px)
        cached = self._metrics_cache.get(key)
        if cached is not None:
            return cached
        ascent, descent = ft.getmetrics()
        # WoW line height is close to ascent + descent (with small floor of px)
        line_h = float(max(px, ascent + descent))
        res = (float(ascent), float(descent), line_h)
        self._metrics_cache[key] = res
        return res

    def measure_plain(self, text: str, wow_font_path: str, height: float) -> float:
        if not text:
            return 0.0
        ft, ttf, px = self.get_ft_font(wow_font_path, height)
        key = (ttf, px, text)
        w = self._measure_cache.get(key)
        if w is not None:
            return w
        try:
            w = float(ft.getlength(text))
        except Exception:
            bbox = ft.getbbox(text)
            w = float(bbox[2] - bbox[0]) if bbox else 0.0
        if len(self._measure_cache) > 16384:
            self._measure_cache.clear()
        self._measure_cache[key] = w
        return w

    def parse_markup(
        self,
        text: str,
        default_color: RGBA = (1.0, 1.0, 1.0, 1.0),
        font_height: float = 12.0,
    ) -> List[TextRun]:
        """Parse WoW inline escapes into flat styled runs."""
        if not text:
            return []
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
                    xoff = _safe_float(parts[3], 0.0) if len(parts) > 3 else 0.0
                    yoff = _safe_float(parts[4], 0.0) if len(parts) > 4 else 0.0
                    if h <= 0:
                        h = font_height
                    if w <= 0:
                        w = h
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
                    xoff = _safe_float(parts[3], 0.0) if len(parts) > 3 else 0.0
                    yoff = _safe_float(parts[4], 0.0) if len(parts) > 4 else 0.0
                    info = self.assets.get_atlas_info(atlas_name)
                    if h <= 0 and w <= 0:
                        if info:
                            h = float(info.override_height or info.height or font_height)
                            w = float(info.override_width or info.width or h)
                        else:
                            h = w = font_height
                    elif h <= 0:
                        if info and (info.override_width or info.width):
                            aw = float(info.override_width or info.width)
                            ah = float(info.override_height or info.height or aw)
                            h = w * (ah / aw)
                        else:
                            h = w
                    elif w <= 0:
                        if info and (info.override_height or info.height):
                            aw = float(info.override_width or info.width or 1)
                            ah = float(info.override_height or info.height)
                            w = h * (aw / ah)
                        else:
                            w = h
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

    def _tokenize_run(self, run: TextRun, font_path: str, height: float, non_space_wrap: bool) -> List[MeasuredPiece]:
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
            w = self.measure_plain(tok, font_path, height)
            out.append(MeasuredPiece(
                kind="text", text=tok, color=run.color, width=w, height=height, link=run.link,
            ))
        return out

    def _truncate_line(self, line: LayoutLine, max_width: float, font_path: str, height: float) -> LayoutLine:
        if line.width <= max_width or max_width <= 0:
            return line
        ell_w = self.measure_plain("...", font_path, height)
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
                            if self.measure_plain(p.text[:mid], font_path, height) <= rem:
                                lo = mid
                            else:
                                hi = mid - 1
                        if lo > 0:
                            sub = p.text[:lo].rstrip()
                            if sub:
                                sw = self.measure_plain(sub, font_path, height)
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
        )
        cached = self._layout_cache.get(ckey)
        if cached is not None:
            return cached

        runs = self.parse_markup(text, default_color=default_color, font_height=height)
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
                    pw += self.measure_plain(r.text, font_path, height)
                else:
                    pw += max(0.0, r.width + r.xoff)
                toks.extend(self._tokenize_run(r, font_path, height, non_space_wrap))
            if pw > unbounded_w:
                unbounded_w = pw
            para_tokens.append(toks)

        # 2. Wrap lines if max_width > 0 and word_wrap is True
        lines: List[LayoutLine] = []
        indent_w = self.measure_plain("  ", font_path, height) if indented_word_wrap else 0.0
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
                    line = self._truncate_line(line, max_width, font_path, height)
                    truncated = True
                lines.append(line)
                continue

            cur_pieces: List[MeasuredPiece] = []
            cur_w = 0.0
            cur_h = line_h
            is_cont = False

            for tok in toks:
                is_ws = tok.kind == "text" and tok.text.strip() == ""
                if not cur_pieces and is_ws and is_cont:
                    continue
                if cur_pieces and cur_w + tok.width > max_width + 0.25:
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

                # Handle a single token wider than max_width
                if tok.kind == "text" and tok.width > max_width + 0.25 and not cur_pieces:
                    rem = tok.text
                    while rem:
                        lo, hi = 1, len(rem)
                        while lo < hi:
                            mid = (lo + hi + 1) // 2
                            if self.measure_plain(rem[:mid], font_path, height) <= max_width:
                                lo = mid
                            else:
                                hi = mid - 1
                        part = rem[:lo]
                        pw = self.measure_plain(part, font_path, height)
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
                ell_w = self.measure_plain("...", font_path, height)
                if last.width + ell_w <= max_width:
                    lc = last.pieces[-1].color if last.pieces else default_color
                    last.pieces.append(MeasuredPiece(kind="text", text="...", color=lc, width=ell_w, height=height))
                    last.width += ell_w
                else:
                    lines[-1] = self._truncate_line(last, max_width, font_path, height)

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

    def render_layout(
        self,
        canvas: Image.Image,
        layout: TextLayout,
        box: Tuple[float, float, float, float],  # (x0, y0, x1, y1) in top-down screen pixels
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
    ) -> None:
        """Render a measured TextLayout onto an RGBA Pillow canvas (top-down pixel coords)."""
        if not layout.lines or alpha <= 0.001:
            return
        bx0, by0, bx1, by1 = box
        bw = max(0.0, bx1 - bx0)
        bh = max(0.0, by1 - by0)

        # Clip region
        cw, ch = canvas.size
        if clip_rect is not None:
            cx0, cy0, cx1, cy1 = clip_rect
        else:
            cx0, cy0, cx1, cy1 = 0, 0, cw, ch
        cx0 = max(0, min(cw, int(cx0)))
        cy0 = max(0, min(ch, int(cy0)))
        cx1 = max(cx0, min(cw, int(cx1)))
        cy1 = max(cy0, min(ch, int(cy1)))
        if cx1 <= cx0 or cy1 <= cy0:
            return

        # Compute vertical start y in top-down screen coords
        jv = (justify_v or "MIDDLE").upper()
        if jv == "TOP":
            cur_y = by0
        elif jv == "BOTTOM":
            cur_y = by1 - layout.string_height
        else:
            cur_y = by0 + (bh - layout.string_height) * 0.5

        ft, _, _ = self.get_ft_font(font_path, height)
        flags_u = (flags or "").upper()
        stroke_w = 2 if "THICKOUTLINE" in flags_u else (1 if "OUTLINE" in flags_u else 0)
        sx, sy = shadow_offset
        # WoW shadow y is positive-up, so negate for top-down screen coords
        has_shadow = (sx != 0 or sy != 0) and shadow_color[3] > 0.01
        sh_dx, sh_dy = sx, -sy

        # Create a tight scratch overlay clipped to the intersection of text area + clip rect
        pad = 4 + stroke_w + int(max(abs(sh_dx), abs(sh_dy)))
        ox0 = max(cx0, int(bx0) - pad)
        oy0 = max(cy0, int(min(by0, cur_y)) - pad)
        ox1 = min(cx1, int(max(bx1, bx0 + layout.wrapped_width)) + pad)
        oy1 = min(cy1, int(max(by1, cur_y + layout.string_height)) + pad)
        if ox1 <= ox0 or oy1 <= oy0:
            return

        overlay = Image.new("RGBA", (ox1 - ox0, oy1 - oy0), (0, 0, 0, 0))
        draw = ImageDraw.Draw(overlay)
        jh = (justify_h or "LEFT").upper()

        for ln in layout.lines:
            if jh == "CENTER":
                cur_x = bx0 + (bw - ln.width) * 0.5
            elif jh == "RIGHT":
                cur_x = bx1 - ln.width
            else:
                cur_x = bx0

            for p in ln.pieces:
                if p.kind == "text":
                    if p.text:
                        lx = cur_x - ox0
                        ly = cur_y - oy0
                        r, g, b, pa = p.color
                        fa = max(0, min(255, int(round(pa * alpha * 255))))
                        fill = (int(round(r * 255)), int(round(g * 255)), int(round(b * 255)), fa)
                        if has_shadow:
                            sr, sg, sb, sa = shadow_color
                            sfill = (
                                int(round(sr * 255)), int(round(sg * 255)), int(round(sb * 255)),
                                max(0, min(255, int(round(sa * pa * alpha * 255)))),
                            )
                            draw.text((lx + sh_dx, ly + sh_dy), p.text, font=ft, fill=sfill)
                        if stroke_w > 0:
                            sfill = (0, 0, 0, fa)
                            draw.text(
                                (lx, ly), p.text, font=ft, fill=fill,
                                stroke_width=stroke_w, stroke_fill=sfill,
                            )
                        else:
                            draw.text((lx, ly), p.text, font=ft, fill=fill)
                    cur_x += p.width
                else:
                    # Inline texture or atlas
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
                        # Vertically center inline icon against line height (WoW yoff is positive-up)
                        iy = int(round(cur_y + (ln.height - ih) * 0.5 - p.yoff - oy0))
                        overlay.alpha_composite(img, (ix, iy))
                    cur_x += p.width

            cur_y += ln.height + max(0.0, line_spacing)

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
