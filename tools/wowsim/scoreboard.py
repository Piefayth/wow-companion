"""Deterministic JSON & Markdown scoreboard generator for `wowsim-goal`."""
from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path
from typing import Any, Dict, List

_TOOLS = str(Path(__file__).resolve().parents[1])
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

from wowsim import LUA51_CONST_LIMIT, WoWSim, discover_companion_addons  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = REPO_ROOT / "tools"
DEFAULT_OUT_DIR = Path(r"S:\wc-think\wowsim-goal")
BASELINE_HARNESS_LINES = 4355


def count_harness_lines() -> Dict[str, Any]:
    files = sorted(TOOLS_DIR.glob("harness_*.py"))
    per_file = {}
    total = 0
    for f in files:
        n = len(f.read_text(encoding="utf-8", errors="replace").splitlines())
        per_file[f.name] = n
        total += n
    return {"file_count": len(files), "total_lines": total, "files": per_file}


def collect_metrics(milestone: str, include_scenarios: bool = False) -> Dict[str, Any]:
    expected = sorted(discover_companion_addons(REPO_ROOT / "addon").keys())

    # Measure cold boot & full VM-teardown reload
    sim = WoWSim()
    cold = sim.boot()
    # Persist synthetic state across reload to verify roundtrip
    sim.lua.execute('WowCompanionDB = WowCompanionDB or {} WowCompanionDB._simProbe = "ok_m1"')
    warm = sim.reload()
    probe_ok = sim.lua.eval("WowCompanionDB and WowCompanionDB._simProbe == 'ok_m1'")

    loaded_eager = [a for a in expected if a in cold.addons_loaded]
    boot_pct = round(100.0 * len(loaded_eager) / max(1, len(expected)), 1)

    harness = count_harness_lines()
    snap: Dict[str, Any] = {
        "milestone": milestone,
        "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"),
        "production_addons_expected": len(expected),
        "production_addons_loaded": len(loaded_eager),
        "production_addons_pct": boot_pct,
        "cold_boot_ms": cold.wall_ms,
        "cold_boot_instructions": cold.boot_instructions,
        "cold_files_loaded": cold.files_loaded,
        "cold_duplicate_files": len(cold.duplicate_files),
        "cold_lua_errors": len(cold.lua_errors),
        "cold_wc_problems": len(cold.wc_problems),
        "cold_provider_problems": len(cold.provider_problems),
        "reload_ms": warm.wall_ms,
        "reload_instructions": warm.boot_instructions,
        "reload_files_loaded": warm.files_loaded,
        "reload_duplicate_files": len(warm.duplicate_files),
        "reload_lua_errors": len(warm.lua_errors),
        "reload_wc_problems": len(warm.wc_problems),
        "reload_provider_problems": len(warm.provider_problems),
        "reload_sv_roundtrip_ok": bool(probe_ok),
        "reload_sv_file_count": len(warm.sv_files),
        "reload_max_sv_consts": warm.max_sv_consts,
        "sv_const_limit": LUA51_CONST_LIMIT,
        "harness_files": harness["file_count"],
        "harness_lines": harness["total_lines"],
        "harness_lines_delta": harness["total_lines"] - BASELINE_HARNESS_LINES,
    }

    # Optional M3/M4 security, taint, and E2E scenario metrics when modules are present
    try:
        from wowsim.security import run_security_audit  # type: ignore

        sec = run_security_audit(WoWSim())
        snap["combat_trap_enforced"] = sec["combat_trap_enforced"]
        snap["combat_violations"] = sec["combat_violations"]
        snap["hw_event_trap_enforced"] = sec["hw_event_trap_enforced"]
        snap["hw_event_violations"] = sec["hw_event_violations"]
        snap["taint_positive_control"] = sec["taint_positive_control"]
        snap["taint_writes"] = sec["taint_writes"]
        snap["draw_loop_parented_frames"] = sec["draw_loop_parented_frames"]
    except ImportError:
        pass

    if include_scenarios:
        try:
            from wowsim.scenarios import run_all_scenarios  # type: ignore

            e2e = run_all_scenarios()
            snap["e2e_scenarios_passed"] = e2e["passed"]
            snap["e2e_scenarios_total"] = e2e["total"]
            snap["e2e_results"] = e2e["results"]
        except ImportError:
            pass

    return snap


