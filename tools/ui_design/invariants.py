"""Executable UI design laws and live gamepad/mouse input crawler on Session.

Enforces docs/ui-style.md, docs/ui-layout.md, and promoted player taste rules
mechanically so any model (Claude, Gemini, Codex, etc.) is checked against the
exact same deterministic invariants before a critic or human reviews pixels.
"""
from __future__ import annotations

import re
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

TOOLS_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = TOOLS_DIR.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from wowsim.native import Session, populated_session  # noqa: E402
from wowsim.storyboard import (  # noqa: E402
    non_blank_metrics,
    run_filmstrip,
)

# Files that legitimately define visual primitives (exempt from page-level raw-texture lint)
STYLE_PRIMITIVE_FILES = frozenset({
    "Style.lua",
    "StyleControls.lua",
    "StyleTip.lua",
    "StyleSummary.lua",
    "StyleList.lua",
    "Window.lua",
    "Drawer.lua",
    "ChatTab.lua",
    "ScrollBar.lua",
    "ConvLooks.lua",
    "ConvMenu.lua",
    "Chart.lua",
    "Map.lua",
    "MapView.lua",
    "Panel.lua",
    "PanelBuild.lua",
    "Transcript.lua",
    "ChatWheel.lua",
    "Pad.lua",
    "Lamp.lua",
})

# Screens that MUST show a populated side/detail panel in full/medium layout
SPLIT_PANE_SCREENS = frozenset({
    "compendium:home",
    "compendium:zone",
    "counter:front",
    "counter:sell",
    "counter:posts",
    "mailbox:inbox",
    "errands:front",
})

_RE_COLOR_TEXTURE = re.compile(r":SetColorTexture\s*\(")
_RE_CREATE_FONT = re.compile(r"\bCreateFont\s*\(")
_RE_SET_FONT = re.compile(r":SetFont\s*\(")


@dataclass
class Violation:
    rule: str
    severity: str  # "error" | "warn"
    screen: str
    message: str
    evidence: Dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> Dict[str, Any]:
        return asdict(self)


@dataclass
class CrawlReport:
    screen: str
    pad_steps: int = 0
    pad_unique_stops: List[str] = field(default_factory=list)
    door_pushed: bool = False
    door_pop_restored_ident: Optional[bool] = None
    mouse_hovers: int = 0
    mouse_legend_hidden: Optional[bool] = None
    violations: List[Violation] = field(default_factory=list)

    @property
    def passed(self) -> bool:
        return not any(v.severity == "error" for v in self.violations)

    def to_dict(self) -> Dict[str, Any]:
        d = asdict(self)
        d["passed"] = self.passed
        return d


@dataclass
class InvariantReport:
    screens_checked: List[str] = field(default_factory=list)
    violations: List[Violation] = field(default_factory=list)
    crawls: List[CrawlReport] = field(default_factory=list)
    metrics: Dict[str, Any] = field(default_factory=dict)

    @property
    def errors(self) -> List[Violation]:
        return [v for v in self.violations if v.severity == "error"]

    @property
    def warnings(self) -> List[Violation]:
        return [v for v in self.violations if v.severity == "warn"]

    @property
    def passed(self) -> bool:
        return len(self.errors) == 0 and all(c.passed for c in self.crawls)

    def to_dict(self) -> Dict[str, Any]:
        return {
            "passed": self.passed,
            "error_count": len(self.errors),
            "warning_count": len(self.warnings),
            "screens_checked": self.screens_checked,
            "violations": [v.to_dict() for v in self.violations],
            "crawls": [c.to_dict() for c in self.crawls],
            "metrics": self.metrics,
        }


