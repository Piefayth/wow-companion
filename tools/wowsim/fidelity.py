"""Forever 1.60.1 Simulator Coverage & Differential Correctness Analyzer for WoWSim.

Two independent, objective measurements against real WoW Forever 1.60.1:
  1. Official Blizzard API & Widget Surface Coverage:
     Executes all 643 `Blizzard_APIDocumentationGenerated/*.lua` specs from
     `docs/wow-ui-source` and compares them against a live booted `WoWSim` VM:
       - Widget methods (walking real Blizzard inheritance: Frame, Button,
         CheckButton, EditBox, ScrollFrame, Slider, StatusBar, Texture,
         FontString, Font, Line, MaskTexture, AnimationGroup)
       - Core subsystem C_* namespaces & globals, classifying every present
         symbol as `stateful`, `static`, or `silent_noop`
       - Documented Forever 1.60.1 events across core subsystems
  2. Live Forever 1.60.1 Differential Correctness Probe (`probe.lua`):
     Runs the exact same read-only Lua contract probe inside `WoWSim` and
     diffs every assertion leaf-by-leaf against `forever_1601_golden.json`
     captured from the live WoW Forever 1.60.1 client.
"""
from __future__ import annotations

import json
import re
import subprocess
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

from lupa import lua51

import sys

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

import game
from wowsim.client import WoWSim

PROBE_LUA = Path(__file__).resolve().parent / "probe.lua"
GOLDEN_JSON = Path(__file__).resolve().parent / "forever_1601_golden.json"
REPO_ROOT = Path(__file__).resolve().parents[2]

# Official Blizzard Simple* widget inheritance graph (Forever 1.60.1)
WIDGET_INHERITANCE: Dict[str, List[str]] = {
    "Frame": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleFrame"],
    "Button": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleFrame", "SimpleButton"],
    "CheckButton": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleFrame", "SimpleButton", "SimpleCheckbox"],
    "EditBox": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleFrame", "SimpleEditBox"],
    "ScrollFrame": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleFrame", "SimpleScrollFrame"],
    "Slider": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleFrame", "SimpleSlider"],
    "StatusBar": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleFrame", "SimpleStatusBar"],
    "Texture": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleTextureBase", "SimpleTexture"],
    "FontString": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleFontString"],
    "Font": ["SimpleObject", "SimpleFont"],
    "Line": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleTextureBase", "SimpleLine"],
    "MaskTexture": ["SimpleObject", "SimpleFrameScriptObject", "SimpleRegion", "SimpleScriptRegion", "SimpleScriptRegionResizing", "SimpleAnimatableObject", "SimpleTextureBase", "SimpleMaskTexture"],
    "AnimationGroup": ["SimpleObject", "SimpleFrameScriptObject", "SimpleAnimGroup"],
}

# Core Forever 1.60.1 addon subsystems mapped to official Blizzard C_* namespaces
CORE_SUBSYSTEMS: Dict[str, List[str]] = {
    "Core & AddOns": ["C_AddOns", "C_CVar", "C_Timer", "C_System", "C_Console"],
    "Items & Bags": ["C_Item", "C_Container", "C_EquipmentSet", "C_Bank", "C_Loot"],
    "Auction House": ["C_AuctionHouse"],
    "Mail": ["C_Mail"],
    "Chat & Input": ["C_ChatInfo", "C_GamePad", "C_KeyBindings", "C_InputInterfaceStyle", "C_EditMode"],
    "Map & World": ["C_Map", "C_AreaPoiInfo", "C_TaxiMap", "C_SuperTrack", "C_Navigation"],
    "Unit, Combat & Spells": ["C_Spell", "C_SpellBook", "C_UnitAuras", "C_CombatLog", "C_Macro"],
    "Quests, Trade & Factions": ["C_QuestLog", "C_TradeSkillUI", "C_MerchantFrame", "C_Reputation", "C_CurrencyInfo"],
    "UI, Sound & Tooltip": ["C_Sound", "C_Texture", "C_TooltipInfo", "C_UI", "C_XMLUtil"],
}


