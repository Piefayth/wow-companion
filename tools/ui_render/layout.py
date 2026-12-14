"""Exact topological WoW anchor, scale, scroll, and clip-rect constraint solver.

WoW UI Coordinate System:
- Origin at bottom-left of UIParent: x increases right, y increases UP.
- Rects are represented as (left, bottom, right, top) with left <= right and bottom <= top.
- Screen-space conversion (top-down for Pillow):
    screen_x0 = left
    screen_y0 = screen_h - top
    screen_x1 = right
    screen_y1 = screen_h - bottom

Supports:
- All 9 WoW anchor points (TOPLEFT, TOP, TOPRIGHT, LEFT, CENTER, RIGHT, BOTTOMLEFT, BOTTOM, BOTTOMRIGHT)
- 1-point + explicit size, 2-point stretch (opposite edges deriving width/height), SetAllPoints
- Relative sibling/ancestor anchors & effective scale inheritance
- ScrollFrame scrollChild offset (-horizScroll, +vertScroll) & SetClipsChildren clip propagation
- Intrinsic FontString sizing (width before wrapped height) via FontEngine
- OnSizeChanged dispatch with bounded cycle guard
- Automated layout sanity audit (overlapping FontStrings & parent/well text overflows)
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Callable, Dict, Iterable, List, Optional, Set, Tuple

from ui_render.assets import AssetStore, FontSpec, get_store
from ui_render.text import FontEngine, TextLayout

POINT_FRACS: Dict[str, Tuple[float, float]] = {
    "TOPLEFT": (0.0, 1.0),
    "TOP": (0.5, 1.0),
    "TOPRIGHT": (1.0, 1.0),
    "LEFT": (0.0, 0.5),
    "CENTER": (0.5, 0.5),
    "RIGHT": (1.0, 0.5),
    "BOTTOMLEFT": (0.0, 0.0),
    "BOTTOM": (0.5, 0.0),
    "BOTTOMRIGHT": (1.0, 0.0),
}


@dataclass
class Anchor:
    point: str
    rel_id: Optional[int]
    rel_point: str
    ox: float = 0.0
    oy: float = 0.0


@dataclass
class LayoutNode:
    node_id: int
    kind: str  # "Frame", "Button", "ScrollFrame", "EditBox", "Slider", "StatusBar", "Texture", "FontString", "Line", ...
    name: Optional[str] = None
    parent_id: Optional[int] = None
    shown: bool = True
    explicit_w: Optional[float] = None
    explicit_h: Optional[float] = None
    scale: float = 1.0
    alpha: float = 1.0
    ignore_parent_alpha: bool = False
    clips_children: bool = False
    is_scroll_frame: bool = False
    scroll_child_id: Optional[int] = None
    scroll_h: float = 0.0
    scroll_v: float = 0.0
    all_points_target: Optional[int] = None  # -1 means parent
    anchors: List[Anchor] = field(default_factory=list)
    # FontString metadata for intrinsic sizing
    text: str = ""
    font_object: Optional[str] = None
    font_file: Optional[str] = None
    font_height: Optional[float] = None
    font_flags: Optional[str] = None
    word_wrap: bool = True
    max_lines: int = 0
    non_space_wrap: bool = False
    indented_word_wrap: bool = False
    line_spacing: float = 0.0
    justify_h: Optional[str] = None
    justify_v: Optional[str] = None
    # Texture/Atlas intrinsic size fallback
    atlas: Optional[str] = None
    texture: Optional[Any] = None
    # StatusBar intrinsic fill texture state
    is_status_bar: bool = False
    status_bar_tex_id: Optional[int] = None
    sb_min: float = 0.0
    sb_max: float = 1.0
    sb_val: float = 0.0
    sb_orientation: str = "HORIZONTAL"


@dataclass
class SolvedRect:
    left: float
    bottom: float
    right: float
    top: float
    eff_scale: float = 1.0
    eff_alpha: float = 1.0
    visible: bool = True
    clip_rect: Optional[Tuple[float, float, float, float]] = None  # WoW coords (l, b, r, t)
    text_layout: Optional[TextLayout] = None

    @property
    def width(self) -> float:
        return max(0.0, self.right - self.left)

    @property
    def height(self) -> float:
        return max(0.0, self.top - self.bottom)

    @property
    def center_x(self) -> float:
        return (self.left + self.right) * 0.5

    @property
    def center_y(self) -> float:
        return (self.bottom + self.top) * 0.5

    def anchor_xy(self, point: str) -> Tuple[float, float]:
        fx, fy = POINT_FRACS.get(point.upper(), (0.5, 0.5))
        return (
            self.left + (self.right - self.left) * fx,
            self.bottom + (self.top - self.bottom) * fy,
        )

    def to_screen_box(self, screen_h: float) -> Tuple[float, float, float, float]:
        return (self.left, screen_h - self.top, self.right, screen_h - self.bottom)


def normalize_anchor_args(parent_id: Optional[int], args: Tuple[Any, ...], resolve_id: Callable[[Any], Optional[int]]) -> Anchor:
    """Normalize WoW's overloaded SetPoint(...) signatures into an Anchor."""
    point = str(args[0]).upper() if args else "CENTER"
    if point not in POINT_FRACS:
        point = "CENTER"
    n = len(args)
    if n == 1:
        return Anchor(point, parent_id, point, 0.0, 0.0)
    if n >= 2 and isinstance(args[1], (int, float)):
        ox = float(args[1])
        oy = float(args[2]) if n >= 3 and isinstance(args[2], (int, float)) else 0.0
        return Anchor(point, parent_id, point, ox, oy)
    rel_id = resolve_id(args[1]) if n >= 2 else parent_id
    if rel_id is None:
        rel_id = parent_id
    if n == 2:
        return Anchor(point, rel_id, point, 0.0, 0.0)
    if n >= 3 and isinstance(args[2], (int, float)):
        ox = float(args[2])
        oy = float(args[3]) if n >= 4 and isinstance(args[3], (int, float)) else 0.0
        return Anchor(point, rel_id, point, ox, oy)
    rel_point = str(args[2]).upper() if args[2] is not None else point
    if rel_point not in POINT_FRACS:
        rel_point = point
    ox = float(args[3]) if n >= 4 and isinstance(args[3], (int, float)) else 0.0
    oy = float(args[4]) if n >= 5 and isinstance(args[4], (int, float)) else 0.0
    return Anchor(point, rel_id, rel_point, ox, oy)


