"""First-class async loading & interaction filmstrip runner with mechanical scoring.

Promotes ad-hoc Session loading captures into a reusable, model-agnostic tool:
  - Named scenario suites (`SUITES`, starting with `compendium_loading`)
  - Honest mechanical badges (`PASS`/`FAIL` backed by `check_filmstrip_telemetry`,
    never lying green pills on stuck `0%` bars, row jumps, raw IDs, or stale footers)
  - Crisp 600x400 contact sheets with per-frame delta footers (Δrows, Δy, violations)
  - Before/After filmstrip scorecard comparison
"""
from __future__ import annotations

import json
import sys
import time
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple

from PIL import Image

TOOLS_DIR = Path(__file__).resolve().parent.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from ui_design.invariants import check_filmstrip_telemetry  # noqa: E402
from wowsim.native import Session, design_session  # noqa: E402
from wowsim.storyboard import (  # noqa: E402
    CaptureEntry,
    _render_contact_sheet,
)

_LUA_PAGE_TELEMETRY = r"""
local function snap()
    local C, W = HarvestChecklist, WowCompanionCompendium
    local Store = C and C.BookStore
    local UI,rows = W.BookUI,W.BookList
    local res = {
        ready = (C and C.Ready and C.Ready()) == true,
        read_d = 0, read_t = 0, read_w = nil,
        ui_waiting = UI and UI.waiting == true or false,
        ui_arriving = UI and UI.arriving == true or false,
        model_loading = UI and UI.model and UI.model.loading == true or false,
        model_waiting = UI and UI.model and UI.model.waiting == true or false,
        finding = Store and Store.finding and Store.finding() == true or false,
        bar_shown = false, bar_text = "", bar_val = nil,
        header_right = "",
        chosen = rows.ident(rows.selected()),
        item_count = #rows.items(),
        ellipsis_count = 0, unknown_count = 0,
        placeholder_texts = {},
        row_ys = {},
        visible_texts = {},
    }
    if C and C.ReadProgress then
        local d, t, w = C.ReadProgress()
        res.read_d, res.read_t, res.read_w = d or 0, t or 0, w and tostring(w) or nil
    end
    if UI and UI.header then
        local h = UI.header
        if h.progress and h.progress.IsShown and h.progress:IsShown() then
            res.bar_shown = true
            if h.progress.text and h.progress.text.GetText then
                res.bar_text = tostring(h.progress.text:GetText() or "")
            elseif h.progress.words then
                res.bar_text = tostring(h.progress.words)
            end
            res.bar_val = h.progress.value or h.progress.f
        end
        if h.state and h.state.GetText then res.header_right = tostring(h.state:GetText() or "") end
    end
    local win = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
    if win then
        local seen = {}
        local function walk(f)
            if not f or seen[f] then return end
            seen[f] = true
            if f.IsShown and not f:IsShown() then return end
            if f:GetObjectType() == "FontString" then
                local t = f.GetText and f:GetText() or f.text
                if type(t) == "string" and t:match("%S") then
                    if #res.visible_texts < 60 then
                        res.visible_texts[#res.visible_texts + 1] = t
                    end
                    if t:find("…", 1, true) or t:find("...", 1, true) then
                        res.ellipsis_count = res.ellipsis_count + 1
                    end
                    if t == "?" then
                        res.unknown_count = res.unknown_count + 1
                    end
                    local low = t:lower()
                    if low:find("loading") or low:find("reading") or low:find("searching")
                        or low:find("waiting") or low:find("working") or low:find("building") then
                        if #res.placeholder_texts < 12 then
                            res.placeholder_texts[#res.placeholder_texts + 1] = t
                        end
                    end
                end
            end
            for _, ch in ipairs({f:GetChildren()}) do walk(ch) end
            for _, ch in ipairs({f:GetRegions()}) do walk(ch) end
        end
        walk(win)
    end
    for i,row in pairs(rows.painted()) do
        if row:IsVisible() then
            local name=row.name and row.name:GetText() or ""
            res.row_ys[#res.row_ys+1]={i=i,y=row:GetTop(),name=name,chosen=i==rows.selected()}
        end
    end
    table.sort(res.row_ys,function(a,b) return a.i<b.i end)
    return res
end
return snap()
"""


def snap_page_telemetry(sim: Session) -> Dict[str, Any]:
    """Capture structured live loading & geometry telemetry from the active Session Companion window."""
    return sim.script(_LUA_PAGE_TELEMETRY, name="@ui_design_snap.lua")