def load_blizzard_api_catalog(ui_source: Optional[str] = None) -> Dict[str, Any]:
    """Execute all Blizzard_APIDocumentationGenerated/*.lua files in Lua 5.1 to extract ground-truth Forever 1.60.1 specs."""
    src = ui_source or game.UI_SOURCE
    if not src:
        raise RuntimeError(game.UI_SOURCE_MISSING)
    doc_dir = Path(src) / "Interface" / "AddOns" / "Blizzard_APIDocumentationGenerated"
    if not doc_dir.is_dir():
        raise FileNotFoundError(f"Missing Blizzard_APIDocumentationGenerated at {doc_dir}")

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(r"""
        _DOCS = {}
        local function dummy()
            return setmetatable({}, {
                __index = function(self, k)
                    local v = dummy()
                    rawset(self, k, v)
                    return v
                end
            })
        end
        Enum = dummy()
        Constants = dummy()
        APIDocumentation = {
            AddDocumentationTable = function(_, tbl)
                _DOCS[#_DOCS + 1] = tbl
            end
        }
    """)
    files = sorted(doc_dir.glob("*.lua"))
    loaded = 0
    for f in files:
        try:
            lua.execute(f.read_text(encoding="utf-8", errors="replace"))
            loaded += 1
        except Exception:
            continue

    systems: Dict[str, Dict[str, Any]] = {}
    widgets: Dict[str, Dict[str, Any]] = {}
    events_by_ns: Dict[str, List[str]] = {}
    all_events: Set[str] = set()

    docs = lua.globals()._DOCS
    for i in range(1, len(docs) + 1):
        d = docs[i]
        if d is None:
            continue
        name = str(d["Name"] or "")
        dtype = str(d["Type"] or "")
        ns = str(d["Namespace"] or "")

        funcs = []
        ftbl = d["Functions"]
        if ftbl is not None:
            for j in range(1, len(ftbl) + 1):
                fn = ftbl[j]
                if fn is not None and fn["Name"]:
                    rets = fn["Returns"]
                    ret_count = len(rets) if rets is not None else 0
                    funcs.append({
                        "name": str(fn["Name"]),
                        "returns": ret_count,
                        "secret": str(fn["SecretArguments"] or ""),
                    })

        evs = []
        etbl = d["Events"]
        if etbl is not None:
            for j in range(1, len(etbl) + 1):
                ev = etbl[j]
                if ev is not None and ev["LiteralName"]:
                    lit = str(ev["LiteralName"])
                    evs.append(lit)
                    all_events.add(lit)

        if dtype == "ScriptObject" or name.startswith("Simple"):
            wkey = name[:-3] if name.endswith("API") else name
            entry = widgets.setdefault(wkey, {"methods": {}, "events": []})
            for fn in funcs:
                entry["methods"][fn["name"]] = fn
            entry["events"].extend(evs)
        else:
            key = ns or name
            entry = systems.setdefault(key, {"namespace": ns, "name": name, "functions": {}, "events": []})
            for fn in funcs:
                entry["functions"][fn["name"]] = fn
            entry["events"].extend(evs)
            if evs:
                events_by_ns.setdefault(key, []).extend(evs)

    return {
        "files_loaded": loaded,
        "files_total": len(files),
        "systems": systems,
        "widgets": widgets,
        "events_by_ns": events_by_ns,
        "all_events": sorted(all_events),
    }


def _classify_lua_fn(lua: Any, expr: str) -> str:
    """Classify a Lua function expression as missing, silent_noop, static, or stateful."""
    res = lua.eval(f"""(function()
        local fn = {expr}
        if type(fn) ~= "function" then return "missing" end
        local info = debug.getinfo(fn, "Su")
        if not info then return "implemented" end
        if info.what == "C" then return "stateful" end
        if info.linedefined == info.lastlinedefined and info.linedefined > 0 then
            return "oneliner"
        end
        return "stateful"
    end)()""")
    if res != "oneliner":
        return str(res)
    # Inspect the exact source line in client.py / world.py / link.py / security.py if possible
    return "oneliner"


def _scan_noop_bodies_in_wowsim() -> Tuple[Set[str], Set[str]]:
    """Scan tools/wowsim/*.py Lua blocks for literal empty no-op functions `function(...) end`."""
    noop_names: Set[str] = set()
    static_names: Set[str] = set()
    noop_re = re.compile(r'([A-Za-z0-9_.:]+)\s*=\s*function\s*\([^)]*\)\s*end\b')
    static_re = re.compile(
        r'([A-Za-z0-9_.:]+)\s*=\s*function\s*\([^)]*\)\s*return\s+(?:nil|false|true|0|1|""|\'\'|\{\})\s*end\b'
    )
    wdir = Path(__file__).resolve().parent
    for py in wdir.glob("*.py"):
        if py.name in ("fidelity.py", "scoreboard.py"):
            continue
        txt = py.read_text(encoding="utf-8", errors="replace")
        for m in noop_re.finditer(txt):
            noop_names.add(m.group(1))
        for m in static_re.finditer(txt):
            static_names.add(m.group(1))
    return noop_names, static_names