def _intersect_rects(
    a: Optional[Tuple[float, float, float, float]],
    b: Optional[Tuple[float, float, float, float]],
) -> Optional[Tuple[float, float, float, float]]:
    if a is None:
        return b
    if b is None:
        return a
    l = max(a[0], b[0])
    bt = max(a[1], b[1])
    r = max(l, min(a[2], b[2]))
    t = max(bt, min(a[3], b[3]))
    return (l, bt, r, t)


def _solve_axis(constraints: Dict[str, float], fallback_size: float, default_start: float, is_vertical: bool) -> Tuple[float, float]:
    """Solve 1D interval (low, high) from edge/center constraints.
    For horizontal: keys in {'LEFT', 'CENTER', 'RIGHT'}.
    For vertical:   keys in {'BOTTOM', 'CENTER', 'TOP'}.
    """
    lo_key = "BOTTOM" if is_vertical else "LEFT"
    hi_key = "TOP" if is_vertical else "RIGHT"

    has_lo = lo_key in constraints
    has_hi = hi_key in constraints
    has_mid = "CENTER" in constraints

    if has_lo and has_hi:
        lo, hi = constraints[lo_key], constraints[hi_key]
        if hi < lo:
            hi = lo
        return lo, hi
    if has_lo and has_mid:
        lo = constraints[lo_key]
        mid = constraints["CENTER"]
        half = max(0.0, mid - lo)
        return lo, lo + 2.0 * half
    if has_hi and has_mid:
        hi = constraints[hi_key]
        mid = constraints["CENTER"]
        half = max(0.0, hi - mid)
        return hi - 2.0 * half, hi
    size = max(0.0, fallback_size)
    if has_lo:
        lo = constraints[lo_key]
        return lo, lo + size
    if has_hi:
        hi = constraints[hi_key]
        return hi - size, hi
    if has_mid:
        mid = constraints["CENTER"]
        return mid - size * 0.5, mid + size * 0.5
    return default_start, default_start + size