def set_cold_item_cache(sim: Session, enabled: bool) -> None:
    """Toggle simulated cold WoW item/tooltip cache (C_Item.GetItemInfo & C_TooltipInfo return nil)."""
    flag = "true" if enabled else "false"
    sim.script(
        f"""
        if not _UI_DESIGN_ORIG_GII then
            _UI_DESIGN_ORIG_GII = C_Item.GetItemInfo
            _UI_DESIGN_ORIG_TT = C_TooltipInfo.GetHyperlink
            function C_Item.GetItemInfo(id)
                if _UI_DESIGN_ITEM_COLD then return nil end
                return _UI_DESIGN_ORIG_GII(id)
            end
            function C_TooltipInfo.GetHyperlink(link)
                if _UI_DESIGN_ITEM_COLD then return nil end
                return _UI_DESIGN_ORIG_TT(link)
            end
        end
        _UI_DESIGN_ITEM_COLD = {flag}
        """,
        name="@ui_design_cold_cache.lua",
    )


def _max_row_delta_y(prev_rows: List[Dict[str, Any]], cur_rows: List[Dict[str, Any]]) -> float:
    prev_map = {str(r.get("name", "")): float(r.get("y", 0.0)) for r in prev_rows if str(r.get("name", "")).strip()}
    worst = 0.0
    for r in cur_rows:
        nm = str(r.get("name", ""))
        if nm and nm in prev_map:
            worst = max(worst, abs(float(r.get("y", 0.0)) - prev_map[nm]))
    return worst