def check_style_purity(lua_paths: Sequence[Path]) -> List[Violation]:
    """Static AST-level style guide check on page Lua files (docs/ui-style.md §2).

    Pages compose WC.Style parts — they never draw ad-hoc SetColorTexture looks or
    construct ad-hoc font objects outside the designated primitive modules.
    """
    violations: List[Violation] = []
    for raw_path in lua_paths:
        p = Path(raw_path)
        if not p.is_file() or p.suffix.lower() != ".lua":
            continue
        if p.name in STYLE_PRIMITIVE_FILES:
            continue
        rel = p.relative_to(REPO_ROOT).as_posix() if p.is_relative_to(REPO_ROOT) else str(p)
        lines = p.read_text(encoding="utf-8-sig", errors="replace").splitlines()
        for idx, line in enumerate(lines, start=1):
            code = line.split("--", 1)[0]
            if not code.strip():
                continue
            if _RE_COLOR_TEXTURE.search(code):
                uses_style_token = bool(re.search(r":SetColorTexture\s*\(\s*(?:S|Style|WC\.Style)\.", code))
                violations.append(Violation(
                    rule="style.no_raw_color_texture",
                    severity="warn" if uses_style_token else "error",
                    screen=rel,
                    message=f"{rel}:{idx} calls :SetColorTexture directly outside Style.lua (compose WC.Style parts instead)",
                    evidence={"file": rel, "line": idx, "code": code.strip()},
                ))
            if _RE_CREATE_FONT.search(code):
                violations.append(Violation(
                    rule="style.no_raw_font_object",
                    severity="error",
                    screen=rel,
                    message=f"{rel}:{idx} calls CreateFont directly outside Style.lua",
                    evidence={"file": rel, "line": idx, "code": code.strip()},
                ))
            if _RE_SET_FONT.search(code):
                violations.append(Violation(
                    rule="style.no_raw_set_font",
                    severity="warn",
                    screen=rel,
                    message=f"{rel}:{idx} calls :SetFont directly outside Style.lua (use Style font faces)",
                    evidence={"file": rel, "line": idx, "code": code.strip()},
                ))
    return violations