class LayoutSolver:
    """Topological WoW layout solver over LayoutNodes."""

    def __init__(
        self,
        screen_w: float = 1280.0,
        screen_h: float = 720.0,
        ui_scale: float = 1.0,
        pixel_ratio: float = 1.0,
        assets: Optional[AssetStore] = None,
        font_engine: Optional[FontEngine] = None,
    ):
        self.screen_w = float(screen_w)
        self.screen_h = float(screen_h)
        self.ui_scale = float(ui_scale)
        self.pixel_ratio = max(1e-4, float(pixel_ratio))
        self.assets = assets or get_store()
        self.fonts = font_engine or FontEngine(self.assets)

    def _font_params(self, node: LayoutNode) -> Tuple[str, float, str, float, Tuple[float, float, float, float]]:
        if node.font_file:
            fpath = node.font_file
            fheight = node.font_height if (node.font_height is not None and node.font_height > 0) else 12.0
            fflags = node.font_flags or ""
            spacing = node.line_spacing or 0.0
            return fpath, fheight, fflags, spacing, (1.0, 1.0, 1.0, 1.0)
        spec: FontSpec = self.assets.get_font_spec(node.font_object) if node.font_object else self.assets.get_font_spec("GameFontNormal")
        fpath = node.font_file or spec.font
        fheight = node.font_height if (node.font_height is not None and node.font_height > 0) else spec.height
        fflags = node.font_flags if node.font_flags is not None else spec.flags
        spacing = node.line_spacing if node.line_spacing else spec.spacing
        return fpath, fheight, fflags, spacing, spec.color

    def solve(
        self,
        nodes: Dict[int, LayoutNode],
        root_id: int,
        on_size_changed: Optional[Callable[[int, float, float], None]] = None,
        prev_sizes: Optional[Dict[int, Tuple[float, float]]] = None,
        max_passes: int = 6,
    ) -> Dict[int, SolvedRect]:
        """Solve every node's exact WoW rect, scale, alpha, visibility, and clip rect."""
        if prev_sizes is None:
            prev_sizes = {}
        size_fire_counts: Dict[int, int] = {}
        solved: Dict[int, SolvedRect] = {}

        for _pass in range(max_passes):
            solved = self._solve_once(nodes, root_id)
            if on_size_changed is None:
                break
            changed: List[Tuple[int, float, float]] = []
            for nid, rect in solved.items():
                if nid == root_id:
                    continue
                node = nodes.get(nid)
                if not node or node.kind in ("Texture", "FontString", "Line", "AnimationGroup", "Animation"):
                    continue
                w, h = rect.width, rect.height
                old = prev_sizes.get(nid)
                if old is None or abs(old[0] - w) > 0.05 or abs(old[1] - h) > 0.05:
                    cnt = size_fire_counts.get(nid, 0)
                    if cnt < 4:
                        size_fire_counts[nid] = cnt + 1
                        prev_sizes[nid] = (w, h)
                        changed.append((nid, w, h))
            if not changed:
                break
            for nid, w, h in changed:
                on_size_changed(nid, w, h)
        return solved

    def _solve_once(self, nodes: Dict[int, LayoutNode], root_id: int) -> Dict[int, SolvedRect]:
        # Map scrollChild -> parent ScrollFrame and _sbTex -> parent StatusBar
        scroll_host_of: Dict[int, int] = {}
        sb_host_of: Dict[int, int] = {}
        for nid, nd in nodes.items():
            if nd.is_scroll_frame and nd.scroll_child_id is not None:
                scroll_host_of[nd.scroll_child_id] = nid
            if nd.is_status_bar and nd.status_bar_tex_id is not None:
                sb_host_of[nd.status_bar_tex_id] = nid

        # Compute topological evaluation order (parents + anchor relativeTo targets first)
        order: List[int] = []
        state: Dict[int, int] = {}  # 0=unvisited, 1=visiting, 2=visited

        def visit(nid: int) -> None:
            st = state.get(nid, 0)
            if st != 0:
                return
            state[nid] = 1
            nd = nodes.get(nid)
            if nd is not None:
                if nd.parent_id is not None and nd.parent_id in nodes:
                    visit(nd.parent_id)
                if nid in scroll_host_of and scroll_host_of[nid] in nodes:
                    visit(scroll_host_of[nid])
                if nid in sb_host_of and sb_host_of[nid] in nodes:
                    visit(sb_host_of[nid])
                if nd.all_points_target is not None:
                    tgt = nd.parent_id if nd.all_points_target == -1 else nd.all_points_target
                    if tgt is not None and tgt in nodes:
                        visit(tgt)
                for a in nd.anchors:
                    if a.rel_id is not None and a.rel_id in nodes:
                        visit(a.rel_id)
            state[nid] = 2
            order.append(nid)

        if root_id in nodes:
            visit(root_id)
        for nid in nodes:
            visit(nid)

        solved: Dict[int, SolvedRect] = {}
        root_nd = nodes.get(root_id)
        root_ui_scale = (root_nd.scale if (root_nd is not None and root_nd.scale) else self.ui_scale) or 1.0
        root_rect = SolvedRect(
            left=0.0, bottom=0.0, right=self.screen_w, top=self.screen_h,
            eff_scale=root_ui_scale * self.pixel_ratio, eff_alpha=1.0, visible=True,
            clip_rect=(0.0, 0.0, self.screen_w, self.screen_h),
        )
        solved[root_id] = root_rect

        for nid in order:
            if nid == root_id:
                continue
            nd = nodes[nid]
            parent_r = solved.get(nd.parent_id, root_rect) if nd.parent_id is not None else root_rect

            eff_scale = (parent_r.eff_scale * (nd.scale or 1.0)) if nd.parent_id is not None else (nd.scale or 1.0)
            visible = bool(nd.shown and (parent_r.visible if nd.parent_id is not None else True))
            if nd.ignore_parent_alpha or nd.parent_id is None:
                eff_alpha = max(0.0, min(1.0, float(nd.alpha)))
            else:
                eff_alpha = max(0.0, min(1.0, parent_r.eff_alpha * float(nd.alpha)))

            # Build effective anchor list
            anchors: List[Anchor]
            if nd.all_points_target is not None:
                tgt = nd.parent_id if nd.all_points_target == -1 else nd.all_points_target
                if tgt is None:
                    tgt = root_id
                anchors = [
                    Anchor("TOPLEFT", tgt, "TOPLEFT", 0.0, 0.0),
                    Anchor("BOTTOMRIGHT", tgt, "BOTTOMRIGHT", 0.0, 0.0),
                ]
            else:
                anchors = nd.anchors

            # ScrollChild special placement: anchored to its ScrollFrame shifted by (-scroll_h, +scroll_v)
            if nid in scroll_host_of:
                host_id = scroll_host_of[nid]
                host_nd = nodes[host_id]
                host_r = solved.get(host_id, parent_r)
                sw = (nd.explicit_w * eff_scale) if (nd.explicit_w is not None and nd.explicit_w > 0) else host_r.width
                sh = (nd.explicit_h * eff_scale) if (nd.explicit_h is not None and nd.explicit_h > 0) else host_r.height
                left = host_r.left - host_nd.scroll_h * host_r.eff_scale
                top = host_r.top + host_nd.scroll_v * host_r.eff_scale
                right = left + sw
                bottom = top - sh
                clip = _intersect_rects(host_r.clip_rect, (host_r.left, host_r.bottom, host_r.right, host_r.top))
                solved[nid] = SolvedRect(
                    left=left, bottom=bottom, right=right, top=top,
                    eff_scale=eff_scale, eff_alpha=eff_alpha, visible=visible, clip_rect=clip,
                )
                continue

            # StatusBar intrinsic fill texture: spans [0, frac] along bar orientation even with 0 explicit anchors
            if nid in sb_host_of:
                host_id = sb_host_of[nid]
                host_nd = nodes[host_id]
                host_r = solved.get(host_id, parent_r)
                lo, hi, val = host_nd.sb_min, host_nd.sb_max, host_nd.sb_val
                frac = 0.0 if hi <= lo else max(0.0, min(1.0, (val - lo) / (hi - lo)))
                if host_nd.sb_orientation.upper() == "VERTICAL":
                    left, right = host_r.left, host_r.right
                    bottom, top = host_r.bottom, host_r.bottom + host_r.height * frac
                else:
                    left, right = host_r.left, host_r.left + host_r.width * frac
                    bottom, top = host_r.bottom, host_r.top
                solved[nid] = SolvedRect(
                    left=left, bottom=bottom, right=right, top=top,
                    eff_scale=eff_scale, eff_alpha=eff_alpha,
                    visible=bool(visible and frac > 0.0),
                    clip_rect=host_r.clip_rect,
                )
                continue

            # In WoW, unanchored Regions (e.g., hidden width-measurement FontStrings with 0 SetPoints)
            # have no valid screen rect and are never rendered.
            if not anchors and nd.kind in ("FontString", "Texture"):
                visible = False

            h_cons: Dict[str, float] = {}
            v_cons: Dict[str, float] = {}
            # In WoW, a pure edge point like RIGHT/LEFT only constrains vertical CENTER if no
            # explicit TOP/BOTTOM anchor is present (and TOP/BOTTOM only constrains horizontal
            # CENTER if no explicit LEFT/RIGHT anchor is present). Otherwise TOPLEFT + RIGHT +
            # SetHeight(36) stretches horizontally while preserving the explicit height!
            has_explicit_h = any(("LEFT" in a.point.upper() or "RIGHT" in a.point.upper()) for a in anchors)
            has_explicit_v = any(("TOP" in a.point.upper() or "BOTTOM" in a.point.upper()) for a in anchors)
            for a in anchors:
                rel_r = solved.get(a.rel_id, parent_r) if a.rel_id is not None else parent_r
                rx, ry = rel_r.anchor_xy(a.rel_point)
                ax = rx + a.ox * eff_scale
                ay = ry + a.oy * eff_scale
                pt = a.point.upper()
                if "LEFT" in pt:
                    h_cons["LEFT"] = ax
                elif "RIGHT" in pt:
                    h_cons["RIGHT"] = ax
                elif not has_explicit_h:
                    h_cons["CENTER"] = ax
                if "TOP" in pt:
                    v_cons["TOP"] = ay
                elif "BOTTOM" in pt:
                    v_cons["BOTTOM"] = ay
                elif not has_explicit_v:
                    v_cons["CENTER"] = ay

            # Stage 1: Determine fallback width & solve horizontal span
            fallback_w = 0.0
            if nd.explicit_w is not None and nd.explicit_w > 0:
                fallback_w = nd.explicit_w * eff_scale
            elif nd.kind == "FontString" and visible and nd.text:
                fpath, fheight, _, spacing, fcolor = self._font_params(nd)
                pre = self.fonts.layout_text(
                    nd.text, fpath, fheight * eff_scale, default_color=fcolor,
                    max_width=0.0, word_wrap=False, line_spacing=spacing * eff_scale,
                    markup_scale=eff_scale,
                )
                fallback_w = pre.unbounded_width
            elif nd.kind == "Texture" and nd.atlas:
                info = self.assets.get_atlas_info(nd.atlas)
                if info:
                    fallback_w = float(info.override_width or info.width) * eff_scale

            left, right = _solve_axis(h_cons, fallback_w, parent_r.left, is_vertical=False)
            solved_w = max(0.0, right - left)

            # Stage 2: FontString text layout at solved horizontal width -> intrinsic height
            tlayout: Optional[TextLayout] = None
            fallback_h = 0.0
            if nd.kind == "FontString":
                if visible and nd.text:
                    fpath, fheight, _, spacing, fcolor = self._font_params(nd)
                    # Constrain wrap width only when explicit width or 2 horizontal constraints exist
                    has_constrained_w = (nd.explicit_w is not None and nd.explicit_w > 0) or (len(h_cons) >= 2)
                    wrap_w = solved_w if has_constrained_w else 0.0
                    tlayout = self.fonts.layout_text(
                        nd.text, fpath, fheight * eff_scale, default_color=fcolor,
                        max_width=wrap_w,
                        word_wrap=nd.word_wrap,
                        max_lines=nd.max_lines,
                        non_space_wrap=nd.non_space_wrap,
                        indented_word_wrap=nd.indented_word_wrap,
                        line_spacing=spacing * eff_scale,
                        markup_scale=eff_scale,
                    )
                    if not has_constrained_w:
                        # Re-solve horizontal alignment with exact text width
                        left, right = _solve_axis(h_cons, tlayout.string_width, parent_r.left, is_vertical=False)
                    if nd.explicit_h is not None and nd.explicit_h > 0:
                        fallback_h = nd.explicit_h * eff_scale
                    else:
                        fallback_h = tlayout.string_height if tlayout.string_height > 0 else tlayout.line_height
                elif nd.explicit_h is not None and nd.explicit_h > 0:
                    fallback_h = nd.explicit_h * eff_scale
                else:
                    fallback_h = (nd.font_height or 12.0) * eff_scale
            elif nd.explicit_h is not None and nd.explicit_h > 0:
                fallback_h = nd.explicit_h * eff_scale
            elif nd.kind == "Texture" and nd.atlas:
                info = self.assets.get_atlas_info(nd.atlas)
                if info:
                    fallback_h = float(info.override_height or info.height) * eff_scale

            bottom, top = _solve_axis(v_cons, fallback_h, parent_r.bottom, is_vertical=True)

            # Clip propagation
            clip = parent_r.clip_rect
            if nd.is_scroll_frame or nd.clips_children:
                clip = _intersect_rects(clip, (left, bottom, right, top))

            solved[nid] = SolvedRect(
                left=left, bottom=bottom, right=right, top=top,
                eff_scale=eff_scale, eff_alpha=eff_alpha, visible=visible,
                clip_rect=clip, text_layout=tlayout,
            )

        return solved