def capture_loading_filmstrip(
    name: str,
    title: str,
    out_dir: Path,
    setup_fn: Callable[[Session], None],
    steps: Sequence[Tuple[str, Callable[[Session], None]]],
    *,
    is_home: bool = False,
    window_size: str = "medium",
) -> Dict[str, Any]:
    """Capture a multi-frame Session filmstrip, score it mechanically, and emit a 600x400 sheet."""
    out_dir = Path(out_dir)
    sc_dir = out_dir / name
    sc_dir.mkdir(parents=True, exist_ok=True)
    t0 = time.perf_counter()

    sim = design_session(window_size, frames=1)
    setup_fn(sim)

    raw_frames: List[Tuple[str, Path, Any, float, Dict[str, Any]]] = []
    for idx, (label, step_fn) in enumerate(steps):
        sim.clear_errors()
        step_fn(sim)
        png_path = sc_dir / f"{idx:02d}_{label}.png"
        ft0 = time.perf_counter()
        render = sim.call("render", path=str(png_path), crop=True, pad=40)
        img = Image.open(png_path)
        fms = (time.perf_counter() - ft0) * 1000.0
        telem = snap_page_telemetry(sim)
        telem["audit"]=sim.audit_layout()
        telem["step_label"] = label
        telem["png"] = str(png_path)
        telem["non_bg"] = round(render["non_blank_coverage"], 4)
        telem["std_luma"] = round(render["pixel_std"], 2)
        telem["lua_errors"] = list(sim.lua_errors)
        telem["wc_problems"] = list(sim.wc_problems)
        raw_frames.append((label, png_path, img, fms, telem))

    frames_meta = [f[4] for f in raw_frames]
    viols = check_filmstrip_telemetry(name, frames_meta, is_home=is_home)
    viol_rules_t0 = {v.rule for v in viols if v.screen.endswith("@t0")}
    viol_rules_settled = {v.rule for v in viols if v.screen.endswith("@settled")}
    viol_jump = any(v.rule == "loading.no_cross_frame_row_jump" for v in viols)

    sheet_items: List[Tuple[CaptureEntry, Any]] = []
    n_frames = len(raw_frames)
    first_rows = frames_meta[0].get("row_ys", []) if frames_meta else []
    first_count = int(frames_meta[0].get("item_count", 0)) if frames_meta else 0

    for idx, (label, png_path, img, fms, telem) in enumerate(raw_frames):
        d_rows = int(telem.get("item_count", 0)) - first_count
        d_y = _max_row_delta_y(first_rows, telem.get("row_ys", [])) if idx > 0 else 0.0
        frame_fail = bool(telem["lua_errors"] or telem["wc_problems"] or telem["non_bg"] < 0.05)
        if idx == 0 and viol_rules_t0:
            frame_fail = True
        if idx == n_frames - 1 and (viol_rules_settled or viol_jump):
            frame_fail = True

        delta_bits = [f"rows={telem.get('item_count', 0)}"]
        if idx > 0 and d_rows != 0:
            delta_bits.append(f"dRows={d_rows:+d}")
        if d_y >= 4.0:
            delta_bits.append(f"dY={d_y:.0f}px")
        if telem.get("bar_shown"):
            delta_bits.append("bar=ON")
        if telem.get("ellipsis_count", 0) > 0:
            delta_bits.append(f"ellip={telem['ellipsis_count']}")

        status = "FAIL" if frame_fail else ("WARN" if telem.get("bar_shown") else "PASS")
        entry = CaptureEntry(
            screen=name,
            state=label,
            slug=f"{idx:02d}_{label}",
            title=f"{idx}: {label} ({' · '.join(delta_bits)})",
            png_path=str(png_path),
            width=img.width,
            height=img.height,
            wall_ms=round(fms, 1),
            **telem["audit"],
            lua_errors=list(telem["lua_errors"]),
            wc_problems=list(telem["wc_problems"]),
            non_blank_coverage=float(telem["non_bg"]),
            pixel_std=float(telem["std_luma"]),
            status=status,
        )
        sheet_items.append((entry, img))

    sheet_path = out_dir / f"{name}_filmstrip.png"
    _render_contact_sheet(
        sheet_items,
        sheet_path,
        header_title=f"Filmstrip: {title} ({'PASS' if not viols else f'FAIL: {len(viols)} violation(s)'})",
        header_sub=f"{len(sheet_items)} frames · {(time.perf_counter() - t0):.1f}s · rules: {', '.join(v.rule for v in viols) or 'all clear'}",
        cols=min(3, len(sheet_items)),
        thumb_w=600,
        thumb_h=400,
    )

    summary = {
        "name": name,
        "title": title,
        "is_home": is_home,
        "passed": len(viols) == 0,
        "violation_count": len(viols),
        "violations": [v.to_dict() for v in viols],
        "sheet_path": str(sheet_path),
        "frames": frames_meta,
    }
    (sc_dir / "telemetry.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    return summary


def run_compendium_loading_suite(
    out_dir: Path,
    only: Optional[Sequence[str]] = None,
) -> Dict[str, Any]:
    """Run the canonical 7-scenario Compendium cold-loading filmstrip suite."""
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    want = set(only) if only else None

    def _setup_cold_item(s: Session) -> None:
        s.settle(140)
        set_cold_item_cache(s, True)
        s.script('WC.Companion.ShowTab("Compendium"); WC.Companion.Open("thing", "item:13468")')

    def _deliver_cold_item(s: Session) -> None:
        set_cold_item_cache(s, False)
        s.script('FIRE("GET_ITEM_INFO_RECEIVED",13468,true)')
        s.script('FIRE("TOOLTIP_DATA_UPDATE",1)')
        s.tick(0.05, frames=8)

    def _setup_find(s: Session) -> None:
        s.settle(140)
        s.script(
            'WC.Companion.ShowTab("Compendium"); '
            'WC.Companion.Open("compendium", HarvestChecklist.BookPlaces.home()); '
            'HarvestChecklist.BookIndex.search("lotus")'
        )

    def finish_search(s: Session) -> None:
        while s.script("return HarvestChecklist.BookStore.finding()"):
            s.tick(0.05)

    scenarios: List[Tuple[str, str, bool, Callable[[Session], None], List[Tuple[str, Callable[[Session], None]]]]] = [
        (
            "01_cold_home",
            "Cold Compendium Home",
            True,
            lambda s: s.script('WC.Companion.ShowTab("Compendium"); WC.Companion.Open("compendium", HarvestChecklist.BookPlaces.home())'),
            [
                ("t0_immediate", lambda s: s.tick(0.016, frames=1)),
                ("t1_frame3", lambda s: s.tick(0.05, frames=2)),
                ("t2_frame15", lambda s: s.tick(0.05, frames=12)),
                ("t3_settled", lambda s: s.settle(140)),
            ],
        ),
        (
            "02_cold_zone_list",
            "Zone List (Orgrimmar 1454)",
            False,
            lambda s: s.script('WC.Companion.ShowTab("Compendium"); WC.Companion.Open("compendium", HarvestChecklist.BookPlaces.list("zone", 1454, "Orgrimmar"))'),
            [
                ("t0_cold_open", lambda s: s.tick(0.016, frames=1)),
                ("t1_mid_read", lambda s: s.tick(0.05, frames=4)),
                ("t2_settled", lambda s: (s.settle(140), s.tick(0.05, frames=8))),
            ],
        ),
        (
            "03_cold_item_cache",
            "Item Page (Black Lotus 13468) Cold Cache",
            False,
            _setup_cold_item,
            [
                ("t0_cold_open", lambda s: s.tick(0.016, frames=1)),
                ("t1_waiting_info", lambda s: s.tick(0.1, frames=6)),
                ("t2_info_arrives", _deliver_cold_item),
                ("t3_settled", lambda s: s.tick(0.1, frames=10)),
            ],
        ),
        (
            "04_cold_npc",
            "NPC Page (11737) Cold Open",
            False,
            lambda s: s.script('WC.Companion.ShowTab("Compendium"); WC.Companion.Open("thing", "npc:11737")'),
            [
                ("t0_cold_open", lambda s: s.tick(0.016, frames=1)),
                ("t1_reading", lambda s: s.tick(0.05, frames=4)),
                ("t2_mid", lambda s: s.tick(0.05, frames=12)),
                ("t3_settled", lambda s: (s.settle(140), s.tick(0.05, frames=10))),
            ],
        ),
        (
            "05_cold_recipe",
            "Recipe Page Cold Open",
            False,
            lambda s: s.script('WC.Companion.ShowTab("Compendium"); WC.Companion.Open("thing", "recipe:10621")'),
            [
                ("t0_cold_open", lambda s: s.tick(0.016, frames=1)),
                ("t1_reading", lambda s: s.tick(0.05, frames=5)),
                ("t2_settled", lambda s: (s.settle(140), s.tick(0.05, frames=10))),
            ],
        ),
        (
            "06_cold_quest",
            "Quest Page (8318) Cold Open",
            False,
            lambda s: s.script('WC.Companion.ShowTab("Compendium"); WC.Companion.Open("thing", "quest:8318")'),
            [
                ("t0_cold_open", lambda s: s.tick(0.016, frames=1)),
                ("t1_reading", lambda s: s.tick(0.05, frames=5)),
                ("t2_settled", lambda s: (s.settle(140), s.tick(0.05, frames=10))),
            ],
        ),
        (
            "07_find_search",
            "Home Search ('lotus') Incremental Index",
            True,
            _setup_find,
            [
                ("t0_query_sent", lambda s: s.tick(0.016, frames=1)),
                ("t1_frame3", lambda s: s.tick(0.05, frames=2)),
                ("t2_frame10", lambda s: s.tick(0.05, frames=7)),
                ("t3_frame40", lambda s: s.tick(0.05, frames=30)),
                ("t4_settled", finish_search),
            ],
        ),
    ]

    results = []
    for name, title, is_home, setup_fn, steps in scenarios:
        if want and name not in want:
            continue
        results.append(capture_loading_filmstrip(name, title, out_dir, setup_fn, steps, is_home=is_home))

    total_viols = sum(r["violation_count"] for r in results)
    report = {
        "suite": "compendium_loading",
        "out_dir": str(out_dir),
        "passed": total_viols == 0,
        "total_violations": total_viols,
        "scenarios": results,
    }
    (out_dir / "suite_report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report


def compare_filmstrip_suites(before_report_path: Path, after_report_path: Path) -> Dict[str, Any]:
    """Compare violation counts between a BEFORE and AFTER filmstrip suite_report.json (or all_scenarios.json)."""
    def _load(p: Path) -> Dict[str, List[Dict[str, Any]]]:
        raw = json.loads(Path(p).read_text(encoding="utf-8"))
        if isinstance(raw, dict) and "scenarios" in raw:
            return {s["name"]: s.get("violations", []) for s in raw["scenarios"]}
        # Legacy all_scenarios.json format: score live via check_filmstrip_telemetry
        out: Dict[str, List[Dict[str, Any]]] = {}
        for s in raw:
            viols = check_filmstrip_telemetry(
                s["name"], s["frames"], is_home=s["name"] in ("01_cold_home", "07_find_search")
            )
            out[s["name"]] = [v.to_dict() for v in viols]
        return out

    before_map = _load(before_report_path)
    after_map = _load(after_report_path)
    compared = sorted(after_map.keys())
    unrun_before = sorted(set(before_map) - set(after_map))
    rows = []
    before_compared_total = 0
    after_total = 0
    for name in compared:
        bv = before_map.get(name, [])
        av = after_map.get(name, [])
        before_compared_total += len(bv)
        after_total += len(av)
        rows.append({
            "scenario": name,
            "before_violations": len(bv),
            "after_violations": len(av),
            "delta": len(av) - len(bv),
            "remaining_rules": [v["rule"] for v in av],
        })
    return {
        "before_total": before_compared_total,
        "before_full_total": sum(len(v) for v in before_map.values()),
        "after_total": after_total,
        "improved": after_total < before_compared_total,
        "all_clear": after_total == 0 and len(unrun_before) == 0,
        "unrun_before_scenarios": unrun_before,
        "scenarios": rows,
    }


SUITES: Dict[str, Callable[..., Dict[str, Any]]] = {
    "compendium_loading": run_compendium_loading_suite,
}