_LUA_INSPECT_ACTIVE_SCREEN = r"""
local function inspect()
    local res = {
        tab = nil,
        owner_kind = nil,
        place_id = nil,
        nav_depth = 0,
        chosen = nil,
        mouse_mode = (WC and WC.Mouse and WC.Mouse()) == true,
        legend_shown = false,
        item_count = 0,
        stop_count = 0,
        dual_press_hold = {},
        focusable_labels = {},
        lit_rows = 0,
        dash_unknowns = {},
        has_side_panel = false,
        side_panel_w = 0,
        side_panel_h = 0,
        side_panel_text_count = 0,
        side_panel_tex_count = 0,
        chips_shown = false,
        chip_count = 0,
        loading_bar_shown = false,
    }
    local win = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
    if win then
        res.tab = win:GetAttribute("tab")
        if win.legend and win.legend.IsShown and win.legend:IsShown() then
            res.legend_shown = true
        end
    end

    local function countInk(frame)
        local texts, texs = 0, 0
        local seen = {}
        local function walk(f)
            if not f or seen[f] then return end
            seen[f] = true
            if f.IsShown and not f:IsShown() then return end
            if f:GetObjectType() == "FontString" then
                local t = f.GetText and f:GetText() or f.text
                if type(t) == "string" and t:match("%S") then
                    texts = texts + 1
                end
            elseif f:GetObjectType() == "Texture" then
                if f:GetTexture() or f:GetAtlas() then
                    texs = texs + 1
                end
            end
            for _, ch in ipairs({f:GetChildren()}) do walk(ch) end
            for _, ch in ipairs({f:GetRegions()}) do walk(ch) end
        end
        walk(frame)
        return texts, texs
    end

    local function scanItems(items, rows, chosen)
        if type(items) ~= "table" then return end
        res.item_count = #items
        for i, it in ipairs(items) do
            if type(it) == "table" then
                local isStop = WC.Row.IsStop(it)
                if isStop then
                    res.stop_count = res.stop_count + 1
                end
                -- Rule: heading/label row must NEVER be a focusable stop
                if (it.label or it.heading) and not it.kind and isStop then
                    res.focusable_labels[#res.focusable_labels + 1] = {
                        index = i, ident = tostring(it.ident or it.key or i), name = tostring(it.label or it.name or ""),
                    }
                end
                -- Rule: NEVER both a press/navigate AND a hold action on the same row
                local hasNav = (it.go ~= nil) or (it.dest ~= nil) or (it.kind == "door")
                local hasHold = (type(it.press) == "table" and it.press.hold ~= nil and it.press.hold ~= false)
                    or (type(it.action) == "table" and it.action.hold ~= nil and it.action.hold ~= false)
                local hasImmediatePress = type(it.press) == "table" and (it.press.fn ~= nil or it.press.macro ~= nil) and not it.press.hold
                if hasHold and (hasNav or hasImmediatePress) then
                    res.dual_press_hold[#res.dual_press_hold + 1] = {
                        index = i,
                        ident = tostring(it.ident or it.key or i),
                        name = tostring(it.name or ""),
                        kind = tostring(it.kind or ""),
                        hasNav = hasNav,
                        hasHold = hasHold,
                    }
                end
                -- Rule: cells / facts should use Style.UNKNOWN ("?"), not raw "-" or "--"
                if type(it.cells) == "table" then
                    for ci, cv in ipairs(it.cells) do
                        local txt = type(cv) == "table" and cv.text or cv
                        if txt == "-" or txt == "--" or txt == "N/A" then
                            res.dash_unknowns[#res.dash_unknowns + 1] = {
                                index = i, cell = ci, ident = tostring(it.ident or it.key or i), text = tostring(txt),
                            }
                        end
                    end
                end
                if it.kind == "door" or it.go ~= nil or it.dest ~= nil then
                    if it==chosen then res.chosen_door = not WC.Row.IsDim(it) end
                end
            end
        end
        for _,row in ipairs(rows) do
            if row:IsVisible() and (row.chosen or (row.lit and row.lit:IsShown())) then
                res.lit_rows=res.lit_rows+1
            end
        end
    end

    local W = WowCompanionCompendium
    local book = W.BookUI
    local activeOwner,det
    if book.page and book.page:IsVisible() then
        local rows = W.BookList
        activeOwner,det=book,W.BookPreview.frame()
        res.owner_kind=book.name
        res.nav_depth=W.BookNav:Depth()
        res.chosen=rows.ident(rows.selected())
        scanItems(rows.items(),rows.pool(),rows.selectedItem())
    else
        for name,owner in pairs(WC.Kept("RowOwners")) do
            local page=owner.page
            if name~="Panel" and page and page.scroll and page.scroll:IsVisible() then
                activeOwner,det=owner,page.detail
                res.owner_kind=name
                res.chosen=owner.chosen
                res.nav_depth=owner.nav:Depth()
                scanItems(owner.items,owner.list.rows,owner:Chosen())
                break
            end
        end
    end
    if activeOwner then
        local top=activeOwner:Top()
        local place=top and (top.place or top)
        res.place_id=place and (place.id or place.kind)
        if det and det:IsVisible() then
            res.has_side_panel = true
            res.side_panel_w = det:GetWidth() or 0
            res.side_panel_h = det:GetHeight() or 0
            res.side_panel_text_count, res.side_panel_tex_count = countInk(det)
        end
        if activeOwner.chips and activeOwner.chips:IsVisible() then
            res.chips_shown = true
        end
        if activeOwner.header and activeOwner.header.progress and activeOwner.header.progress:IsVisible() then
            res.loading_bar_shown = true
        end
    end

    return res
end
return inspect()
"""


def _inspect_live_screen(sim: Session) -> Dict[str, Any]:
    return sim.script(_LUA_INSPECT_ACTIVE_SCREEN, name="@ui_design_inspect.lua")


