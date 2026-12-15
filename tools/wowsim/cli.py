"""Command-line interface for WoWSim (also wrapped by MCP tool `dev_sim`).

Supports both legacy top-level flags (`--list`, `--scenario`, `--reload`, `--taint`) and
visual verification subcommands:
  - `storyboard`: capture all (screen, state) PNGs, layout audits, `storyboard.png`, `storyboard.json`
  - `filmstrip`:  record async state filmstrip PNG + trace JSON (`sell_items_async`, `agent_panel_stream`)
  - `diff`:       pixel + SSIM + layout regression diff between two storyboard directories
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional

_TOOLS = str(Path(__file__).resolve().parents[1])
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

from wowsim.client import WoWSim  # noqa: E402
from wowsim.scenarios import SCENARIOS, run_all_scenarios, run_scenario  # noqa: E402
from wowsim.security import run_security_audit  # noqa: E402
from wowsim.storyboard import (  # noqa: E402
    FILMSTRIP_SCENARIOS,
    STORYBOARD_ORDER,
    diff_storyboards,
    generate_storyboard,
    run_filmstrip,
)


def _cmd_storyboard(argv: List[str]) -> int:
    ap = argparse.ArgumentParser(
        prog="wowsim storyboard",
        description="Render all-screens x all-states storyboard contact sheet + layout audit.",
    )
    ap.add_argument("--out", type=Path, required=True, help="Output directory for frames/, storyboard.png, storyboard.json.")
    ap.add_argument(
        "--screens",
        default=None,
        help="Optional comma-separated screen/family/screen:state filters (e.g. compendium,counter:sell,agent:panel).",
    )
    ap.add_argument("--mode", choices=["controller", "mouse"], default="controller", help="Input mode.")
    ap.add_argument("--size", choices=["small", "medium", "large"], default="medium", help="Companion window size preset.")
    ap.add_argument("--cols", type=int, default=4, help="Contact sheet grid columns.")
    ap.add_argument("--list", action="store_true", help="List available (screen, state) pairs and exit.")
    ap.add_argument("--json", action="store_true", help="Emit machine-readable JSON output.")
    args = ap.parse_args(argv)

    if args.list:
        pairs = [{"screen": s, "state": st} for s, st in STORYBOARD_ORDER]
        if args.json:
            print(json.dumps({"storyboard": pairs}, indent=2))
        else:
            for p in pairs:
                print(f"{p['screen']} [{p['state']}]")
        return 0

    filters = [s.strip() for s in args.screens.split(",") if s.strip()] if args.screens else None
    rep = generate_storyboard(
        out_dir=args.out,
        screens=filters,
        mode=args.mode,
        window_size=args.size,
        cols=args.cols,
    )
    if args.json:
        print(json.dumps(rep.to_dict(), indent=2))
    else:
        for e in rep.entries:
            print(
                f"[{e.status}] {e.screen:<20} {e.state:<12} "
                f"{e.wall_ms:5.1f}ms  fs={e.visible_fontstrings:3d}  "
                f"ovlp={e.overlap_count} ovfl={e.overflow_count} err={len(e.lua_errors)}  "
                f"cov={e.non_blank_coverage * 100:4.1f}%"
            )
        print(
            f"Storyboard: {rep.passed}/{rep.total} PASS, {rep.warned} WARN, {rep.failed} FAIL "
            f"(boot={rep.boot_ms}ms total={rep.total_wall_ms}ms) -> {rep.contact_sheet}"
        )
    return 0 if rep.ok else 1


def _cmd_filmstrip(argv: List[str]) -> int:
    ap = argparse.ArgumentParser(
        prog="wowsim filmstrip",
        description="Record an async state filmstrip PNG + trace JSON.",
    )
    ap.add_argument(
        "--scenario",
        default="sell_items_async",
        help=f"Built-in filmstrip scenario ({', '.join(FILMSTRIP_SCENARIOS)}).",
    )
    ap.add_argument("--out", type=Path, required=True, help="Output directory for frames/, filmstrip.png, filmstrip.json.")
    ap.add_argument("--mode", choices=["controller", "mouse"], default="controller", help="Input mode.")
    ap.add_argument("--size", choices=["small", "medium", "large"], default="medium", help="Companion window size preset.")
    ap.add_argument("--list", action="store_true", help="List available filmstrip scenarios and exit.")
    ap.add_argument("--json", action="store_true", help="Emit machine-readable JSON output.")
    args = ap.parse_args(argv)

    if args.list:
        names = list(FILMSTRIP_SCENARIOS.keys())
        if args.json:
            print(json.dumps({"filmstrips": names}, indent=2))
        else:
            for n in names:
                print(n)
        return 0

    if args.scenario not in FILMSTRIP_SCENARIOS:
        err = {"error": f"Unknown filmstrip scenario {args.scenario!r}", "available": list(FILMSTRIP_SCENARIOS.keys())}
        print(json.dumps(err, indent=2) if args.json else err["error"], file=sys.stderr)
        return 2

    rep = run_filmstrip(args.scenario, out_dir=args.out, mode=args.mode, window_size=args.size)
    if args.json:
        print(json.dumps(rep.to_dict(), indent=2))
    else:
        for f in rep.frames:
            tag = "DUP" if f.is_duplicate else f"d={f.changed_ratio_prev * 100:5.2f}%"
            print(
                f"[{f.status}] #{f.index:02d} {f.label:<22} t={f.sim_time:5.2f}s  "
                f"{f.wall_ms:5.1f}ms  {tag:<9}  ssim={f.ssim_prev:.4f}  "
                f"ovlp={f.overlap_count} blank={f.is_blank_flash}"
            )
        print(
            f"Filmstrip '{rep.name}': {rep.total_frames} frames ({rep.unique_frames} unique, "
            f"{rep.transitions} transitions, {rep.blank_flashes} blank flashes, {rep.total_wall_ms}ms) "
            f"-> {rep.filmstrip_png}"
        )
    return 0 if rep.ok else 1


def _cmd_diff(argv: List[str]) -> int:
    ap = argparse.ArgumentParser(
        prog="wowsim diff",
        description="Compute pixel/SSIM/layout visual diff between two storyboard directories.",
    )
    ap.add_argument("--before", type=Path, required=True, help="Baseline storyboard directory.")
    ap.add_argument("--after", type=Path, required=True, help="Comparison storyboard directory.")
    ap.add_argument("--out", type=Path, required=True, help="Output directory for diff_sheet.png and diff.json.")
    ap.add_argument("--include-identical", action="store_true", help="Include identical pairs in diff_sheet.png.")
    ap.add_argument("--json", action="store_true", help="Emit machine-readable JSON output.")
    args = ap.parse_args(argv)

    rep = diff_storyboards(
        before_dir=args.before,
        after_dir=args.after,
        out_dir=args.out,
        include_identical_in_sheet=args.include_identical,
    )
    if args.json:
        print(json.dumps(rep.to_dict(), indent=2))
    else:
        for e in rep.entries:
            print(
                f"[{e.status.upper():<9}] {e.screen:<20} {e.state:<12} "
                f"ssim={e.ssim:.4f}  mae={e.mae:6.2f}  changed={e.changed_ratio * 100:6.2f}%"
            )
        print(
            f"Diff: total={rep.total} identical={rep.identical} changed={rep.changed} "
            f"regressed={rep.regressed} improved={rep.improved} added={rep.added} removed={rep.removed} "
            f"-> {rep.diff_sheet}"
        )
    return 0 if rep.ok else 1


def main(argv: Optional[List[str]] = None) -> int:
    args_in = list(sys.argv[1:] if argv is None else argv)
    if args_in:
        sub = args_in[0]
        if sub == "storyboard":
            return _cmd_storyboard(args_in[1:])
        if sub == "filmstrip":
            return _cmd_filmstrip(args_in[1:])
        if sub == "diff":
            return _cmd_diff(args_in[1:])

    ap = argparse.ArgumentParser(
        description=(
            "Run simulated WoW client scenarios, reload checks, taint audits, "
            "or visual subcommands (`storyboard`, `filmstrip`, `diff`)."
        )
    )
    ap.add_argument("--list", action="store_true", help="List available E2E scenarios.")
    ap.add_argument(
        "--scenario",
        default=None,
        help=f"Scenario name to run ({', '.join(SCENARIOS)}, or 'all').",
    )
    ap.add_argument("--reload", action="store_true", help="Run a cold boot + full VM-teardown sim.reload() check.")
    ap.add_argument("--taint", action="store_true", help="Run full security/combat/hw-event/TaintAudit.lua check.")
    ap.add_argument("--screenshot", type=Path, default=None, help="Save a 1:1 PNG screenshot to this path.")
    ap.add_argument("--json", action="store_true", help="Emit machine-readable JSON output.")
    args = ap.parse_args(args_in)

    if args.list:
        payload = {
            "scenarios": list(SCENARIOS.keys()),
            "filmstrips": list(FILMSTRIP_SCENARIOS.keys()),
            "subcommands": ["storyboard", "filmstrip", "diff"],
        }
        if args.json:
            print(json.dumps(payload, indent=2))
        else:
            for name in SCENARIOS:
                print(name)
        return 0

    out: Dict[str, Any] = {}
    ok = True

    if args.scenario:
        if args.scenario == "all":
            res = run_all_scenarios(save_proof_shots=False)
            out["scenarios"] = res
            ok = ok and bool(res["all_ok"])
        else:
            if args.scenario not in SCENARIOS:
                err = {"error": f"Unknown scenario {args.scenario!r}", "available": list(SCENARIOS.keys())}
                print(json.dumps(err, indent=2) if args.json else err["error"], file=sys.stderr)
                return 2
            res = run_scenario(args.scenario, screenshot=args.screenshot)
            out["scenario"] = res
            ok = ok and bool(res["ok"])

    if args.reload:
        sim = WoWSim(enable_ui=args.screenshot is not None and not args.scenario)
        cold = sim.boot()
        warm = sim.reload()
        if args.screenshot is not None and not args.scenario:
            sim.open_companion("Compendium")
            sim.screenshot(args.screenshot, crop_window=True)
        rel_ok = (
            len(cold.lua_errors) == 0
            and len(warm.lua_errors) == 0
            and len(cold.wc_problems) == 0
            and len(warm.wc_problems) == 0
        )
        out["reload"] = {
            "ok": rel_ok,
            "cold_ms": cold.wall_ms,
            "reload_ms": warm.wall_ms,
            "addons_loaded": len(cold.addons_loaded),
            "sv_files": len(warm.sv_files),
            "max_sv_consts": warm.max_sv_consts,
            "cold_errors": cold.lua_errors,
            "reload_errors": warm.lua_errors,
        }
        ok = ok and rel_ok

    if args.taint:
        sec = run_security_audit(WoWSim())
        sec_ok = (
            bool(sec["combat_trap_enforced"])
            and sec["combat_violations"] == 0
            and bool(sec["hw_event_trap_enforced"])
            and sec["hw_event_violations"] == 0
            and bool(sec["taint_positive_control"])
            and sec["taint_writes"] == 0
            and sec["draw_loop_parented_frames"] == 0
        )
        out["taint"] = {**sec, "ok": sec_ok}
        ok = ok and sec_ok

    # Default action when no mode flags are passed: run all scenarios
    if not (args.scenario or args.reload or args.taint):
        res = run_all_scenarios(save_proof_shots=False)
        out["scenarios"] = res
        ok = ok and bool(res["all_ok"])

    out["ok"] = ok
    if args.json:
        print(json.dumps(out, indent=2))
    else:
        if "scenario" in out:
            r = out["scenario"]
            print(f"[{'PASS' if r['ok'] else 'FAIL'}] {r['name']} ({r['wall_ms']} ms) "
                  f"errors={len(r['lua_errors'])} problems={len(r['wc_problems'])} taint={r['taint_writes']}")
            if not r["ok"]:
                print(json.dumps(r, indent=2))
        if "scenarios" in out:
            s = out["scenarios"]
            for r in s["results"]:
                print(f"[{'PASS' if r['ok'] else 'FAIL'}] {r['name']} ({r['wall_ms']} ms) "
                      f"errors={len(r['lua_errors'])} problems={len(r['wc_problems'])} taint={r['taint_writes']}")
            print(f"Total: {s['passed']}/{s['total']} passed")
        if "reload" in out:
            r = out["reload"]
            print(f"[{'PASS' if r['ok'] else 'FAIL'}] reload cold={r['cold_ms']}ms warm={r['reload_ms']}ms "
                  f"addons={r['addons_loaded']} svs={r['sv_files']} max_consts={r['max_sv_consts']}")
        if "taint" in out:
            t = out["taint"]
            print(f"[{'PASS' if t['ok'] else 'FAIL'}] taint writes={t['taint_writes']} "
                  f"combat_violations={t['combat_violations']} hw_violations={t['hw_event_violations']} "
                  f"draw_frames={t['draw_loop_parented_frames']}")

    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