def analyze_forever_coverage(ui_source: Optional[str] = None) -> Dict[str, Any]:
    """Measure WoWSim's coverage of Forever 1.60.1 APIs, widgets, and events."""
    catalog = load_blizzard_api_catalog(ui_source)
    noop_names, static_names = _scan_noop_bodies_in_wowsim()

    sim = WoWSim(enable_ui=True)
    sim.boot(initial_frames=1)
    lua = sim.lua

    # 1. Widget method coverage
    widget_report: Dict[str, Any] = {}
    lua.execute(r"""
        _FID_ROOT = CreateFrame("Frame", nil, UIParent)
        _FID_WIDGETS = {
            Frame = CreateFrame("Frame", nil, _FID_ROOT),
            Button = CreateFrame("Button", nil, _FID_ROOT),
            CheckButton = CreateFrame("CheckButton", nil, _FID_ROOT),
            EditBox = CreateFrame("EditBox", nil, _FID_ROOT),
            ScrollFrame = CreateFrame("ScrollFrame", nil, _FID_ROOT),
            Slider = CreateFrame("Slider", nil, _FID_ROOT),
            StatusBar = CreateFrame("StatusBar", nil, _FID_ROOT),
            Texture = _FID_ROOT:CreateTexture(),
            FontString = _FID_ROOT:CreateFontString(),
            Font = CreateFont("_FID_FONT"),
            Line = _FID_ROOT.CreateLine and _FID_ROOT:CreateLine() or nil,
            MaskTexture = _FID_ROOT.CreateMaskTexture and _FID_ROOT:CreateMaskTexture() or nil,
            AnimationGroup = _FID_ROOT.CreateAnimationGroup and _FID_ROOT:CreateAnimationGroup() or nil,
        }
    """)

    total_w_methods = 0
    total_w_present = 0
    total_w_noops = 0
    for wname, chain in WIDGET_INHERITANCE.items():
        expected_methods: Set[str] = set()
        for cls in chain:
            info = catalog["widgets"].get(cls)
            if info:
                expected_methods.update(info["methods"].keys())
        exists = bool(lua.eval(f"_FID_WIDGETS[{wname!r}] ~= nil"))
        present = 0
        noops = 0
        missing: List[str] = []
        if exists:
            for m in sorted(expected_methods):
                has_m = bool(lua.eval(f"type(_FID_WIDGETS[{wname!r}][{m!r}]) == 'function'"))
                if has_m:
                    present += 1
                    if m in noop_names or f"m.{m}" in noop_names or f"f.{m}" in noop_names:
                        noops += 1
                else:
                    missing.append(m)
        else:
            missing = sorted(expected_methods)
        total_w_methods += len(expected_methods)
        total_w_present += present
        total_w_noops += noops
        widget_report[wname] = {
            "creatable": exists,
            "implemented": present,
            "total": len(expected_methods),
            "pct": round(100.0 * present / max(1, len(expected_methods)), 1),
            "silent_noops": noops,
            "missing_sample": missing[:12],
        }

    # 2. Core subsystem C_* namespace coverage
    subsystem_report: Dict[str, Any] = {}
    core_total_fns = 0
    core_present_fns = 0
    core_noop_fns = 0
    core_static_fns = 0
    for sub_name, namespaces in CORE_SUBSYSTEMS.items():
        sub_total = 0
        sub_present = 0
        sub_noops = 0
        sub_static = 0
        ns_detail: Dict[str, Any] = {}
        for ns in namespaces:
            sys_doc = catalog["systems"].get(ns)
            doc_fns = sorted(sys_doc["functions"].keys()) if sys_doc else []
            ns_exists = bool(lua.eval(f"type(_G[{ns!r}]) == 'table'"))
            p_count = 0
            n_count = 0
            s_count = 0
            for fn in doc_fns:
                has_fn = ns_exists and bool(lua.eval(f"type(_G[{ns!r}][{fn!r}]) == 'function'"))
                if has_fn:
                    p_count += 1
                    full = f"{ns}.{fn}"
                    if full in noop_names or fn in noop_names:
                        n_count += 1
                    elif full in static_names or fn in static_names:
                        s_count += 1
            sub_total += len(doc_fns)
            sub_present += p_count
            sub_noops += n_count
            sub_static += s_count
            ns_detail[ns] = {
                "table_exists": ns_exists,
                "implemented": p_count,
                "total": len(doc_fns),
                "silent_noops": n_count,
                "static_stubs": s_count,
            }
        core_total_fns += sub_total
        core_present_fns += sub_present
        core_noop_fns += sub_noops
        core_static_fns += sub_static
        subsystem_report[sub_name] = {
            "implemented": sub_present,
            "stateful_est": max(0, sub_present - sub_noops - sub_static),
            "static_stubs": sub_static,
            "silent_noops": sub_noops,
            "total": sub_total,
            "pct": round(100.0 * sub_present / max(1, sub_total), 1),
            "namespaces": ns_detail,
        }

    # 3. Events across core subsystems & our own addons
    wowsim_py = "\n".join(
        p.read_text(encoding="utf-8", errors="replace")
        for p in Path(__file__).resolve().parent.glob("*.py")
        if p.name != "fidelity.py"
    )
    core_events: Set[str] = set()
    for namespaces in CORE_SUBSYSTEMS.values():
        for ns in namespaces:
            core_events.update(catalog["events_by_ns"].get(ns, []))
    core_events_modeled = sorted(e for e in core_events if e in wowsim_py)

    # Also check events actually registered during boot of our 18 production addons
    reg_events_tbl = lua.eval(r"""(function()
        local seen = {}
        for i = 1, #FRAMES do
            local evs = (_SIM_FRAME_EVENTS and _SIM_FRAME_EVENTS[FRAMES[i]]) or FRAMES[i].events
            if evs then
                for k in pairs(evs) do seen[k] = true end
            end
        end
        local out = {}
        for k in pairs(seen) do out[#out + 1] = k end
        table.sort(out)
        return out
    end)()""")
    addon_registered_events = [str(reg_events_tbl[i]) for i in range(1, len(reg_events_tbl) + 1)]
    addon_events_modeled = [e for e in addon_registered_events if e in wowsim_py]

    return {
        "blizzard_docs_loaded": catalog["files_loaded"],
        "widgets": {
            "implemented": total_w_present,
            "total": total_w_methods,
            "pct": round(100.0 * total_w_present / max(1, total_w_methods), 1),
            "silent_noops": total_w_noops,
            "by_type": widget_report,
        },
        "core_subsystems": {
            "implemented": core_present_fns,
            "stateful_est": max(0, core_present_fns - core_noop_fns - core_static_fns),
            "static_stubs": core_static_fns,
            "silent_noops": core_noop_fns,
            "total": core_total_fns,
            "pct": round(100.0 * core_present_fns / max(1, core_total_fns), 1),
            "by_subsystem": subsystem_report,
        },
        "events": {
            "forever_total": len(catalog["all_events"]),
            "core_subsystem_total": len(core_events),
            "core_subsystem_modeled": len(core_events_modeled),
            "addon_boot_registered": len(addon_registered_events),
            "addon_boot_modeled": len(addon_events_modeled),
            "addon_boot_unmodeled": [e for e in addon_registered_events if e not in wowsim_py],
        },
    }