def check_screen_invariants(
    sim: Session,
    screen: str,
    state: str = "populated",
    *,
    require_side_panel: Optional[bool] = None,
) -> Tuple[List[Violation], Dict[str, Any]]:
    """Run all deterministic runtime + layout invariants on the currently open Session screen."""
    violations: List[Violation] = []
    label = f"{screen}@{state}"

    # 1. Runtime cleanliness (0 Lua errors, 0 WC.Problems)
    errors = sim.lua_errors
    if errors:
        violations.append(Violation(
            rule="runtime.zero_lua_errors",
            severity="error",
            screen=label,
            message=f"{len(errors)} Lua error(s) on {label}: {errors[0]}",
            evidence={"errors": list(errors[:5])},
        ))
    problems = sim.wc_problems
    if problems:
        violations.append(Violation(
            rule="runtime.zero_wc_problems",
            severity="error",
            screen=label,
            message=f"{len(problems)} WC.Problem(s) on {label}: {problems[0]}",
            evidence={"problems": list(problems[:5])},
        ))

    # 2. Live Lua row/cursor/panel inspection
    info = _inspect_live_screen(sim)

    if info.get("lit_rows", 0) > 1:
        violations.append(Violation(
            rule="nav.single_cursor",
            severity="error",
            screen=label,
            message=f"{info['lit_rows']} lit/chosen rows shown simultaneously (docs/ui-style.md §4: one cursor only)",
            evidence={"lit_rows": info["lit_rows"]},
        ))

    for bad in info.get("dual_press_hold", []):
        violations.append(Violation(
            rule="input.no_press_and_hold",
            severity="error",
            screen=label,
            message=(
                f"Row '{bad.get('name') or bad.get('ident')}' exposes BOTH press/navigate and hold "
                f"(never combine press-to-navigate with hold-to-action)"
            ),
            evidence=bad,
        ))

    for bad in info.get("focusable_labels", []):
        violations.append(Violation(
            rule="nav.headings_never_stops",
            severity="error",
            screen=label,
            message=f"Heading/label '{bad.get('name') or bad.get('ident')}' is focusable (docs/ui-style.md §3)",
            evidence=bad,
        ))

    for bad in info.get("dash_unknowns", []):
        violations.append(Violation(
            rule="style.unknown_uses_question_mark",
            severity="error",
            screen=label,
            message=f"Cell uses '{bad.get('text')}' instead of Style.UNKNOWN ('?') (docs/ui-style.md §3)",
            evidence=bad,
        ))

    if info.get("mouse_mode") and info.get("legend_shown"):
        violations.append(Violation(
            rule="input.mouse_hides_legend",
            severity="error",
            screen=label,
            message="Gamepad legend is still visible in mouse mode (docs/ui-style.md §1)",
        ))

    audit = sim.audit_layout()
    audit_issues = audit["overlaps"] + audit["overflows"]
    if audit_issues:
        violations.append(Violation(
            rule="layout.zero_sanity_issues",
            severity="warn",
            screen=label,
            message=f"{len(audit_issues)} layout sanity issue(s) in the native layout",
            evidence={"sample": audit_issues[:5]},
        ))

    # 4. Side-panel presence & non-empty content check for split-pane screens
    must_have_side = require_side_panel if require_side_panel is not None else (
        screen in SPLIT_PANE_SCREENS and state not in ("narrow", "empty")
    )
    has_side = bool(info.get("has_side_panel"))
    side_texts = int(info.get("side_panel_text_count", 0))
    side_w = float(info.get("side_panel_w", 0))
    side_h = float(info.get("side_panel_h", 0))
    if must_have_side and not has_side:
        violations.append(Violation(
            rule="space.split_pane_preserves_side_panel",
            severity="error",
            screen=label,
            message=f"Split-pane screen '{screen}' lost its side panel (0 visible right-hand panel regions)",
            evidence={"side_panel_w": side_w, "side_panel_h": side_h, "side_panel_texts": side_texts},
        ))
    elif must_have_side and side_texts == 0:
        violations.append(Violation(
            rule="space.side_panel_has_content",
            severity="warn",
            screen=label,
            message=f"Side panel on '{label}' is visible ({side_w:.0f}x{side_h:.0f}) but renders 0 text strings",
            evidence={"side_panel_w": side_w, "side_panel_h": side_h},
        ))

    # 5. Render non-blank visual sanity check
    img = sim.screenshot(crop_window=True)
    non_bg, std_luma = non_blank_metrics(img)
    if non_bg < 0.05 or std_luma < 3.0:
        violations.append(Violation(
            rule="render.non_blank_window",
            severity="error",
            screen=label,
            message=f"Rendered window on '{label}' appears blank (non_bg={non_bg:.3f}, std_luma={std_luma:.2f})",
            evidence={"non_bg": non_bg, "std_luma": std_luma},
        ))

    metrics = {
        "screen": screen,
        "state": state,
        "owner_kind": info.get("owner_kind"),
        "item_count": info.get("item_count", 0),
        "stop_count": info.get("stop_count", 0),
        "has_side_panel": has_side,
        "side_panel_texts": side_texts,
        "non_bg": round(non_bg, 4),
        "std_luma": round(std_luma, 2),
        "audit_issue_count": len(audit_issues),
    }
    return violations, metrics