def write_markdown(out_dir: Path, snap: Dict[str, Any]) -> Path:
    md_path = out_dir / "scoreboard.md"
    lines: List[str] = [
        "# WoWSim Autonomous Goal Scoreboard",
        "",
        f"**Latest Snapshot:** `{snap['milestone']}` ({snap['timestamp']})",
        "",
        "| Metric | Target | Measured | Status |",
        "| :--- | :--- | :--- | :---: |",
    ]

    def row(name: str, target: str, val: str, ok: bool) -> None:
        lines.append(f"| {name} | {target} | {val} | {'PASS' if ok else 'PENDING'} |")

    row(
        "Production non-Walk addons booted via `.toc` order",
        "100%",
        f"{snap['production_addons_loaded']}/{snap['production_addons_expected']} ({snap['production_addons_pct']}%)",
        snap["production_addons_pct"] == 100.0,
    )
    row(
        "Cold boot Lua errors / `WC.Problem` / missing providers",
        "0 / 0 / 0",
        f"{snap['cold_lua_errors']} / {snap['cold_wc_problems']} / {snap['cold_provider_problems']}",
        (snap["cold_lua_errors"] == 0 and snap["cold_wc_problems"] == 0 and snap["cold_provider_problems"] == 0),
    )
    row(
        "Warm `sim.reload()` errors & SV Lua 5.1 const ceiling",
        f"0 errors, < {LUA51_CONST_LIMIT:,}",
        f"{snap['reload_lua_errors']} errors, max {snap['reload_max_sv_consts']:,} consts ({snap['reload_sv_file_count']} SVs, roundtrip={snap['reload_sv_roundtrip_ok']})",
        (snap["reload_lua_errors"] == 0 and snap["reload_sv_roundtrip_ok"] and snap["reload_max_sv_consts"] < LUA51_CONST_LIMIT),
    )
    row(
        "Cold boot / `sim.reload()` deterministic work & duplicate loads",
        "0 duplicate file loads",
        f"{snap.get('cold_boot_instructions', 0):,} / {snap.get('reload_instructions', 0):,} instr ({snap['cold_boot_ms']:.1f} / {snap['reload_ms']:.1f} ms diag), dups={snap.get('cold_duplicate_files', 0)}/{snap.get('reload_duplicate_files', 0)}",
        snap.get("cold_duplicate_files", 0) == 0 and snap.get("reload_duplicate_files", 0) == 0,
    )
    if "combat_trap_enforced" in snap:
        row(
            "Combat lockdown protected-frame traps (pos + neg)",
            "100% enforced, 0 violations",
            f"enforced={snap['combat_trap_enforced']}, violations={snap['combat_violations']}",
            bool(snap["combat_trap_enforced"]) and snap["combat_violations"] == 0,
        )
        row(
            "Hardware-event protected-action traps (pos + neg)",
            "100% enforced, 0 violations",
            f"enforced={snap['hw_event_trap_enforced']}, violations={snap['hw_event_violations']}",
            bool(snap["hw_event_trap_enforced"]) and snap["hw_event_violations"] == 0,
        )
        row(
            "Offline `TaintAudit.lua` Blizzard-root writes",
            "0 (pos control verified)",
            f"{snap['taint_writes']} writes (pos_control={snap['taint_positive_control']})",
            bool(snap["taint_positive_control"]) and snap["taint_writes"] == 0,
        )
        row(
            "Parented frames created inside draw loops",
            "0",
            str(snap["draw_loop_parented_frames"]),
            snap["draw_loop_parented_frames"] == 0,
        )
    if "e2e_scenarios_total" in snap:
        row(
            "End-to-end interactive scenarios passing",
            "100%",
            f"{snap['e2e_scenarios_passed']}/{snap['e2e_scenarios_total']}",
            snap["e2e_scenarios_passed"] == snap["e2e_scenarios_total"] and snap["e2e_scenarios_total"] >= 6,
        )
    row(
        "Net lines in `tools/harness_*.py` (baseline 4,355)",
        "< 4,355 (strict net reduction)",
        f"{snap['harness_lines']:,} lines across {snap['harness_files']} files ({snap['harness_lines_delta']:+d})",
        snap["harness_lines"] < BASELINE_HARNESS_LINES,
    )

    md_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return md_path


def main(argv: List[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Generate WoWSim scoreboard JSON and Markdown.")
    ap.add_argument("--milestone", default="m1", help="Milestone label (baseline, m1..m5)")
    ap.add_argument("--out", type=Path, default=None, help="Output JSON path")
    ap.add_argument("--e2e", action="store_true", help="Include full E2E scenario metrics")
    args = ap.parse_args(argv)

    out_path = args.out or (DEFAULT_OUT_DIR / f"{args.milestone}.json")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    snap = collect_metrics(args.milestone, include_scenarios=args.e2e)
    out_path.write_text(json.dumps(snap, indent=2) + "\n", encoding="utf-8")
    md_path = write_markdown(out_path.parent, snap)
    print(f"Wrote {out_path} and {md_path}")
    print(json.dumps({k: v for k, v in snap.items() if k != "e2e_results"}, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