def run_probe_in_wowsim() -> Dict[str, Any]:
    """Run `probe.lua` inside a freshly booted `WoWSim(enable_ui=True)` client."""
    sim = WoWSim(enable_ui=True)
    sim.boot(initial_frames=1)
    src = PROBE_LUA.read_text(encoding="utf-8")
    raw = sim.lua.execute(src)
    return json.loads(str(raw))


def capture_live_forever_golden(exe: Optional[Path] = None, out_path: Path = GOLDEN_JSON) -> Dict[str, Any]:
    """Run `probe.lua` inside the live WoW Forever 1.60.1 client via `wow-companion strip --send`."""
    from wowsim.rust_bridge import find_companion_exe

    bin_path = find_companion_exe(exe)
    probe_src = PROBE_LUA.read_text(encoding="utf-8")
    # Strip `--` full-line comments and wrap to transmit via WowCompanion_Strip.Send
    lines = [ln for ln in probe_src.splitlines() if not ln.lstrip().startswith("--")]
    body = "\n".join(lines).replace("return runProbe()", "WowCompanion_Strip.Send(runProbe())")
    proc = subprocess.run(
        [str(bin_path), "strip", "--send", body],
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=30,
        cwd=str(REPO_ROOT),
    )
    if proc.returncode != 0:
        raise RuntimeError(f"Live strip probe failed ({proc.returncode}): {proc.stderr or proc.stdout}")
    data = json.loads(proc.stdout.strip())
    out_path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return data