def crawl_screen_input(
    sim: Session,
    screen: str,
    *,
    max_pad_steps: int = 8,
    test_door_roundtrip: bool = True,
) -> CrawlReport:
    """Actively drive gamepad + mouse input on the open screen and assert navigation laws."""
    report = CrawlReport(screen=screen)
    err_before = len(sim.lua_errors)

    # --- Phase A: Gamepad D-pad traversal ---
    sim.set_input_mode("gamepad")
    sim.tick(0.05, frames=2)

    seen_stops: List[str] = []
    start_info = _inspect_live_screen(sim)
    if start_info.get("chosen"):
        seen_stops.append(str(start_info["chosen"]))

    for _ in range(max_pad_steps):
        assert sim.call("pad", button="DOWN"), "DOWN button press was not dispatched"
        sim.tick(0.05, frames=1)
        report.pad_steps += 1
        cur = _inspect_live_screen(sim)
        if cur.get("lit_rows", 0) > 1:
            report.violations.append(Violation(
                rule="crawl.single_cursor_during_walk",
                severity="error",
                screen=screen,
                message=f"D-pad down step {report.pad_steps} left {cur['lit_rows']} lit rows",
            ))
        ch = cur.get("chosen")
        if ch and str(ch) not in seen_stops:
            seen_stops.append(str(ch))

    # Walk back up to start
    for _ in range(max_pad_steps):
        sim.call("pad", button="UP")
    sim.tick(0.05, frames=2)
    report.pad_unique_stops = seen_stops

    # --- Phase B: Door Push/Pop round-trip (Cross goes in, Circle restores exact ident) ---
    if test_door_roundtrip:
        cur = _inspect_live_screen(sim)
        if cur.get("chosen_door"):
            before_ident = cur.get("chosen")
            before_depth = cur.get("nav_depth", 0)
            sim.call("pad", button="CROSS")
            sim.tick(0.05, frames=3)
            inside = _inspect_live_screen(sim)
            if inside.get("nav_depth", 0) > before_depth:
                report.door_pushed = True
                sim.call("pad", button="CIRCLE")
                sim.tick(0.05, frames=3)
                back = _inspect_live_screen(sim)
                restored = (back.get("nav_depth", 0) == before_depth) and (back.get("chosen") == before_ident)
                report.door_pop_restored_ident = restored
                if not restored:
                    report.violations.append(Violation(
                        rule="nav.pop_restores_cursor_ident",
                        severity="error",
                        screen=screen,
                        message=(
                            f"Circle back did not restore prior cursor: expected depth={before_depth} "
                            f"ident={before_ident!r}, got depth={back.get('nav_depth')} ident={back.get('chosen')!r}"
                        ),
                    ))

    # --- Phase C: Mouse hover & legend-hiding check ---
    sim.set_input_mode("mouse")
    sim.tick(0.05, frames=2)
    m_info = _inspect_live_screen(sim)
    report.mouse_legend_hidden = not bool(m_info.get("legend_shown"))
    if not report.mouse_legend_hidden:
        report.violations.append(Violation(
            rule="input.mouse_hides_legend",
            severity="error",
            screen=screen,
            message="Gamepad legend remained shown after switching to mouse mode",
        ))

    left, bottom, width, height = sim.call("region", name="WowCompanionLog")["wow_rect"]
    screen_h = sim.script("return select(2,GetPhysicalScreenSize())")
    if width > 100 and height > 100:
        for frac_y in (0.25, 0.40, 0.55, 0.70):
            sx = left + width * 0.22
            wow_y = bottom + height - height * frac_y
            sy = screen_h - wow_y
            sim.call("mouse", action="move", x=sx, y=sy)
            sim.tick(0.02, frames=1)
            report.mouse_hovers += 1

    # Restore gamepad mode cleanly
    sim.set_input_mode("gamepad")
    sim.tick(0.05, frames=2)

    if len(sim.lua_errors) > err_before:
        new_errs = sim.lua_errors[err_before:]
        report.violations.append(Violation(
            rule="crawl.zero_lua_errors",
            severity="error",
            screen=screen,
            message=f"Input crawl triggered {len(new_errs)} Lua error(s): {new_errs[0]}",
            evidence={"errors": list(new_errs[:5])},
        ))
    if start_info.get("stop_count", 0) > 1 and len(report.pad_unique_stops) < 2:
        report.violations.append(Violation(
            rule="crawl.dpad_advances_cursor",
            severity="error",
            screen=screen,
            message=(
                f"Screen '{screen}' reports {start_info.get('stop_count')} stops but D-pad crawl "
                f"visited only {len(report.pad_unique_stops)} unique stop(s)"
            ),
            evidence={"stop_count": start_info.get("stop_count"), "visited": report.pad_unique_stops},
        ))
    return report