def audit_layout(
    nodes: Dict[int, LayoutNode],
    solved: Dict[int, SolvedRect],
    screen_w: float,
    screen_h: float,
) -> Dict[str, Any]:
    """Automated Feed B layout sanity checker:
    1. Detects unintentional overlapping visible non-empty FontStrings in the same clip box.
    2. Detects unexpected text overflows outside parent/clip well bounds.
    """
    visible_fs: List[Tuple[int, LayoutNode, SolvedRect, Tuple[float, float, float, float]]] = []
    overflows: List[Dict[str, Any]] = []

    for nid, nd in nodes.items():
        if nd.kind != "FontString":
            continue
        r = solved.get(nid)
        if not r or not r.visible or r.eff_alpha < 0.05:
            continue
        txt = (nd.text or "").strip()
        if not txt:
            continue
        if r.width <= 0.5 or r.height <= 0.5:
            continue
        # Intersect with clip rect; skip if completely clipped out
        box = (r.left, r.bottom, r.right, r.top)
        if r.clip_rect is not None:
            cl, cb, cr, ct = r.clip_rect
            if box[2] <= cl + 0.5 or box[0] >= cr - 0.5 or box[3] <= cb + 0.5 or box[1] >= ct - 0.5:
                continue
        # Also skip if completely offscreen
        if box[2] <= 0 or box[0] >= screen_w or box[3] <= 0 or box[1] >= screen_h:
            continue

        # Tighten box horizontally to actual drawn string width for overlap accuracy
        drawn_w = r.text_layout.wrapped_width if r.text_layout else r.width
        jh = (nd.justify_h or "LEFT").upper()
        if jh == "RIGHT":
            tx0, tx1 = r.right - min(drawn_w, r.width), r.right
        elif jh == "CENTER":
            mid = r.center_x
            half = min(drawn_w, r.width) * 0.5
            tx0, tx1 = mid - half, mid + half
        else:
            tx0, tx1 = r.left, r.left + min(drawn_w, r.width)
        drawn_h = r.text_layout.string_height if r.text_layout else r.height
        jv = (nd.justify_v or "MIDDLE").upper()
        if jv == "TOP":
            ty0, ty1 = r.top - min(drawn_h, r.height), r.top
        elif jv == "BOTTOM":
            ty0, ty1 = r.bottom, r.bottom + min(drawn_h, r.height)
        else:
            mid = r.center_y
            half = min(drawn_h, r.height) * 0.5
            ty0, ty1 = mid - half, mid + half

        tbox = (tx0, ty0, tx1, ty1)
        visible_fs.append((nid, nd, r, tbox))

        # Check horizontal overflow beyond parent bounds when unclipped and unconstrained
        if nd.parent_id is not None and nd.parent_id in solved:
            pr = solved[nd.parent_id]
            sc = max(1.0, r.eff_scale)
            # Only flag significant overflow (> 6 logical UI units) when parent has substantial width (> 40 UI units)
            # and is not a tiny icon/anchor container or clipped scroll child
            if pr.width >= 40.0 * sc and not pr.clip_rect == (pr.left, pr.bottom, pr.right, pr.top):
                if r.text_layout and not r.text_layout.truncated and drawn_w > 0:
                    if (tx0 < pr.left - 6.0 * sc or tx1 > pr.right + 6.0 * sc) and pr.width < screen_w * 0.99:
                        # Exclude labels intentionally anchored outside their parent (e.g., L1/R1 bumper glyphs beside tabs)
                        starts_inside = (tx1 > pr.left + 1.0 * sc) and (tx0 < pr.right - 1.0 * sc)
                        if starts_inside and not any(a.rel_id != nd.parent_id for a in nd.anchors):
                            overflows.append({
                                "node_id": nid,
                                "text": txt[:60],
                                "text_box": [round(v, 1) for v in tbox],
                                "parent_box": [round(v, 1) for v in (pr.left, pr.bottom, pr.right, pr.top)],
                            })

    # Pairwise overlap check within same clip rect
    overlaps: List[Dict[str, Any]] = []
    for i in range(len(visible_fs)):
        id_a, nd_a, r_a, ba = visible_fs[i]
        for j in range(i + 1, len(visible_fs)):
            id_b, nd_b, r_b, bb = visible_fs[j]
            if r_a.clip_rect != r_b.clip_rect:
                continue
            # Require meaningful 2D intersection (> 3 logical UI units in BOTH axes)
            tol = 3.0 * max(1.0, min(r_a.eff_scale, r_b.eff_scale))
            ix = min(ba[2], bb[2]) - max(ba[0], bb[0])
            iy = min(ba[3], bb[3]) - max(ba[1], bb[1])
            if ix > tol and iy > tol:
                overlaps.append({
                    "a_id": id_a, "a_text": nd_a.text[:50], "a_box": [round(v, 1) for v in ba],
                    "b_id": id_b, "b_text": nd_b.text[:50], "b_box": [round(v, 1) for v in bb],
                    "overlap_px": [round(ix, 1), round(iy, 1)],
                })

    return {
        "visible_fontstrings": len(visible_fs),
        "overlap_count": len(overlaps),
        "overlaps": overlaps[:20],
        "overflow_count": len(overflows),
        "overflows": overflows[:20],
    }