def _flatten(obj: Any, prefix: str = "") -> Dict[str, Any]:
    out: Dict[str, Any] = {}
    if isinstance(obj, dict):
        for k, v in obj.items():
            key = f"{prefix}.{k}" if prefix else str(k)
            if isinstance(v, dict):
                out.update(_flatten(v, key))
            else:
                out[key] = v
    else:
        out[prefix] = obj
    return out


def diff_probes(live: Dict[str, Any], sim: Dict[str, Any]) -> Dict[str, Any]:
    """Leaf-by-leaf differential comparison between live Forever 1.60.1 and WoWSim."""
    f_live = _flatten(live)
    f_sim = _flatten(sim)
    keys = sorted(set(f_live) | set(f_sim))
    matches = 0
    mismatches: List[Dict[str, Any]] = []
    for k in keys:
        lv = f_live.get(k, "<MISSING>")
        sv = f_sim.get(k, "<MISSING>")
        if lv == sv or (
            isinstance(lv, (int, float))
            and not isinstance(lv, bool)
            and isinstance(sv, (int, float))
            and not isinstance(sv, bool)
            and abs(float(lv) - float(sv)) <= 0.005
        ):
            matches += 1
        else:
            mismatches.append({"contract": k, "live_1601": lv, "wowsim": sv})
    return {
        "total_contracts": len(keys),
        "matched": matches,
        "mismatched": len(mismatches),
        "fidelity_pct": round(100.0 * matches / max(1, len(keys)), 1),
        "mismatches": mismatches,
    }


def main() -> int:
    import argparse

    ap = argparse.ArgumentParser(description="WoWSim Forever 1.60.1 coverage & differential probe")
    ap.add_argument("--capture-live", action="store_true", help="Capture live Forever 1.60.1 golden via strip --send")
    ap.add_argument("--coverage", action="store_true", help="Analyze Blizzard_APIDocumentationGenerated coverage")
    ap.add_argument("--diff", action="store_true", help="Run differential probe against forever_1601_golden.json")
    ap.add_argument("--json", type=str, default="", help="Optional output JSON report path")
    args = ap.parse_args()

    report: Dict[str, Any] = {}
    if args.capture_live:
        live = capture_live_forever_golden()
        report["live_captured"] = True
        print(f"Captured live Forever 1.60.1 golden -> {GOLDEN_JSON} ({len(_flatten(live))} contracts)")
    if args.coverage or (not args.capture_live and not args.diff):
        cov = analyze_forever_coverage()
        report["coverage"] = cov
        w = cov["widgets"]
        s = cov["core_subsystems"]
        e = cov["events"]
        print(f"Blizzard Forever 1.60.1 docs loaded: {cov['blizzard_docs_loaded']}")
        print(f"Widgets: {w['implemented']}/{w['total']} ({w['pct']}%) methods, {w['silent_noops']} silent no-ops")
        for wn, wd in w["by_type"].items():
            print(f"  {wn:16s} creatable={str(wd['creatable']):5s} {wd['implemented']:3d}/{wd['total']:3d} ({wd['pct']:5.1f}%) noops={wd['silent_noops']}")
        print(f"Core C_* Subsystems: {s['implemented']}/{s['total']} ({s['pct']}%) [stateful={s['stateful_est']}, static={s['static_stubs']}, noop={s['silent_noops']}]")
        for sn, sd in s["by_subsystem"].items():
            print(f"  {sn:26s} {sd['implemented']:3d}/{sd['total']:3d} ({sd['pct']:5.1f}%) static={sd['static_stubs']} noop={sd['silent_noops']}")
        print(f"Events: Forever total={e['forever_total']}, core modeled={e['core_subsystem_modeled']}/{e['core_subsystem_total']}, addon-boot modeled={e['addon_boot_modeled']}/{e['addon_boot_registered']}")
    if args.diff or (not args.capture_live and GOLDEN_JSON.is_file()):
        if not GOLDEN_JSON.is_file():
            print(f"No golden file at {GOLDEN_JSON}; run with --capture-live while WoW is open.")
            return 1
        live = json.loads(GOLDEN_JSON.read_text(encoding="utf-8"))
        sim_out = run_probe_in_wowsim()
        d = diff_probes(live, sim_out)
        report["differential"] = d
        print(f"\nLive Forever 1.60.1 vs WoWSim Differential: {d['matched']}/{d['total_contracts']} ({d['fidelity_pct']}%)")
        for mm in d["mismatches"]:
            print(f"  DIFF {mm['contract']}: live={mm['live_1601']!r} vs wowsim={mm['wowsim']!r}")
    if args.json:
        Path(args.json).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