def check_filmstrip_telemetry(
    scenario_name: str,
    frames: Sequence[Dict[str, Any]],
    *,
    is_home: bool = False,
    max_row_jump_px: float = 8.0,
) -> List[Violation]:
    """Deterministic loading-filmstrip invariants promoted from the Compendium loading audit.

    Checks across frame-by-frame telemetry captured during async transitions:
      1. loading.no_settled_loading_leak: final settled frame must not remain stuck with
         a progress bar at 0%, 'Working out where it is', 'Building the search 0%', etc.
      2. loading.no_cross_frame_row_jump: named rows present in both an earlier frame and
         the settled frame must not shift vertically by more than `max_row_jump_px`.
      3. loading.no_stale_home_footer: non-Home subpages must not flash Home's 'Search'
         footer legend on frame 0.
      4. loading.no_raw_internal_ids: visible strings must not leak raw 'Map 1418',
         'Area 1377', 'Faction 609', or malformed ', …' placeholders.
    """
    violations: List[Violation] = []
    if not frames:
        return violations

    first = frames[0]
    last = frames[-1]

    # 1. No stuck loading indicators or bare ellipsis placeholders on the settled frame
    stuck_bar = bool(last.get("bar_shown")) and (
        re.search(r"(?<![\d.])0%", str(last.get("bar_text", ""))) or last.get("ui_waiting")
    )
    stuck_working = [
        t for t in last.get("placeholder_texts", [])
        if any(k in str(t).lower() for k in ("working out", "building the search", "reading records"))
    ]
    stuck_ellipses = [
        str(t).strip() for t in last.get("visible_texts", [])
        if str(t).strip() in ("…", "...")
    ]
    if stuck_bar or stuck_working or stuck_ellipses:
        violations.append(Violation(
            rule="loading.no_settled_loading_leak",
            severity="error",
            screen=f"filmstrip:{scenario_name}@settled",
            message=(
                f"Settled frame still shows active loading state "
                f"(bar_shown={last.get('bar_shown')}, bar_text={last.get('bar_text')!r}, "
                f"texts={stuck_working}, bare_ellipses={len(stuck_ellipses)})"
            ),
            evidence={
                "bar_shown": last.get("bar_shown"),
                "bar_text": last.get("bar_text"),
                "texts": stuck_working,
                "bare_ellipses": len(stuck_ellipses),
            },
        ))

    # 2. Cross-frame vertical layout jump check on matching named rows
    first_rows = {
        str(r.get("name", "")): float(r.get("y", 0.0))
        for r in first.get("row_ys", [])
        if str(r.get("name", "")).strip()
    }
    for r in last.get("row_ys", []):
        rname = str(r.get("name", ""))
        if rname and rname in first_rows:
            dy = abs(float(r.get("y", 0.0)) - first_rows[rname])
            if dy > max_row_jump_px:
                violations.append(Violation(
                    rule="loading.no_cross_frame_row_jump",
                    severity="error",
                    screen=f"filmstrip:{scenario_name}",
                    message=f"Row '{rname}' jumped vertically by {dy:.1f}px between frame 0 and settled frame",
                    evidence={"row": rname, "y_first": first_rows[rname], "y_last": float(r.get("y", 0.0)), "delta_y": dy},
                ))
                break

    # 3. No stale Home footer ('Search' + 'Close') on frame 0 of non-Home subpages
    if not is_home:
        vis0 = [str(t) for t in first.get("visible_texts", [])]
        if "Search" in vis0 and "Close" in vis0 and "Home" not in vis0[-6:]:
            violations.append(Violation(
                rule="loading.no_stale_home_footer",
                severity="error",
                screen=f"filmstrip:{scenario_name}@t0",
                message="Non-Home subpage flashed Home's stale 'Search / Close' footer on frame 0",
                evidence={"tail_texts": vis0[-6:]},
            ))

    # 4. No raw internal IDs or malformed ', …' in settled frame
    raw_id_re = re.compile(r"\b(?:Map|Area|Faction)\s+\d+\b")
    bad_tokens = []
    for txt in last.get("visible_texts", []):
        s = str(txt)
        if raw_id_re.search(s) or s.strip().startswith(", …") or s.strip().startswith(", ..."):
            bad_tokens.append(s)
    if bad_tokens:
        violations.append(Violation(
            rule="loading.no_raw_internal_ids",
            severity="error",
            screen=f"filmstrip:{scenario_name}@settled",
            message=f"Settled frame leaks raw internal IDs or malformed placeholders: {bad_tokens[:5]}",
            evidence={"tokens": bad_tokens[:8]},
        ))

    return violations


