"""Offline scenarios, reload and security checks, and native visual reports."""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional

_TOOLS = str(Path(__file__).resolve().parents[1])
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

from wowsim.client import WoWSim  # noqa: E402
from wowsim.scenarios import SCENARIOS, run_all_scenarios, run_scenario  # noqa: E402
from wowsim.security import run_security_audit  # noqa: E402
from wowsim.native import ROOT, executable  # noqa: E402


def main(argv: Optional[List[str]] = None) -> int:
    args_in = list(sys.argv[1:] if argv is None else argv)
    visuals = ("storyboard", "filmstrip", "diff")
    if args_in and args_in[0] in visuals:
        return subprocess.run(
            [executable(), *args_in],
            env=dict(os.environ, WOWSIM_ADDONS=str(ROOT / "addon")),
        ).returncode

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
        if args.json:
            payload = {
                "scenarios": list(SCENARIOS),
                **json.loads(subprocess.check_output([executable(), "filmstrip", "--list", "--json"])),
                "subcommands": visuals,
            }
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