def check_loading_stability(
    scenario: str,
    out_dir: Path,
) -> Tuple[List[Violation], Dict[str, Any]]:
    """Run an async filmstrip scenario and verify loading -> populated stability."""
    violations: List[Violation] = []
    report = run_filmstrip(scenario, out_dir=out_dir)
    if report.lua_errors:
        violations.append(Violation(
            rule="loading.zero_lua_errors",
            severity="error",
            screen=f"filmstrip:{scenario}",
            message=f"Filmstrip '{scenario}' raised {len(report.lua_errors)} Lua error(s): {report.lua_errors[0]}",
        ))
    blank_frames = [f.label for f in report.frames if f.non_bg < 0.05 or f.std_luma < 3.0]
    if blank_frames:
        violations.append(Violation(
            rule="loading.no_blank_frames",
            severity="error",
            screen=f"filmstrip:{scenario}",
            message=f"Filmstrip '{scenario}' had blank frame(s) during async transition: {blank_frames}",
            evidence={"blank_frames": blank_frames},
        ))
    return violations, {
        "scenario": scenario,
        "frames": len(report.frames),
        "sheet_path": report.sheet_path,
        "blank_frames": blank_frames,
    }


DEFAULT_SWEEP_SCREENS: Tuple[str, ...] = (
    "compendium:home",
    "compendium:zone",
    "counter:front",
    "counter:sell",
    "mailbox:inbox",
    "errands:front",
    "agent:chat",
)


def run_invariant_sweep(
    screens: Optional[Sequence[str]] = None,
    *,
    crawl_input: bool = True,
    check_purity_paths: Optional[Sequence[Path]] = None,
    window_size: str = "medium",
) -> InvariantReport:
    """Boot one Session instance and run all mechanical UI invariants across the target screens."""
    target_screens = list(screens) if screens else list(DEFAULT_SWEEP_SCREENS)
    report = InvariantReport()

    if check_purity_paths:
        report.violations.extend(check_style_purity(check_purity_paths))

    sim = populated_session(window_size)

    screen_metrics: Dict[str, Any] = {}
    for scr in target_screens:
        sim.clear_errors()
        sim.goto(scr)
        sim.tick(0.05, frames=4)
        report.screens_checked.append(scr)
        viols, mets = check_screen_invariants(sim, scr, "populated")
        report.violations.extend(viols)
        screen_metrics[scr] = mets
        if crawl_input and scr != "agent:chat":
            cr = crawl_screen_input(sim, scr)
            report.crawls.append(cr)

    report.metrics["screens"] = screen_metrics
    return report
